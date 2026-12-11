require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"

-- Shared upgrade tracks + firing sectors (0.1.31).
-- Loaded by client and server. Combat uses sectors; upgrades mutate emp ModData.

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- PZ world: +x east, +y south (same as MTD_Horde).
MTD.SECTOR_ORDER = { "ALL", "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
MTD.SECTOR_DIR_KEYS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
MTD.SECTOR_DIR_VEC = {
    N  = { 0, -1 },
    NE = { 0.7071, -0.7071 },
    E  = { 1, 0 },
    SE = { 0.7071, 0.7071 },
    S  = { 0, 1 },
    SW = { -0.7071, 0.7071 },
    W  = { -1, 0 },
    NW = { -0.7071, -0.7071 },
}

function MTD.normalizeSector(sector)
    if sector == nil or sector == "" then return "ALL" end
    sector = tostring(sector)
    if sector == "ALL" then return "ALL" end
    if MTD.SECTOR_DIR_VEC[sector] then return sector end
    -- numeric 1..8 from older horde-style ids
    local n = tonumber(sector)
    if n and MTD.SECTOR_DIR_KEYS[n] then
        return MTD.SECTOR_DIR_KEYS[n]
    end
    return "ALL"
end

function MTD.sectorDisplayName(sector)
    sector = MTD.normalizeSector(sector)
    if sector == "ALL" then
        return getText("IGUI_MTD_Sector_ALL")
    end
    return getText("IGUI_MTD_Dir_" .. sector)
end

-- Half-width of one of eight equal sectors (~22.5 deg).
local SECTOR_HALF = math.pi / 8

local function angleDiff(a, b)
    local d = a - b
    while d > math.pi do d = d - 2 * math.pi end
    while d < -math.pi do d = d + 2 * math.pi end
    return d
end

function MTD.pointInSector(ex, ey, tx, ty, sector)
    sector = MTD.normalizeSector(sector)
    if sector == "ALL" then return true end
    local vec = MTD.SECTOR_DIR_VEC[sector]
    if not vec then return true end
    local dx = (tx or 0) - (ex or 0)
    local dy = (ty or 0) - (ey or 0)
    if dx == 0 and dy == 0 then return true end
    local ang = math.atan2(dy, dx)
    local centre = math.atan2(vec[2], vec[1])
    return math.abs(angleDiff(ang, centre)) <= (SECTOR_HALF + 0.0001)
end

-- Upgrade track ids stored on emp: upReinforced / upAmmoRack / upOptics
MTD.UPGRADE_TRACKS = {
    Reinforced = {
        field = "upReinforced",
        displayKey = "IGUI_MTD_Upgrade_Reinforced",
        menuKey = "ContextMenu_MTD_Upgrade_Reinforced",
        -- +25% maxHealth per level vs base def
        healthBonusPerLevel = 0.25,
        kit = "MilitaryTowerDefense.ReinforceKit",
        -- material alternative (all required) if no kit
        mats = {
            { "Base.Plank", 2 },
            { "Base.SheetMetal", 1 },
            { "Base.ScrapMetal", 1 },
        },
        applies = function(def)
            return def ~= nil
        end,
    },
    AmmoRack = {
        field = "upAmmoRack",
        displayKey = "IGUI_MTD_Upgrade_AmmoRack",
        menuKey = "ContextMenu_MTD_Upgrade_AmmoRack",
        ammoBonusPerLevel = 0.30,
        kit = "MilitaryTowerDefense.AmmoRackKit",
        mats = {
            { "Base.MetalPipe", 2 },
            { "Base.SheetMetal", 1 },
        },
        applies = function(def)
            return def ~= nil and def.ammoType ~= nil and (def.maxAmmo or 0) > 0
        end,
    },
    Optics = {
        field = "upOptics",
        displayKey = "IGUI_MTD_Upgrade_Optics",
        menuKey = "ContextMenu_MTD_Upgrade_Optics",
        rangeBonusPerLevel = 0.15,
        kit = "MilitaryTowerDefense.OpticsKit",
        mats = {
            { "Base.ElectronicsScrap", 2 },
            { "Base.LightBulb", 1 },
        },
        applies = function(def)
            return def ~= nil and def.layer == "kill" and def.range ~= nil and not def.once
        end,
    },
}

MTD.UPGRADE_ORDER = { "Reinforced", "AmmoRack", "Optics" }

function MTD.upgradeLevel(emp, trackId)
    if not emp then return 0 end
    local track = MTD.UPGRADE_TRACKS[trackId]
    if not track then return 0 end
    local v = emp[track.field]
    if type(v) ~= "number" then return 0 end
    if v < 0 then return 0 end
    return math.floor(v)
end

function MTD.maxUpgradeLevel()
    local sb = MTD.getSandbox and MTD.getSandbox() or nil
    local m = sb and sb.MaxUpgradeLevel or 3
    if type(m) ~= "number" then m = 3 end
    if m < 0 then m = 0 end
    if m > 5 then m = 5 end
    return math.floor(m)
end

function MTD.upgradesEnabled()
    local sb = MTD.getSandbox and MTD.getSandbox() or nil
    if not sb then return true end
    return sb.EnableUpgrades ~= false
end

function MTD.sectorsEnabled()
    local sb = MTD.getSandbox and MTD.getSandbox() or nil
    if not sb then return true end
    return sb.EnableSectors ~= false
end

function MTD.effectiveSector(emp)
    if not MTD.sectorsEnabled() then return "ALL" end
    return MTD.normalizeSector(emp and emp.sector or "ALL")
end

function MTD.canUseSector(def)
    return def ~= nil and def.layer == "kill"
end

function MTD.effectiveMaxHealth(emp, def)
    def = def or (emp and MTD.getDef(emp.type)) or nil
    if not def then return emp and emp.maxHealth or 1 end
    local base = def.maxHealth or 100
    local lv = MTD.upgradeLevel(emp, "Reinforced")
    local bonus = MTD.UPGRADE_TRACKS.Reinforced.healthBonusPerLevel or 0.25
    return math.max(1, math.floor(base * (1 + bonus * lv) + 0.5))
end

function MTD.effectiveMaxAmmo(emp, def)
    def = def or (emp and MTD.getDef(emp.type)) or nil
    if not def then return emp and emp.maxAmmo or 0 end
    local base = def.maxAmmo or 0
    if base <= 0 then return 0 end
    local lv = MTD.upgradeLevel(emp, "AmmoRack")
    local bonus = MTD.UPGRADE_TRACKS.AmmoRack.ammoBonusPerLevel or 0.30
    return math.max(0, math.floor(base * (1 + bonus * lv) + 0.5))
end

function MTD.effectiveRange(emp, def, sb)
    def = def or (emp and MTD.getDef(emp.type)) or nil
    if not def then return 10 end
    sb = sb or (MTD.getSandbox and MTD.getSandbox()) or {}
    local base = (def.range or 10) * (sb.TurretRangeMult or 1)
    local lv = MTD.upgradeLevel(emp, "Optics")
    local bonus = MTD.UPGRADE_TRACKS.Optics.rangeBonusPerLevel or 0.15
    return base * (1 + bonus * lv)
end

function MTD.syncUpgradeCaps(emp)
    if not emp then return end
    local def = MTD.getDef(emp.type)
    if not def then return end
    local newH = MTD.effectiveMaxHealth(emp, def)
    local oldH = emp.maxHealth or newH
    if newH ~= oldH then
        -- Keep damage ratio when caps change (pickup restore / migration).
        local ratio = 1
        if oldH > 0 then
            ratio = math.max(0, math.min(1, (emp.health or oldH) / oldH))
        end
        emp.maxHealth = newH
        emp.health = math.max(1, math.floor(newH * ratio + 0.5))
        if emp.health > newH then emp.health = newH end
    else
        emp.maxHealth = newH
    end
    if def.ammoType and (def.maxAmmo or 0) > 0 then
        emp.maxAmmo = MTD.effectiveMaxAmmo(emp, def)
        if (emp.ammo or 0) > emp.maxAmmo then
            emp.ammo = emp.maxAmmo
        end
    end
end

function MTD.readKitUpgradeData(item)
    if not item or not item.getModData then return nil end
    local md = item:getModData()
    if not md or not md.MTD_Upgrade then return nil end
    local u = md.MTD_Upgrade
    return {
        upReinforced = tonumber(u.r or u.upReinforced) or 0,
        upAmmoRack = tonumber(u.a or u.upAmmoRack) or 0,
        upOptics = tonumber(u.o or u.upOptics) or 0,
        sector = MTD.normalizeSector(u.s or u.sector),
    }
end

function MTD.writeKitUpgradeData(item, emp)
    if not item or not item.getModData or not emp then return end
    local md = item:getModData()
    if not md then return end
    md.MTD_Upgrade = {
        r = MTD.upgradeLevel(emp, "Reinforced"),
        a = MTD.upgradeLevel(emp, "AmmoRack"),
        o = MTD.upgradeLevel(emp, "Optics"),
        s = MTD.normalizeSector(emp.sector),
    }
end

function MTD.applyKitUpgradeData(emp, data)
    if not emp or not data then return end
    emp.upReinforced = math.max(0, math.floor(tonumber(data.upReinforced) or 0))
    emp.upAmmoRack = math.max(0, math.floor(tonumber(data.upAmmoRack) or 0))
    emp.upOptics = math.max(0, math.floor(tonumber(data.upOptics) or 0))
    emp.sector = MTD.normalizeSector(data.sector)
    MTD.syncUpgradeCaps(emp)
end

print("[MilitaryTowerDefense] MTD_Systems loaded (0.1.31 upgrades+sectors)")
