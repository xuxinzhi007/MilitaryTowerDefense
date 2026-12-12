-- MilitaryTowerDefense NPC behaviour: survivor states, stress, orders, duties, driving.
-- Path requests use IsoGameCharacter.pathToLocation. If the engine does not
-- advance the body, a short step moves it and updates the current square.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt.

if isClient() then return end

require "MilitaryTowerDefense/MTD_NPCBody"
require "MilitaryTowerDefense/MTD_NPCCombat"
require "MilitaryTowerDefense/MTD_Systems"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
local Body = MTD.NPCBody
local Combat = MTD.NPCCombat

MTD.NPCBrain = MTD.NPCBrain or {}
local Brain = MTD.NPCBrain

local function cfg()
    return MTD.NPCConfig or {}
end

local function dist2(ax, ay, bx, by)
    local dx = (ax or 0) - (bx or 0)
    local dy = (ay or 0) - (by or 0)
    return dx * dx + dy * dy
end

local function say(actor, rec, text)
    if not text or text == "" then return end
    local now = MTD.nowMs and MTD.nowMs() or 0
    local rt = Body.runtimeOf(rec.id)
    if rt.lastSay and now - rt.lastSay < 7000 then return end
    rt.lastSay = now
    rec.said = text
    if actor and actor.Say then actor:Say(text) end
end

local function place(actor, x, y, z)
    if actor.setX then actor:setX(x) end
    if actor.setY then actor:setY(y) end
    if actor.setZ then actor:setZ(z or 0) end
    if actor.setLx then actor:setLx(x) end
    if actor.setLy then actor:setLy(y) end
    if actor.setLz then actor:setLz(z or 0) end
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return end
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq then return end
    if actor.setCurrentSquare then
        actor:setCurrentSquare(sq)
    elseif actor.setCurrent then
        actor:setCurrent(sq)
    end
end

function Brain.moveToward(actor, rec, x, y, z, dtMs, speedMul)
    if not actor then return false end
    z = z or actor:getZ() or 0
    local ax, ay = actor:getX(), actor:getY()
    local arrive = (cfg().move and cfg().move.arrive) or 0.45
    if dist2(ax, ay, x, y) <= arrive * arrive and math.floor(actor:getZ() or 0) == math.floor(z) then
        return true
    end
    local key = tostring(math.floor(x)) .. ":" .. tostring(math.floor(y)) .. ":" .. tostring(math.floor(z))
    local rt = Body.runtimeOf(rec.id)
    if rt.destKey ~= key then
        rt.destKey = key
        rt.stuck = 0
        local cell = getCell and getCell() or nil
        local sq = cell and cell.getGridSquare and cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z)) or nil
        if sq and actor.pathToLocation then
            actor:pathToLocation(math.floor(x), math.floor(y), math.floor(z))
        end
    end
    local moved = math.abs(ax - (rt.lx or ax)) + math.abs(ay - (rt.ly or ay))
    rt.lx, rt.ly = ax, ay
    if moved < 0.02 then
        rt.stuck = (rt.stuck or 0) + (dtMs or 100)
    else
        rt.stuck = 0
    end
    local stuckNeed = (cfg().move and cfg().move.stuckMs) or 450
    if (rt.stuck or 0) >= stuckNeed then
        local dx, dy = x - ax, y - ay
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist > 0.05 then
            local step = ((cfg().move and cfg().move.tilesPerSecond) or 1.2) * ((dtMs or 100) / 1000)
            step = step * (speedMul or 1)
            if step > dist then step = dist end
            place(actor, ax + dx / dist * step, ay + dy / dist * step, z)
            if actor.setDirectionAngle then
                actor:setDirectionAngle(math.atan2(dy, dx))
            end
        end
        rt.stuck = stuckNeed
    end
    return false
end

local function speedMul(rec)
    local p = ((cfg().stress or {}).personality or {})[rec.personality or ""]
    if rec.personality == "jumpy" and (rec.stress or 0) >= 50 and p and p.speed then
        return p.speed
    end
    if rec.state == "hide" then return 0.72 end
    if rec.state == "chased" then return 1.15 end
    return 1
end

