if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"
require "MilitaryTowerDefense/MTD_Horde"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

function MTD.setAttractorBroadcast(player, key, enabled)
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return false, "missing" end
    local def = MTD.getDef(emp.type)
    if not def or emp.type ~= "RadioAttractor" then return false, "not_attractor" end

    local sb = MTD.getSandbox()
    local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
    if enabled then
        if emp.broadcasting then return false, "already_on" end
        -- 0.1.16: no generator/power requirement. IsoGridSquare.haveElectricity()
        -- only reports generator power, so outdoor field bases could never start
        -- the broadcast.
        -- Anyone who can operate may open (agreed design)
        emp.broadcasting = true
        emp.broadcastBy = MTD.playerName(player)
        emp.lastBroadcastMs = 0
        local base = data.bases[emp.baseId or emp.key] or MTD.ensureBaseForAnchor(emp)
        if base then
            base.attractorOn = true
            base.attractorBy = emp.broadcastBy
        end
        MTD.notifyAll(getText("IGUI_MTD_AttractorOn", emp.broadcastBy))
        -- Early trigger if allowed and no active horde.
        -- 0.1.19: if this horde is still going, switching the broadcast on again
        -- (it must be stopped first; while on, the command returns already_on)
        -- escalates the current horde instead of doing nothing.
        if sb.AllowEarlyTrigger and base and not base.hordeActive then
            MTD.startHorde(base, true, emp.broadcastBy)
        elseif sb.AllowEarlyTrigger and base and base.hordeActive and MTD.escalateHorde then
            MTD.escalateHorde(base, emp.broadcastBy)
        end
        MTD.saveTransmit()
        return true, "on"
    else
        emp.broadcasting = false
        local base = data.bases[emp.baseId or emp.key]
        if base then
            base.attractorOn = false
            base.attractorBy = nil
        end
        MTD.saveTransmit()
        MTD.notifyAll(getText("IGUI_MTD_AttractorOff", MTD.playerName(player)))
        return true, "off"
    end
end

function MTD.tickAttractors()
    local data = MTD.getData()
    local sb = MTD.getSandbox()
    local now = MTD.nowMs()
    for _, emp in pairs(data.emplacements) do
        if emp.type == "RadioAttractor" and emp.broadcasting then
            local def = MTD.getDef(emp.type)
            local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
            -- 0.1.16: broadcast is no longer cut off by the generator-only power check.
            if def and now - (emp.lastBroadcastMs or 0) >= (def.broadcastIntervalMs or 4000) then
                local iso = MTD.findIsoOnSquare(sq, emp.type)
                addSound(iso, emp.x, emp.y, emp.z, def.soundRadius or 120, def.soundVolume or 100)
                emp.lastBroadcastMs = now
                -- Wear while broadcasting
                emp.health = math.max(0, (emp.health or 0) - 0.2)
                if emp.health <= 0 then
                    emp.broadcasting = false
                    MTD.removeEmplacement(emp.key, false)
                else
                    MTD.syncIsoHealth(emp)
                end
            end
        end
    end
end

print("[MilitaryTowerDefense] MTD_Attractor loaded")
