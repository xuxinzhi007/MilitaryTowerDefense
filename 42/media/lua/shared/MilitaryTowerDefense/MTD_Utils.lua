require "MilitaryTowerDefense/MTD_Systems"
MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

function MTD.text(key, ...)
    local t = getText(key)
    if select("#", ...) > 0 then
        return string.format(t, ...)
    end
    return t
end

function MTD.playerName(player)
    if not player then return "?" end
    if player.getUsername then
        local u = player:getUsername()
        if u and u ~= "" then return u end
    end
    if player.getDisplayName then
        return player:getDisplayName() or "?"
    end
    return "?"
end

function MTD.nowMs()
    if getTimestampMs then
        return getTimestampMs()
    end
    return (os.time() or 0) * 1000
end

function MTD.worldAgeHours()
    local gt = getGameTime and getGameTime() or nil
    if gt and gt.getWorldAgeHours then
        return gt:getWorldAgeHours()
    end
    return 0
end

function MTD.squareHasPower(sq)
    if not sq then return false end
    if sq.haveElectricity then
        return sq:haveElectricity()
    end
    return false
end

function MTD.getZombieList()
    local cell = getCell and getCell() or nil
    if not cell then return nil end
    if cell.getZombieList then
        return cell:getZombieList()
    end
    if cell.getObjectListForLua then
        return cell:getObjectListForLua()
    end
    return nil
end

function MTD.isZombieAlive(obj)
    if not obj then return false end
    if not instanceof(obj, "IsoZombie") then return false end
    if obj.isDead and obj:isDead() then return false end
    if obj.isExistInTheWorld and not obj:isExistInTheWorld() then return false end
    -- Filter A-Life NPC shells that stash mod data if present.
    -- hasModData first: getModData() can allocate a table on every zombie.
    if obj.hasModData and obj:hasModData() then
        local md = obj:getModData()
        if md and md.MTD_Ignore then return false end
    end
    return true
end