local function inSafePlace(actor, rec)
    if not actor then return false end
    local x, y, z = actor:getX(), actor:getY(), actor:getZ() or 0
    if MTD.getData and MTD.dist2 then
        local data = MTD.getData()
        local bases = data and data.bases or nil
        if bases then
            local r = (cfg().stress and cfg().stress.safeRadius) or 40
            local r2 = r * r
            for _, base in pairs(bases) do
                if (base.z or 0) == z and MTD.dist2(x, y, base.x, base.y) <= r2 then
                    return true
                end
            end
        end
    end
    if actor.isOutside and not actor:isOutside() then
        local near = Combat.zombiesNear(x, y, z, 8, 1)
        if #near == 0 then return true end
    end
    return false
end

function Brain.addStress(rec, amount)
    if not rec or not amount or amount == 0 then return end
    local cap = (cfg().stress and cfg().stress.cap) or 100
    local mods = ((cfg().stress or {}).personality or {})[rec.personality or ""]
    if mods and mods.cap then cap = mods.cap end
    local mult = 1
    if mods then
        if amount > 0 and mods.up then mult = mods.up end
        if amount < 0 and mods.down then mult = mods.down end
    end
    local nextV = (rec.stress or 0) + amount * mult
    if nextV < 0 then nextV = 0 end
    if nextV > cap then nextV = cap end
    rec.stress = nextV
end

