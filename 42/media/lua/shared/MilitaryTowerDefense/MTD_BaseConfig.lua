-- Shared base rules: radii, item ids, echelon names.
-- Radii are suggested starting values (squad/platoon keep the old 40-tile range).
-- They have not been checked in game.

require "MilitaryTowerDefense/MTD_Defs"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.PORTABLE_TERMINAL = "MilitaryTowerDefense.KitTerminal"
MTD.SUPPLY_CACHE_ITEM = "MilitaryTowerDefense.SupplyCache"
MTD.SUPPLY_CAPACITY = 50
-- Vanilla military crate tile. It is a container sprite, not one of our fort tiles.
MTD.SUPPLY_SPRITE = "location_military_generic_01_0"
MTD.BASE_SCHEMA = 2

-- Tiles. 班/排 stay at the previous 40-tile assignment radius.
MTD.BASE_RADIUS = {
    squad = 40,
    platoon = 40,
    company = 70,
    battalion = 110,
}

MTD.ECHELON_ALIAS = {
    squad = "squad",
    platoon = "platoon",
    company = "company",
    battalion = "battalion",
    ["班"] = "squad",
    ["排"] = "platoon",
    ["连"] = "company",
    ["营"] = "battalion",
}

function MTD.normalizeEchelon(value)
    if value == nil then return "squad" end
    local key = MTD.ECHELON_ALIAS[value] or MTD.ECHELON_ALIAS[tostring(value)]
    if key then return key end
    return "squad"
end

function MTD.baseRadiusForEchelon(value)
    local echo = MTD.normalizeEchelon(value)
    return MTD.BASE_RADIUS[echo] or MTD.BASE_RADIUS.squad
end

function MTD.isStableBaseId(id)
    return type(id) == "string" and string.match(id, "^b%d+$") ~= nil
end

function MTD.playerHasPortableTerminal(player)
    if not player or not player.getInventory then return false end
    local fullType = MTD.PORTABLE_TERMINAL
    local inv = player:getInventory()
    if inv and inv.getFirstTypeRecurse and inv:getFirstTypeRecurse(fullType) then
        return true
    end
    if player.getAttachedItems then
        local attached = player:getAttachedItems()
        if attached and attached.size and attached.get then
            for i = 0, attached:size() - 1 do
                local item = attached:get(i)
                if item and item.getFullType and item:getFullType() == fullType then
                    return true
                end
            end
        end
    end
    return false
end

-- Supply cache is a placed container, not a second kind of base anchor.
if MTD.Defs and not MTD.Defs.SupplyCache then
    MTD.Defs.SupplyCache = {
        layer = "command",
        displayKey = "IGUI_MTD_Type_SupplyCache",
        sprite = MTD.SUPPLY_SPRITE,
        northSprite = MTD.SUPPLY_SPRITE,
        maxHealth = 180,
        block = false,
        kit = MTD.SUPPLY_CACHE_ITEM,
        isSupply = true,
    }
end
if MTD.KitToType then
    MTD.KitToType[MTD.SUPPLY_CACHE_ITEM] = "SupplyCache"
end

return MTD
