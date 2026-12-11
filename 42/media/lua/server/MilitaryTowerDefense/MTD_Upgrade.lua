if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function countType(inv, fullType)
    if not inv or not inv.getItemCountRecurse then
        -- Fallback: scan recursively by removing candidates (not used).
        return 0
    end
    local ok, n = pcall(function() return inv:getItemCountRecurse(fullType) end)
    if ok and type(n) == "number" then return n end
    -- Older / alternate API
    local total = 0
    local it = inv:getFirstTypeRecurse(fullType)
    while it do
        total = total + 1
        -- cannot remove here; use getItemsFromFullType if available
        break
    end
    if total > 0 and inv.getItemsFromFullType then
        local list = inv:getItemsFromFullType(fullType, true)
        if list then return list:size() end
    end
    return total
end

local function removeN(inv, fullType, n)
    local removed = 0
    for i = 1, n do
        local it = inv:getFirstTypeRecurse(fullType)
        if not it then break end
        inv:Remove(it)
        removed = removed + 1
    end
    return removed == n
end

local function hasMats(inv, mats)
    for i = 1, #mats do
        local fullType, need = mats[i][1], mats[i][2]
        local have = 0
        if inv.getItemCountRecurse then
            local ok, n = pcall(function() return inv:getItemCountRecurse(fullType) end)
            if ok and type(n) == "number" then have = n end
        end
        if have < need then
            -- Fallback: try collecting one-by-one without removing
            have = 0
            if inv.getItemsFromFullType then
                local list = inv:getItemsFromFullType(fullType, true)
                if list then have = list:size() end
            elseif inv:getFirstTypeRecurse(fullType) then
                have = 1
                if need > 1 then return false end
            end
        end
        if have < need then return false end
    end
    return true
end

local function payCost(inv, track)
    if not inv then return false, "no_mats" end
    local kit = inv:getFirstTypeRecurse(track.kit)
    if kit then
        inv:Remove(kit)
        return true, "kit"
    end
    if not hasMats(inv, track.mats) then
        return false, "no_mats"
    end
    for i = 1, #track.mats do
        if not removeN(inv, track.mats[i][1], track.mats[i][2]) then
            return false, "no_mats"
        end
    end
    return true, "mats"
end

function MTD.upgradeEmplacement(player, key, trackId)
    if not MTD.upgradesEnabled() then return false, "disabled" end
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return false, "missing" end
    local def = MTD.getDef(emp.type)
    local track = MTD.UPGRADE_TRACKS[trackId]
    if not track then return false, "bad_track" end
    if not track.applies(def) then return false, "not_applicable" end
    local maxLv = MTD.maxUpgradeLevel()
    local cur = MTD.upgradeLevel(emp, trackId)
    if cur >= maxLv then return false, "max_level" end
    local inv = player and player:getInventory() or nil
    local okPay, how = payCost(inv, track)
    if not okPay then return false, how end

    emp[track.field] = cur + 1
    local oldMaxH = emp.maxHealth or MTD.effectiveMaxHealth(emp, def)
    -- Temporarily compute with new level
    local newMaxH = MTD.effectiveMaxHealth(emp, def)
    local newMaxA = MTD.effectiveMaxAmmo(emp, def)
    if trackId == "Reinforced" then
        local gained = math.max(0, newMaxH - oldMaxH)
        emp.maxHealth = newMaxH
        emp.health = math.min(newMaxH, (emp.health or oldMaxH) + gained)
        if MTD.syncIsoHealth then MTD.syncIsoHealth(emp) end
        -- Also raise IsoThumpable max health when API exists
        local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
        local iso = MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, emp.type) or nil
        if iso and iso.setMaxHealth then
            pcall(function() iso:setMaxHealth(newMaxH) end)
            pcall(function() iso:setHealth(emp.health) end)
            if iso.transmitModData then iso:transmitModData() end
        end
    elseif trackId == "AmmoRack" then
        emp.maxAmmo = newMaxA
    end
    -- Optics only affects effectiveRange at fire time.
    MTD.saveTransmit()
    if MTD.syncStatusToObjects then MTD.syncStatusToObjects(true) end
    return true, emp[track.field]
end

function MTD.setEmplacementSector(player, key, sector)
    if not MTD.sectorsEnabled() then return false, "disabled" end
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return false, "missing" end
    local def = MTD.getDef(emp.type)
    if not MTD.canUseSector(def) then return false, "not_applicable" end
    emp.sector = MTD.normalizeSector(sector)
    MTD.saveTransmit()
    if MTD.syncStatusToObjects then MTD.syncStatusToObjects(true) end
    return true, emp.sector
end

print("[MilitaryTowerDefense] MTD_Upgrade loaded (0.1.31)")