function Brain.tickStress(actor, rec, dtSec)
    if not rec.alive or not actor then return end
    local s = cfg().stress or {}
    local x, y, z = actor:getX(), actor:getY(), actor:getZ() or 0
    local near = Combat.zombiesNear(x, y, z, s.nearRadius or 14, 8)
    local closeN, chasing = 0, false
    for i = 1, #near do
        local zed = near[i]
        local d = dist2(zed:getX(), zed:getY(), x, y)
        if d <= (s.closeRadius or 6) * (s.closeRadius or 6) then closeN = closeN + 1 end
        local target = zed.getTarget and zed:getTarget() or nil
        if target == actor then chasing = true end
        if not target and d <= (s.closeRadius or 6) * (s.closeRadius or 6) then
            Combat.notice(zed, actor)
        end
    end
    local up = #near * (s.zombieNear or 0.35) + closeN * (s.zombieClose or 0.9)
    if chasing or rec.state == "chased" or rec.grabbed then up = up + (s.chased or 2.2) end
    if (rec.health or 100) < 80 then up = up + (s.injured or 1.4) end
    if rec.personality == "agoraphobic" and actor.isOutside and actor:isOutside() then
        local extra = (s.outdoor or 0.45)
        local mods = (s.personality or {}).agoraphobic
        if mods and mods.outdoor then extra = extra + mods.outdoor end
        up = up + extra
    end
    if up > 0 then Brain.addStress(rec, up * dtSec) end
    local down = 0
    if #near == 0 and inSafePlace(actor, rec) then down = down + (s.safe or 1.1) end
    if rec.order == "rest" or (rec.order == "garrison" and #near == 0) then
        down = down + (s.rest or 2)
    end
    if rec.groupId then
        local mate = false
        Body.eachRecord(function(oid, other)
            if oid ~= rec.id and other.alive and other.groupId == rec.groupId then
                if dist2(other.x or 0, other.y or 0, x, y) <= (s.companionRadius or 8) * (s.companionRadius or 8) then
                    mate = true
                end
            end
        end)
        if mate then down = down + (s.companionNear or 0.55) end
    end
    if down > 0 then Brain.addStress(rec, -down * dtSec) end
end

local function maybeDesert(rec, dtSec)
    if rec.role ~= "soldier" and rec.role ~= "recruit" then return end
    if rec.personality == "desensitized" then return end
    local level = Body.stressLevel(rec.stress or 0)
    if level ~= "high" and level ~= "breakdown" then return end
    local dcfg = cfg().desert or {}
    local perMin = level == "breakdown" and (dcfg.breakdownPerMinute or 0.18) or (dcfg.highPerMinute or 0.04)
    rec._desertAcc = (rec._desertAcc or 0) + perMin * (dtSec / 60)
    local threshold = math.floor(rec._desertAcc * 10000)
    if threshold <= 0 or ZombRand(10000) >= threshold then return end
    rec._desertAcc = 0
    local actor = Body.actor(rec.id)
    local keep = ZombRand(100) < (dcfg.keepGearChance or 50)
    if not keep and actor then Body.dropHands(actor) end
    rec.role = "survivor"
    rec.order = "survive"
    rec.duty = nil
    rec.sector = nil
    rec.squadId = nil
    rec.state = "chased"
    rec.desertCount = (rec.desertCount or 0) + 1
    rec.keptGear = keep and true or false
    rec.said = keep and "I can't stay." or "Leave the gear. I'm gone."
    if actor and actor.Say then actor:Say(rec.said) end
    Body.commit()
    if MTD.Army and MTD.Army.onNpcDeserted then
        MTD.Army.onNpcDeserted(rec)
    end
end

local function fleePoint(actor, zombies)
    local x, y = actor:getX(), actor:getY()
    local zx, zy, n = 0, 0, 0
    for i = 1, #zombies do
        zx = zx + zombies[i]:getX()
        zy = zy + zombies[i]:getY()
        n = n + 1
    end
    if n == 0 then return x + 6, y end
    zx, zy = zx / n, zy / n
    local dx, dy = x - zx, y - zy
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist < 0.2 then dx, dy, dist = 1, 0, 1 end
    return x + dx / dist * 8, y + dy / dist * 8
end

function Brain.decideSurvivor(actor, rec)
    local x, y, z = actor:getX(), actor:getY(), actor:getZ() or 0
    local adjacent = Combat.adjacentZombies(actor)
    if #adjacent > 0 then
        rec.state = "fight"
        rec.grabbed = true
        return
    end
    rec.grabbed = false
    local near = Combat.zombiesNear(x, y, z, 10, 6)
    local player = Body.nearestPlayer(x, y, z)
    local pd = nil
    if player then pd = dist2(player:getX(), player:getY(), x, y) end
    local chased = false
    for i = 1, #near do
        local target = near[i].getTarget and near[i]:getTarget() or nil
        if target == actor then chased = true end
    end
    if chased or #near >= 2 then
        rec.state = "chased"
        local fx, fy = fleePoint(actor, near)
        rec.destX, rec.destY, rec.destZ = fx, fy, z
        if player and pd and pd < 15 * 15 and (rec.health or 100) < 70 then
            say(actor, rec, "Help!")
            rec.state = "call"
        end
        return
    end
    if #near >= 1 and (rec.personality == "cowardly" or (rec.stress or 0) >= 50) then
        rec.state = "hide"
        if actor.isOutside and actor:isOutside() then
            local fx, fy = fleePoint(actor, near)
            rec.destX, rec.destY, rec.destZ = fx, fy, z
        else
            rec.destX, rec.destY, rec.destZ = nil, nil, nil
        end
        return
    end
    if player and pd and pd < 12 * 12 and #near == 0 then
        if (rec.health or 100) < 55 or (rec.stress or 0) >= 60 then
            rec.state = "call"
            say(actor, rec, "Over here!")
        else
            rec.state = "observe"
            if actor.faceThisObject then actor:faceThisObject(player) end
            say(actor, rec, "...")
        end
        rec.destX, rec.destY, rec.destZ = nil, nil, nil
        return
    end
    rec.state = "survive"
    if not rec.destX or dist2(x, y, rec.destX, rec.destY) < 1 then
        rec.destX = x + ZombRand(9) - 4
        rec.destY = y + ZombRand(9) - 4
        rec.destZ = z
    end
end

local function followTarget(rec, actor)
    if rec.followId == "player" or rec.followId == nil then
        return Body.nearestPlayer(actor:getX(), actor:getY(), actor:getZ() or 0)
    end
    return Body.actor(rec.followId)
end

local function findVehicle(id)
    if id and getVehicleById then
        local found = getVehicleById(id)
        if found then return found end
    end
    local cell = getCell and getCell() or nil
    if not cell or not cell.getVehicles then return nil end
    local vehicles = cell:getVehicles()
    if not vehicles or not vehicles.size then return nil end
    if id then
        for i = 0, vehicles:size() - 1 do
            local v = vehicles:get(i)
            if v and v.getId and v:getId() == id then return v end
        end
        return nil
    end
    return nil
end

local function nearestVehicle(x, y, z, radius)
    local cell = getCell and getCell() or nil
    if not cell or not cell.getVehicles then return nil end
    local vehicles = cell:getVehicles()
    if not vehicles or not vehicles.size then return nil end
    local best, bestD = nil, nil
    local r2 = (radius or 28) * (radius or 28)
    for i = 0, vehicles:size() - 1 do
        local v = vehicles:get(i)
        if v and (not z or math.floor(v:getZ() or 0) == math.floor(z)) then
            local d = dist2(v:getX(), v:getY(), x, y)
            if d <= r2 and (not bestD or d < bestD) then
                best, bestD = v, d
            end
        end
    end
    return best
end

local function vehicleOutside(vehicle, seat)
    if not vehicle or not vehicle.getPassengerPosition or not Vector3f then return nil end
    local pos = vehicle:getPassengerPosition(seat or 0, "outside")
    if not pos or not pos.getOffset or not vehicle.getWorldPos then return nil end
    local world = Vector3f.new()
    vehicle:getWorldPos(pos:getOffset(), world)
    if not world or not world.x then return nil end
    return world:x(), world:y()
end

local function tickDrive(actor, rec, dtMs)
    rec.drive = rec.drive or {}
    local drive = rec.drive
    local vehicle = findVehicle(drive.vehicleId)
    if drive.phase == "seek" or not vehicle then
        vehicle = nearestVehicle(actor:getX(), actor:getY(), actor:getZ() or 0, 30)
        if not vehicle then
            rec.dutyResult = "no_vehicle"
            return true
        end
        drive.vehicleId = vehicle.getId and vehicle:getId() or nil
        drive.phase = "approach"
    end
    if drive.phase == "approach" then
        local ox, oy = vehicleOutside(vehicle, 0)
        if not ox then ox, oy = vehicle:getX(), vehicle:getY() end
        local arrived = Brain.moveToward(actor, rec, ox, oy, actor:getZ() or 0, dtMs, 1)
        if arrived or dist2(actor:getX(), actor:getY(), vehicle:getX(), vehicle:getY()) < 2.2 * 2.2 then
            if vehicle.enter then vehicle:enter(0, actor) end
            if vehicle.setCharacterPosition then vehicle:setCharacterPosition(actor, 0, "inside") end
            if vehicle.transmitCharacterPosition then vehicle:transmitCharacterPosition(0, "inside") end
            drive.phase = "start"
        end
        return false
    end
    if not actor.getVehicle or actor:getVehicle() ~= vehicle then
        drive.phase = "approach"
        return false
    end
    if drive.phase == "start" then
        local haveKey = false
        local inv = actor.getInventory and actor:getInventory() or nil
        if inv and inv.haveThisKeyId and vehicle.getKeyId then
            haveKey = inv:haveThisKeyId(vehicle:getKeyId()) ~= nil
        end
        local hot = vehicle.isHotwired and vehicle:isHotwired()
        local keys = vehicle.isKeysInIgnition and vehicle:isKeysInIgnition()
        if not haveKey and not hot and not keys and vehicle.tryHotwire and actor.getPerkLevel and Perks and Perks.Electricity then
            vehicle:tryHotwire(actor:getPerkLevel(Perks.Electricity) or 0)
            hot = vehicle.isHotwired and vehicle:isHotwired()
        end
        if (haveKey or hot or keys) and vehicle.tryStartEngine then
            vehicle:tryStartEngine(haveKey or hot or keys)
        end
        if vehicle.isEngineRunning and vehicle:isEngineRunning() then
            drive.phase = "cruise"
        end
        return false
    end
    if drive.phase == "cruise" then
        local tx, ty = drive.x or actor:getX(), drive.y or actor:getY()
        local dx, dy = tx - vehicle:getX(), ty - vehicle:getY()
        local dist = math.sqrt(dx * dx + dy * dy)
        if dist < 4 then
            if vehicle.setRegulatorSpeed then vehicle:setRegulatorSpeed(0) end
            if vehicle.setBraking then vehicle:setBraking(true) end
            if vehicle.exit then vehicle:exit(actor) end
            rec.dutyResult = "arrived"
            return true
        end
        if vehicle.engineDoRunning then vehicle:engineDoRunning() end
        if vehicle.setRegulator then vehicle:setRegulator(true) end
        if vehicle.setRegulatorSpeed then vehicle:setRegulatorSpeed(dist > 12 and 28 or 12) end
        if vehicle.getAngleY and vehicle.setCurrentSteering then
            local want = math.deg(math.atan2(dx, dy))
            local cur = vehicle:getAngleY() or 0
            local diff = want - cur
            while diff > 180 do diff = diff - 360 end
            while diff < -180 do diff = diff + 360 end
            local steer = diff / 40
            if steer > 1 then steer = 1 end
            if steer < -1 then steer = -1 end
            vehicle:setCurrentSteering(steer)
        end
        return false
    end
    return false
end

local function transferFromSquare(actor, x, y, z, limit)
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return 0 end
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq or not sq.getObjects then return 0 end
    local inv = actor:getInventory()
    if not inv then return 0 end
    local taken = 0
    local objects = sq:getObjects()
    if not objects or not objects.size then return 0 end
    for i = 0, objects:size() - 1 do
        if taken >= limit then break end
        local obj = objects:get(i)
        if obj and obj.getContainer then
            local container = obj:getContainer()
            if container and container.getItems then
                local items = container:getItems()
                if items and items.size then
                    for k = items:size() - 1, 0, -1 do
                        if taken >= limit then break end
                        local item = items:get(k)
                        if item and container.DoRemoveItem then
                            container:DoRemoveItem(item)
                            inv:AddItem(item)
                            taken = taken + 1
                        end
                    end
                end
            end
        end
    end
    if sq.getWorldObjects and taken < limit then
        local world = sq:getWorldObjects()
        if world and world.size then
            for k = world:size() - 1, 0, -1 do
                if taken >= limit then break end
                local wo = world:get(k)
                if wo and wo.getItem then
                    local item = wo:getItem()
                    if item then
                        if sq.transmitRemoveItemFromSquare then sq:transmitRemoveItemFromSquare(wo) end
                        if wo.removeFromSquare then wo:removeFromSquare() end
                        inv:AddItem(item)
                        taken = taken + 1
                    end
                end
            end
        end
    end
    return taken
end

local function dropInventory(actor, x, y, z, limit)
    local cell = getCell and getCell() or nil
    if not cell then return 0 end
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq or not sq.AddWorldInventoryItem then return 0 end
    local inv = actor:getInventory()
    if not inv or not inv.getItems then return 0 end
    local items = inv:getItems()
    local dropped = 0
    for k = items:size() - 1, 0, -1 do
        if dropped >= limit then break end
        local item = items:get(k)
        if item and not (actor.getPrimaryHandItem and actor:getPrimaryHandItem() == item) then
            if inv.DoRemoveItem then inv:DoRemoveItem(item) end
            sq:AddWorldInventoryItem(item, 0.3 + dropped * 0.05, 0.3, 0)
            dropped = dropped + 1
        end
    end
    return dropped
end

local function findCorpse(x, y, z, radius)
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return nil end
    local best, bestD = nil, nil
    local r = math.floor(radius or 12)
    for dx = -r, r do
        for dy = -r, r do
            local sq = cell:getGridSquare(math.floor(x) + dx, math.floor(y) + dy, math.floor(z or 0))
            if sq and sq.getStaticMovingObjects then
                local mos = sq:getStaticMovingObjects()
                if mos and mos.size then
                    for i = 0, mos:size() - 1 do
                        local o = mos:get(i)
                        if o and instanceof(o, "IsoDeadBody") then
                            local d = dx * dx + dy * dy
                            if not bestD or d < bestD then
                                best, bestD = sq, d
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

local function clearCorpse(sq)
    if not sq or not sq.getStaticMovingObjects then return false end
    local mos = sq:getStaticMovingObjects()
    if not mos or not mos.size then return false end
    for i = mos:size() - 1, 0, -1 do
        local o = mos:get(i)
        if o and instanceof(o, "IsoDeadBody") and sq.removeCorpse then
            sq:removeCorpse(o, false)
            return true
        end
    end
    return false
end

local function bandageSomeone(actor, rec, dtMs)
    local target = nil
    if rec.dutyArg and rec.dutyArg.targetId then
        target = Body.actor(rec.dutyArg.targetId)
    end
    if not target then
        Body.eachRecord(function(oid, other)
            if not target and oid ~= rec.id and other.alive and (other.health or 100) < 85 and not other.grabbed then
                target = Body.actor(oid)
            end
        end)
    end
    if not target then
        rec.dutyResult = "nobody_hurt"
        return true
    end
    Brain.moveToward(actor, rec, target:getX(), target:getY(), target:getZ() or 0, dtMs or 100, 1)
    if dist2(actor:getX(), actor:getY(), target:getX(), target:getY()) > 1.6 * 1.6 then
        return false
    end
    if target.getModData then
        local md = target:getModData()
        local tid = md and md.MTD_NPC
        local trec = tid and Body.getRecord(tid) or nil
        if trec and trec.grabbed then
            rec.dutyResult = "no_treatment"
            return true
        end
    end
    local inv = actor:getInventory()
    local item = inv and inv.getFirstTypeRecurse and inv:getFirstTypeRecurse("Base.Bandage") or nil
    if not item then
        rec.dutyResult = "no_bandage"
        return true
    end
    local bd = target.getBodyDamage and target:getBodyDamage() or nil
    if not bd or not bd.getBodyPart or not BodyPartType then
        rec.dutyResult = "no_body"
        return true
    end
    local max = BodyPartType.ToIndex(BodyPartType.MAX)
    for i = 0, max - 1 do
        local part = bd:getBodyPart(BodyPartType.FromIndex(i))
        if part and part.HasInjury and part:HasInjury() then
            local life = part.getBandageLife and part:getBandageLife() or 0
            if life <= 0 and bd.SetBandaged and part.getIndex then
                local doctor = 1
                if actor.getPerkLevel and Perks and Perks.Doctor then
                    doctor = actor:getPerkLevel(Perks.Doctor) or 1
                end
                bd:SetBandaged(part:getIndex(), true, doctor, false, item.getFullType and item:getFullType() or "Base.Bandage")
                if inv.Remove then inv:Remove(item) end
                rec.dutyResult = "bandaged"
                return true
            end
        end
    end
    rec.dutyResult = "no_wound"
    return true
end

local function tickDuty(actor, rec, dtMs)
    local duty = rec.duty or "combat"
    local arg = rec.dutyArg or {}
    if duty == "drive" then
        return tickDrive(actor, rec, dtMs)
    end
    if duty == "combat" then
        local zed = Body.runtimeOf(rec.id).target
        if not zed or (zed.isDead and zed:isDead()) then
            local near = Combat.zombiesNear(actor:getX(), actor:getY(), actor:getZ() or 0, 18, 6)
            zed = near[1]
            Body.runtimeOf(rec.id).target = zed
        end
        if not zed then
            rec.dutyResult = "no_target"
            return true
        end
        Brain.moveToward(actor, rec, zed:getX(), zed:getY(), zed:getZ() or 0, dtMs, speedMul(rec))
        Combat.tryAttack(actor, zed)
        if zed.isDead and zed:isDead() then
            rec.dutyResult = "killed"
            return true
        end
        return false
    end
    if duty == "scout" then
        local tx, ty, tz = arg.x or actor:getX(), arg.y or actor:getY(), arg.z or 0
        if rec.dutyPhase ~= "return" then
            if Brain.moveToward(actor, rec, tx, ty, tz, dtMs, 1) then
                local zombies = Combat.zombiesNear(tx, ty, tz, 20, 20)
                rec.lastScout = {
                    x = tx, y = ty, z = tz,
                    zombies = #zombies,
                    hours = MTD.worldAgeHours and MTD.worldAgeHours() or 0,
                }
                rec.dutyPhase = "return"
                say(actor, rec, "Contact. " .. tostring(#zombies))
            end
            return false
        end
        local hx, hy, hz = rec.homeX or tx, rec.homeY or ty, rec.homeZ or tz
        if Brain.moveToward(actor, rec, hx, hy, hz, dtMs, 1) then
            rec.dutyResult = "reported"
            return true
        end
        return false
    end
    if duty == "gather" or duty == "logistics" then
        local tx, ty, tz = arg.x or rec.homeX or actor:getX(), arg.y or rec.homeY or actor:getY(), arg.z or 0
        if rec.dutyPhase ~= "return" then
            if Brain.moveToward(actor, rec, tx, ty, tz, dtMs, 1) then
                rec.hauled = transferFromSquare(actor, tx, ty, tz, arg.limit or 6)
                rec.dutyPhase = "return"
            end
            return false
        end
        local hx, hy, hz = arg.dropX or rec.homeX or tx, arg.dropY or rec.homeY or ty, arg.dropZ or rec.homeZ or tz
        if Brain.moveToward(actor, rec, hx, hy, hz, dtMs, 1) then
            if duty == "logistics" then
                rec.dropped = dropInventory(actor, hx, hy, hz, arg.limit or 6)
            end
            rec.dutyResult = "hauled"
            return true
        end
        return false
    end
    if duty == "medic" then
        return bandageSomeone(actor, rec, dtMs)
    end
    if duty == "engineer" then
        local key = arg.key
        local tx = arg.x or rec.homeX or actor:getX()
        local ty = arg.y or rec.homeY or actor:getY()
        local tz = arg.z or rec.homeZ or 0
        if not Brain.moveToward(actor, rec, tx, ty, tz, dtMs, 1) then return false end
        if key and MTD.repairEmplacement then
            local ok, result = MTD.repairEmplacement(actor, key)
            rec.dutyResult = ok and "repaired" or result
            return true
        end
        rec.dutyResult = "no_emplacement"
        return true
    end
    if duty == "corpse" then
        if not rec.dutyCorpseX then
            local sq = findCorpse(actor:getX(), actor:getY(), actor:getZ() or 0, arg.radius or 14)
            if not sq then
                rec.dutyResult = "no_corpse"
                return true
            end
            rec.dutyCorpseX, rec.dutyCorpseY, rec.dutyCorpseZ = sq:getX(), sq:getY(), sq:getZ()
        end
        if Brain.moveToward(actor, rec, rec.dutyCorpseX, rec.dutyCorpseY, rec.dutyCorpseZ, dtMs, 1) then
            local cell = getCell()
            local sq = cell and cell:getGridSquare(rec.dutyCorpseX, rec.dutyCorpseY, rec.dutyCorpseZ) or nil
            local cleared = clearCorpse(sq)
            rec.dutyResult = cleared and "cleared" or "empty"
            rec.dutyCorpseX = nil
            return true
        end
        return false
    end
    rec.dutyResult = "unknown_duty"
    return true
end

local function tickOrder(actor, rec, dtMs)
    local order = rec.order or "survive"
    if order == "rest" then
        rec.state = "rest"
        return
    end
    if order == "move" then
        rec.state = "move"
        if Brain.moveToward(actor, rec, rec.destX or actor:getX(), rec.destY or actor:getY(), rec.destZ or 0, dtMs, speedMul(rec)) then
            rec.order = rec.resumeOrder or "survive"
            rec.resumeOrder = nil
        end
        return
    end
    if order == "follow" then
        rec.state = "follow"
        local target = followTarget(rec, actor)
        if target then
            local tx, ty = target:getX(), target:getY()
            local dist = dist2(actor:getX(), actor:getY(), tx, ty)
            if dist > 2.2 * 2.2 then
                Brain.moveToward(actor, rec, tx, ty, target:getZ() or 0, dtMs, speedMul(rec))
            end
        end
        return
    end
    if order == "garrison" then
        rec.state = "garrison"
        local hx, hy, hz = rec.homeX or actor:getX(), rec.homeY or actor:getY(), rec.homeZ or 0
        local sector = rec.sector or "ALL"
        local radius = (cfg().move and cfg().move.garrisonRadius) or 18
        local near = Combat.zombiesNear(actor:getX(), actor:getY(), hz, radius, 6)
        local enemy = nil
        for i = 1, #near do
            local zed = near[i]
            local inside = true
            if MTD.pointInSector then
                inside = MTD.pointInSector(hx, hy, zed:getX(), zed:getY(), sector)
            end
            if inside then
                enemy = zed
                break
            end
        end
        if enemy then
            rec.state = "fight"
            Brain.moveToward(actor, rec, enemy:getX(), enemy:getY(), enemy:getZ() or hz, dtMs, speedMul(rec))
            Combat.tryAttack(actor, enemy)
            return
        end
        local outside = dist2(actor:getX(), actor:getY(), hx, hy) > radius * radius
        if MTD.pointInSector and not MTD.pointInSector(hx, hy, actor:getX(), actor:getY(), sector) then
            outside = true
        end
        if outside then
            local vec = MTD.SECTOR_DIR_VEC and MTD.SECTOR_DIR_VEC[MTD.normalizeSector and MTD.normalizeSector(sector) or sector]
            local tx, ty = hx, hy
            if vec then
                tx = hx + vec[1] * math.min(6, radius * 0.4)
                ty = hy + vec[2] * math.min(6, radius * 0.4)
            end
            Brain.moveToward(actor, rec, tx, ty, hz, dtMs, 1)
        end
        return
    end
    if order == "attack" then
        rec.state = "fight"
        local rt = Body.runtimeOf(rec.id)
        local zed = rt.target
        if not zed or (zed.isDead and zed:isDead()) then
            local near = Combat.zombiesNear(rec.destX or actor:getX(), rec.destY or actor:getY(), rec.destZ or actor:getZ() or 0, 16, 8)
            zed = near[1]
            rt.target = zed
        end
        if not zed then
            rec.order = rec.resumeOrder or "garrison"
            rec.resumeOrder = nil
            return
        end
        Brain.moveToward(actor, rec, zed:getX(), zed:getY(), zed:getZ() or 0, dtMs, speedMul(rec))
        local swung, killed = Combat.tryAttack(actor, zed)
        if killed or (zed.isDead and zed:isDead()) then
            rt.target = nil
            rec.order = rec.resumeOrder or "garrison"
            rec.resumeOrder = nil
        end
        if swung then rec.state = "fight" end
        return
    end
    if order == "duty" or order == "drive" then
        rec.state = order == "drive" and "drive" or "duty"
        if order == "drive" then rec.duty = "drive" end
        local done = tickDuty(actor, rec, dtMs)
        if done then
            rec.order = rec.resumeOrder or (rec.homeX and "garrison" or "survive")
            rec.resumeOrder = nil
            rec.dutyPhase = nil
        end
        return
    end
    Brain.decideSurvivor(actor, rec)
    if rec.destX and (rec.state == "chased" or rec.state == "hide" or rec.state == "call" or rec.state == "survive") then
        Brain.moveToward(actor, rec, rec.destX, rec.destY, rec.destZ or 0, dtMs, speedMul(rec))
    end
end

local function tickGrab(actor, rec, dtSec)
    if not rec.grabbed and rec.state ~= "fight" then
        local adjacent = Combat.adjacentZombies(actor)
        if #adjacent == 0 then return end
        local zed = adjacent[1]
        local target = zed.getTarget and zed:getTarget() or nil
        if target == actor or dist2(zed:getX(), zed:getY(), actor:getX(), actor:getY()) <= 1.3 * 1.3 then
            rec.grabbed = true
            rec.state = "fight"
            Combat.notice(zed, actor)
        end
    end
    if not rec.grabbed then return end
    local adjacent = Combat.adjacentZombies(actor)
    if #adjacent == 0 then
        rec.grabbed = false
        return
    end
    local zed = adjacent[1]
    Combat.notice(zed, actor)
    Combat.tryAttack(actor, zed)
    if zed.isDead and zed:isDead() then
        rec.grabbed = false
        return
    end
    local grab = cfg().grab or {}
    local chance = (grab.bitePerSecond or 0.4) * dtSec
    if ZombRand(1000) < math.floor(chance * 1000) then
        Combat.bite(rec.id, zed)
    end
end

function Brain.tickOne(id, rec, dtMs)
    if not rec.alive then return end
    local actor = Body.actor(id)
    if not actor then
        Body.spawnActor(rec)
        return
    end
    if actor.isLocalPlayer and actor:isLocalPlayer() then
        rec.carrierFault = "became_local_player"
    elseif actor.getPlayerNum and actor:getPlayerNum() ~= (cfg().playerIndex or 3) then
        Body.forcePlayerIndex(actor, cfg().playerIndex or 3)
    end
    local dtSec = (dtMs or 100) / 1000
    if dtSec > 2 then dtSec = 2 end
    Brain.tickStress(actor, rec, dtSec)
    maybeDesert(rec, dtSec)
    if not rec.alive then return end
    if not rec.grabbed then
        tickOrder(actor, rec, dtMs)
    end
    tickGrab(actor, rec, dtSec)
    if rec.alive then
        local hp = Body.healthOf(actor)
        rec.health = hp
        rec.infected = Body.infectedOf(actor, rec)
        if hp <= 1 then
            local turn = ZombRand(100) < ((cfg().grab or {}).turnChance or 55)
            Combat.finish(id, turn and "turn" or "death", nil)
            return
        end
        Body.syncPos(id)
    end
end

function Brain.tick(dtMs)
    local ids = {}
    Body.eachRecord(function(id, rec)
        if rec.alive then ids[#ids + 1] = id end
    end)
    for i = 1, #ids do
        local rec = Body.getRecord(ids[i])
        if rec then Brain.tickOne(ids[i], rec, dtMs) end
    end
    Combat.tickArmed()
end

print("[MilitaryTowerDefense] MTD_NPCBrain loaded")
