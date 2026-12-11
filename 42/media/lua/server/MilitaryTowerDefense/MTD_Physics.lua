if isClient() then return end

require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- 0.1.23: scripted knock / fling (not ragdoll, not real rigid-body physics).
-- Moves IsoMovingObject with setX/setY/setZ along a short parabola, then stops.

MTD._flings = MTD._flings or {}
local MAX_FLINGS = 48
local FLOOR_EPS = 0.02

local function outwardDir(ox, oy, x, y)
    local dx = (x or 0) - (ox or 0)
    local dy = (y or 0) - (oy or 0)
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.05 then
        -- Standing on the blast point: pick a stable non-zero direction.
        local a = ((math.floor((x or 0) * 10) + math.floor((y or 0) * 7)) % 8) * (math.pi * 0.25)
        return math.cos(a), math.sin(a)
    end
    return dx / len, dy / len
end

local function safeSetPos(obj, x, y, z)
    if not obj then return end
    if obj.setX then obj:setX(x) end
    if obj.setY then obj:setY(y) end
    if obj.setZ then obj:setZ(z) end
    if obj.setMovingSquareNow then
        obj:setMovingSquareNow()
    end
end

local function findDeadBodyNear(x, y, z)
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return nil end
    local iz = math.floor(z or 0)
    local ix = math.floor(x or 0)
    local iy = math.floor(y or 0)
    local best, bestD = nil, nil
    for dx = -1, 1 do
        for dy = -1, 1 do
            local sq = cell:getGridSquare(ix + dx, iy + dy, iz)
            if sq then
                if sq.getDeadBodys then
                    local bodies = sq:getDeadBodys()
                    if bodies then
                        local n = bodies:size()
                        for i = 0, n - 1 do
                            local b = bodies:get(i)
                            if b and b.getX then
                                local d = MTD.dist2(x, y, b:getX(), b:getY())
                                if not bestD or d < bestD then
                                    best, bestD = b, d
                                end
                            end
                        end
                    end
                elseif sq.getDeadBody then
                    local b = sq:getDeadBody()
                    if b and b.getX then
                        local d = MTD.dist2(x, y, b:getX(), b:getY())
                        if not bestD or d < bestD then
                            best, bestD = b, d
                        end
                    end
                end
            end
        end
    end
    return best
end

-- Queue a parabolic fling. obj must be IsoMovingObject (zombie or dead body).
function MTD.queueFling(obj, ox, oy, dist, durationMs, peakZ)
    if not obj or not obj.getX then return false end
    if not obj.setX then return false end
    dist = math.max(0.15, tonumber(dist) or 0.5)
    durationMs = math.max(80, tonumber(durationMs) or 280)
    peakZ = math.max(0.05, tonumber(peakZ) or 0.35)

    local x0 = obj:getX()
    local y0 = obj:getY()
    local z0 = obj:getZ() or 0
    local ux, uy = outwardDir(ox, oy, x0, y0)
    local x1 = x0 + ux * dist
    local y1 = y0 + uy * dist

    local list = MTD._flings
    -- One active arc per object: replace any in-flight entry for the same target.
    for i = #list, 1, -1 do
        if list[i] and list[i].obj == obj then
            table.remove(list, i)
        end
    end
    if #list >= MAX_FLINGS then
        table.remove(list, 1)
    end
    list[#list + 1] = {
        obj = obj,
        x0 = x0, y0 = y0, z0 = z0,
        x1 = x1, y1 = y1,
        peak = peakZ,
        start = MTD.nowMs(),
        dur = durationMs,
        ux = ux, uy = uy,
    }

    -- One-shot impulse in the same direction (Build 42 IsoMovingObject).
    if obj.setImpulsex then obj:setImpulsex(ux * dist * 0.35) end
    if obj.setImpulsey then obj:setImpulsey(uy * dist * 0.35) end
    return true
end