-- Prefer zombies near emplacements. Scanning only the first 400 list entries
-- can miss nearby targets that sit later in the cell list during big hordes.
function MTD.collectAliveZombies()
    local out = {}
    local list = MTD.getZombieList()
    if not list then return out end
    local anchors = {}
    local data = MTD.getData and MTD.getData() or nil
    if data and data.emplacements then
        local sb = MTD.getSandbox and MTD.getSandbox() or nil
        local rangeMult = (sb and sb.TurretRangeMult) or 1
        for _, emp in pairs(data.emplacements) do
            local def = MTD.getDef and MTD.getDef(emp.type) or nil
            if def and (def.layer == "kill" or def.layer == "delay" or def.layer == "sense") then
                local r = (def.range or def.senseRange or 12) * rangeMult
                -- Small slack so edge-of-range zombies stay in the snapshot.
                r = r + 2
                anchors[#anchors + 1] = {
                    x = emp.x, y = emp.y, z = emp.z or 0, r2 = r * r,
                }
            end
        end
    end
    local size = list:size()
    local maxKeep = 400
    -- Walk the whole loaded list, but only keep zombies near an emplacement.
    -- Cap kept entries so combat work stays bounded.
    for i = 0, size - 1 do
        local z = list:get(i)
        if MTD.isZombieAlive(z) then
            local zx, zy, zz = z:getX(), z:getY(), z:getZ()
            local keep = (#anchors == 0)
            if not keep then
                for a = 1, #anchors do
                    local an = anchors[a]
                    if zz == an.z then
                        local dx = zx - an.x
                        local dy = zy - an.y
                        if (dx * dx + dy * dy) <= an.r2 then
                            keep = true
                            break
                        end
                    end
                end
            end
            if keep then
                out[#out + 1] = { z = z, x = zx, y = zy, zed = zz }
                if #out >= maxKeep then
                    break
                end
            end
        end
    end
    return out
end


function MTD.notifyPlayer(player, text)
    if not text then return end
    if isServer() then
        if player then
            sendServerCommand(player, "MilitaryTowerDefense", "Notify", { text = text })
        else
            sendServerCommand("MilitaryTowerDefense", "Notify", { text = text })
        end
        return
    end
    -- SP / local
    local p = player or (getPlayer and getPlayer() or nil)
    if p and HaloTextHelper and HaloTextHelper.addGoodText then
        HaloTextHelper.addGoodText(p, text)
    elseif p and p.Say then
        p:Say(text)
    end
    print("[MilitaryTowerDefense] " .. tostring(text))
end

function MTD.notifyAll(text)
    MTD.notifyPlayer(nil, text)
end

-- Notify players within range of a world point (SP + MP).
function MTD.notifyNear(x, y, z, range, text)
    if not text then return end
    range = range or 35
    local r2 = range * range
    z = z or 0
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                local p = players:get(i)
                if p then
                    local px, py, pz = p:getX(), p:getY(), p:getZ()
                    if pz == z then
                        local dx, dy = px - x, py - y
                        if (dx * dx + dy * dy) <= r2 then
                            MTD.notifyPlayer(p, text)
                        end
                    end
                end
            end
        end
        return
    end
    local p = getSpecificPlayer(0) or (getPlayer and getPlayer() or nil)
    if not p then return end
    local px, py, pz = p:getX(), p:getY(), p:getZ()
    if pz ~= z then return end
    local dx, dy = px - x, py - y
    if (dx * dx + dy * dy) <= r2 then
        MTD.notifyPlayer(p, text)
    end
end

-- ---------------------------------------------------------------------------
-- 0.1.6: player-visible emplacement status.
-- The server mirrors a compact status onto the world object's modData (md.MTD.st)
-- and pushes "EmpState" on change. The client reads those; it never asks the
-- server every frame.
-- ---------------------------------------------------------------------------
MTD.STATUS_CODE_VERSION = 2

function MTD.buildStatus(emp)
    if not emp then return nil end
    return {
        t = emp.type,
        h = math.max(0, math.floor(emp.health or 0)),
        mh = math.max(1, math.floor(emp.maxHealth or 1)),
        a = math.floor(emp.ammo or 0),
        ma = math.floor(emp.maxAmmo or 0),
        en = (emp.enabled ~= false),
        sr = emp._stopReason,
        bc = emp.broadcasting and true or false,
        ca = emp.claymoreArmed,
        ur = MTD.upgradeLevel and MTD.upgradeLevel(emp, "Reinforced") or (emp.upReinforced or 0),
        ua = MTD.upgradeLevel and MTD.upgradeLevel(emp, "AmmoRack") or (emp.upAmmoRack or 0),
        uo = MTD.upgradeLevel and MTD.upgradeLevel(emp, "Optics") or (emp.upOptics or 0),
        sc = MTD.normalizeSector and MTD.normalizeSector(emp.sector) or (emp.sector or "ALL"),
    }
end

local function sameStatus(a, b)
    if not a or not b then return false end
    return a.t == b.t and a.h == b.h and a.mh == b.mh and a.a == b.a and a.ma == b.ma
        and a.en == b.en and a.sr == b.sr and a.bc == b.bc and a.ca == b.ca
        and a.ur == b.ur and a.ua == b.ua and a.uo == b.uo and a.sc == b.sc
end
MTD.sameStatus = sameStatus

function MTD.statusUsesAmmo(typeKey)
    local def = MTD.getDef(typeKey)
    return def ~= nil and def.ammoType ~= nil and (def.maxAmmo or 0) > 0
end

-- Returns "destroyed" | "disabled" | "ammo" | nil.
function MTD.statusStopReason(st)
    if not st then return nil end
    if (st.h or 0) <= 0 or st.sr == "destroyed" then return "destroyed" end
    local def = MTD.getDef(st.t)
    if def and def.layer == "kill" and st.en == false then return "disabled" end
    if MTD.statusUsesAmmo(st.t) and (st.a or 0) <= 0 then return "ammo" end
    return nil
end

local STOP_KEY = {
    ammo = "IGUI_MTD_Status_StopAmmo",
    disabled = "IGUI_MTD_Status_StopDisabled",
    destroyed = "IGUI_MTD_Status_StopDestroyed",
}

-- 0.1.7: required ammo, named as the game names the item in the inventory.
local AMMO_NAME_KEY = {
    MGNest = "Base.556Bullets",
    SniperNest = "Base.308Bullets",
    Mortar = "MilitaryTowerDefense.MortarShell",
    ShotgunNest = "Base.ShotgunShells",
    GrenadeNest = "MilitaryTowerDefense.Round40mm",
    HMGNest = "Base.556Bullets",
    HeavyMortar = "MilitaryTowerDefense.MortarShell",
    FlamerNest = "Base.PetrolCan",
    FireMission = "MilitaryTowerDefense.SignalFlare",
}
local AMMO_NAME_FALLBACK = {
    MGNest = "5.56x45mm",
    SniperNest = "7.62x51mm",
    Mortar = "Mortar Shell",
    ShotgunNest = "Shotgun Shells",
    GrenadeNest = "40mm Round",
    HMGNest = "5.56x45mm",
    HeavyMortar = "Mortar Shell",
    FlamerNest = "Petrol Can",
    FireMission = "Signal Flare",
}

function MTD.requiredAmmoName(typeKey)
    local item = AMMO_NAME_KEY[typeKey]
    if not item then return nil end
    local name = nil
    if getItemNameFromFullType then
        name = getItemNameFromFullType(item)
    end
    if not name or name == "" or name == item then
        name = AMMO_NAME_FALLBACK[typeKey]
    end
    return name
end

local NEED_KEY = {
    MGNest = "IGUI_MTD_Status_NeedAmmo_MGNest",
    SniperNest = "IGUI_MTD_Status_NeedAmmo_SniperNest",
    Mortar = "IGUI_MTD_Status_NeedAmmo_Mortar",
    ShotgunNest = "IGUI_MTD_Status_NeedAmmo_ShotgunNest",
    GrenadeNest = "IGUI_MTD_Status_NeedAmmo_GrenadeNest",
    HMGNest = "IGUI_MTD_Status_NeedAmmo_HMGNest",
    HeavyMortar = "IGUI_MTD_Status_NeedAmmo_HeavyMortar",
    FlamerNest = "IGUI_MTD_Status_NeedAmmo_FlamerNest",
    FireMission = "IGUI_MTD_Status_NeedAmmo_FireMission",
}

function MTD.requiredAmmoStatusLine(typeKey)
    local k = NEED_KEY[typeKey]
    if not k then return nil end
    return getText(k)
end

-- Lines for menu / overlay. withName adds the emplacement name first.
function MTD.statusLines(st, withName)
    local lines = {}
    if not st then return lines end
    local def = MTD.getDef(st.t)
    if withName then
        lines[#lines + 1] = getText(def and def.displayKey or tostring(st.t))
    end
    lines[#lines + 1] = getText("IGUI_MTD_Status_HP", tostring(math.floor(st.h or 0)), tostring(math.floor(st.mh or 0)))
    if MTD.statusUsesAmmo(st.t) then
        lines[#lines + 1] = getText("IGUI_MTD_Status_Ammo", tostring(math.floor(st.a or 0)), tostring(math.floor(st.ma or 0)))
        -- 0.1.7: say which ammo this emplacement needs.
        local need = MTD.requiredAmmoStatusLine(st.t)
        if need then lines[#lines + 1] = need end
    end
    if def and def.tripFlare then
        lines[#lines + 1] = getText(st.ca == false and "IGUI_MTD_Status_TripFlareSpent" or "IGUI_MTD_Status_TripFlareArmed")
    elseif def and def.once then
        lines[#lines + 1] = getText(st.ca == false and "IGUI_MTD_Status_ClaymoreSpent" or "IGUI_MTD_Status_ClaymoreArmed")
    elseif def and def.layer == "kill" then
        lines[#lines + 1] = getText(st.en == false and "IGUI_MTD_Status_Off" or "IGUI_MTD_Status_On")
    end
    if st.t == "RadioAttractor" then
        lines[#lines + 1] = getText(st.bc and "IGUI_MTD_Status_BroadcastOn" or "IGUI_MTD_Status_BroadcastOff")
    end
    -- 0.1.31: upgrade levels + firing sector
    local ur = tonumber(st.ur) or 0
    local ua = tonumber(st.ua) or 0
    local uo = tonumber(st.uo) or 0
    if ur > 0 or ua > 0 or uo > 0 then
        lines[#lines + 1] = getText("IGUI_MTD_Status_Upgrades", tostring(ur), tostring(ua), tostring(uo))
    end
    local defKill = def and def.layer == "kill"
    if defKill then
        lines[#lines + 1] = getText("IGUI_MTD_Status_Sector", MTD.sectorDisplayName and MTD.sectorDisplayName(st.sc) or tostring(st.sc or "ALL"))
    end
    local reason = MTD.statusStopReason(st)
    if reason then
        lines[#lines + 1] = getText("IGUI_MTD_Status_Stopped", getText(STOP_KEY[reason]))
    end
    return lines
end

print("[MilitaryTowerDefense] MTD_Utils loaded (0.1.32)")

