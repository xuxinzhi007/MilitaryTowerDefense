if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Square-based slowdown for trenches / concertina / barbed wire.
-- Zombie movement toward a target is scaled by speedMod (IsoZombie.getZombieWalkTowardSpeed).
-- The game sets speedMod when the zombie speed type is assigned (spawn / stats), not every
-- frame, so we lower it while a zombie stands on a slow square and restore the original when it
-- leaves. The original is stored in the zombie's mod data so it survives a reload.

local SLOW_TYPES = {
    Trench = true,
    ConcertinaWire = true,
    BarbedWire = true,
    SpikePit = true,
}

local function slowSquares()
    local out = {}
    local data = MTD.getData()
    for _, emp in pairs(data.emplacements) do
        if SLOW_TYPES[emp.type] and (emp.health or 0) > 0 then
            local def = MTD.getDef(emp.type)
            out[emp.key] = {
                factor = (def and def.slowFactor) or 0.55,
                type = emp.type,
                cut = (def and def.cutDamage) or 0,
                cutMs = (def and def.cutIntervalMs) or 1000,
                x = emp.x, y = emp.y, z = emp.z or 0,
            }
        end
    end
    return out
end

local function applySlow(zombie, factor)
    local md = zombie:getModData()
    if not md then return end
    if md.MTD_OrigSpeed == nil then
        local cur = zombie.getSpeedMod and zombie:getSpeedMod() or 1
        if not cur or cur <= 0 then cur = 1 end
        md.MTD_OrigSpeed = cur
    end
    local want = md.MTD_OrigSpeed * factor
    if zombie.setSpeedMod and math.abs((zombie:getSpeedMod() or 0) - want) > 0.001 then
        zombie:setSpeedMod(want)
    end
end

local function restoreSpeed(zombie)
    if not zombie.hasModData or not zombie:hasModData() then return end
    local md = zombie:getModData()
    if md and md.MTD_OrigSpeed ~= nil then
        if zombie.setSpeedMod then zombie:setSpeedMod(md.MTD_OrigSpeed) end
        md.MTD_OrigSpeed = nil
    end
end

function MTD.trenchScanNeeded()
    if MTD._trenchSlowActive then return true end
    local data = MTD.getData()
    for _, emp in pairs(data.emplacements) do
        if SLOW_TYPES[emp.type] and (emp.health or 0) > 0 then
            return true
        end
    end
    return false
end

function MTD.tickTrenches(snapshot)
    local trenches = slowSquares()
    local hasTrench = next(trenches) ~= nil
    -- No slow square deployed and nobody was slowed: skip the zombie scan.
    if not hasTrench and not MTD._trenchSlowActive then
        return
    end
    if not snapshot then
        snapshot = MTD.collectAliveZombies()
    end
    local stillSlowed = false
    local now = MTD.nowMs and MTD.nowMs() or 0
    for i = 1, #snapshot do
        local e = snapshot[i]
        local z = e.z
        local key = MTD.makeKey(e.x, e.y, e.zed)
        local info = trenches[key]
        if info then
            applySlow(z, info.factor or 0.55)
            stillSlowed = true
            -- 0.1.27: spike pits cut zombies that stand on them.
            local cut = info.cut or 0
            if cut > 0 and z and z.getHealth then
                local md = z.getModData and z:getModData() or nil
                local last = md and md.MTD_SpikeCutAt or 0
                local interval = info.cutMs or 1000
                if now - last >= interval then
                    if md then md.MTD_SpikeCutAt = now end
                    local hp = z:getHealth() or 0
                    local newHp = math.max(0, hp - cut)
                    if z.setHealth then
                        z:setHealth(newHp)
                    end
                    if newHp <= 0 and z.Kill then
                        pcall(function() z:Kill(nil) end)
                    elseif z.setStaggerBack then
                        z:setStaggerBack(true)
                    end
                end
            end
        else
            restoreSpeed(z)
        end
    end
    MTD._trenchSlowActive = stillSlowed
end

print("[MilitaryTowerDefense] MTD_Delay loaded (0.1.27 spike cut)")