function MTD.tickPhysics()
    local list = MTD._flings
    if not list or #list == 0 then return end
    local now = MTD.nowMs()
    local i = 1
    while i <= #list do
        local f = list[i]
        local obj = f and f.obj or nil
        local alive = obj and obj.getX and (not obj.isExistInTheWorld or obj:isExistInTheWorld())
        if not f or not alive then
            table.remove(list, i)
        else
            local t = (now - f.start) / f.dur
            if t >= 1 then
                safeSetPos(obj, f.x1, f.y1, f.z0)
                if obj.setImpulsex then obj:setImpulsex(0) end
                if obj.setImpulsey then obj:setImpulsey(0) end
                table.remove(list, i)
            else
                -- Ease-out on XY so it slows as it lands; classic parabola on Z.
                local ease = 1 - (1 - t) * (1 - t)
                local x = f.x0 + (f.x1 - f.x0) * ease
                local y = f.y0 + (f.y1 - f.y0) * ease
                local z = f.z0 + f.peak * 4 * t * (1 - t)
                if z < f.z0 + FLOOR_EPS then z = f.z0 end
                safeSetPos(obj, x, y, z)
                i = i + 1
            end
        end
    end
end

-- Surviving MG / sniper hit: brief stagger back away from the emplacement.
function MTD.reactGunHit(zombie, ox, oy)
    if not zombie or not zombie.getX then return end
    local zx, zy = zombie:getX(), zombie:getY()
    local ux, uy = outwardDir(ox, oy, zx, zy)

    if zombie.setForwardDirection then
        -- Face the shooter (incoming fire). Signature: setForwardDirection(float, float).
        zombie:setForwardDirection(-ux, -uy)
    end
    -- Avoid setHitDir(Vector2): void Java + pcall can throw callFrame null on B42.
    if zombie.setStaggerBack then
        zombie:setStaggerBack(true)
    elseif zombie.setBumpStaggered then
        zombie:setBumpStaggered(true)
    end
    -- Small shove, not a knockdown flop.
    MTD.queueFling(zombie, ox, oy, 0.45, 180, 0.12)
end

-- Explosion / claymore: knock outward; corpses fly farther on a higher arc.
function MTD.reactBlastHit(zombieOrNil, killed, ox, oy, distFromBlast, aoe, zx, zy, zz)
    aoe = math.max(0.5, tonumber(aoe) or 4)
    distFromBlast = tonumber(distFromBlast) or 0
    -- Closer to the center => thrown farther.
    local prox = 1 - math.min(1, distFromBlast / aoe)
    local throwDist = 1.1 + prox * 2.4
    local peak = 0.35 + prox * 0.55
    local dur = 320 + prox * 220

    if killed then
        local sx = zx
        local sy = zy
        local sz = zz or 0
        if (not sx or not sy) and zombieOrNil and zombieOrNil.getX then
            sx, sy, sz = zombieOrNil:getX(), zombieOrNil:getY(), zombieOrNil:getZ() or 0
        end
        local body = nil
        if sx and sy then
            body = findDeadBodyNear(sx, sy, sz)
        end
        if body then
            MTD.queueFling(body, ox, oy, throwDist * 1.15, dur + 80, peak + 0.15)
        elseif zombieOrNil and zombieOrNil.setX then
            -- Body not found yet: fling the zombie object if it is still movable.
            MTD.queueFling(zombieOrNil, ox, oy, throwDist, dur, peak)
        end
        return
    end

    if not zombieOrNil then return end
    if zombieOrNil.knockDown and not (zombieOrNil.isOnFloor and zombieOrNil:isOnFloor()) then
        zombieOrNil:knockDown(false)
    elseif zombieOrNil.setKnockedDown then
        zombieOrNil:setKnockedDown(true)
    end
    if zombieOrNil.setFallOnFront then
        zombieOrNil:setFallOnFront(true)
    end
    if zombieOrNil.setStaggerBack then
        zombieOrNil:setStaggerBack(true)
    end
    local ux, uy = outwardDir(ox, oy, zombieOrNil:getX(), zombieOrNil:getY())
    if zombieOrNil.setForwardDirection then
        zombieOrNil:setForwardDirection(-ux, -uy)
    end
    MTD.queueFling(zombieOrNil, ox, oy, throwDist, dur, peak)
end

print("[MilitaryTowerDefense] MTD_Physics loaded (0.1.23 scripted fling)")
