if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Motion sensors: notify when zombies enter senseRange. Cooldown per sensor.
function MTD.tickMotionSensors(snapshot)
    local data = MTD.getData()
    if not data or not data.emplacements then return end
    if not snapshot then
        snapshot = MTD.collectAliveZombies and MTD.collectAliveZombies() or {}
    end
    local now = MTD.nowMs()
    for _, emp in pairs(data.emplacements) do
        if emp.type == "MotionSensor" and emp.enabled ~= false and (emp.health or 0) > 0 then
            local def = MTD.getDef(emp.type)
            local range = (def and def.senseRange) or 25
            local cooldown = (def and def.alertCooldownMs) or 25000
            if now < (emp._nextSensorAlertMs or 0) then
                -- still cooling down
            else
                local hit = false
                local r2 = range * range
                for i = 1, #snapshot do
                    local e = snapshot[i]
                    if e.zed == (emp.z or 0) and MTD.dist2(emp.x + 0.5, emp.y + 0.5, e.x, e.y) <= r2 then
                        hit = true
                        break
                    end
                end
                if hit then
                    emp._nextSensorAlertMs = now + cooldown
                    -- 0.1.27: alert players only. Do NOT addSound — that attracts zombies
                    -- and would turn the sensor into an attractor.
                    local name = getText(def and def.displayKey or "MotionSensor")
                    if MTD.notifyNear then
                        MTD.notifyNear(emp.x, emp.y, emp.z, 45, getText("IGUI_MTD_MotionSensorAlert", name))
                    end
                end
            end
        end
    end
end

print("[MilitaryTowerDefense] MTD_Sense loaded (0.1.27 alert-only sensors)")
