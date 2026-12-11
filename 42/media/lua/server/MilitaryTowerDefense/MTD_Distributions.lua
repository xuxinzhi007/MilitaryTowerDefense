-- Firebase 0.1.25: small chance of field logistics in army / police / gun-store ammo storage.
-- Uses the standard ProceduralDistributions.list insert pattern for Build 42.
require "Items/ProceduralDistributions"

local function add(listName, item, weight)
    local list = ProceduralDistributions and ProceduralDistributions.list
    if not list then return end
    local tab = list[listName]
    if not tab or not tab.items then return end
    table.insert(tab.items, item)
    table.insert(tab.items, weight)
end

-- Keep weights low so this stays a military find, not free ammo.
add("ArmyStorageGuns", "MilitaryTowerDefense.AmmoCrate556", 1)
add("ArmyStorageGuns", "MilitaryTowerDefense.AmmoCrate308", 0.5)
add("ArmyStorageGuns", "MilitaryTowerDefense.MortarShellCrate", 0.3)
add("ArmyStorageGuns", "MilitaryTowerDefense.FieldRepairKit", 1)
add("ArmyStorageGuns", "MilitaryTowerDefense.KitTripFlare", 0.5)
add("ArmyStorageGuns", "MilitaryTowerDefense.SignalFlare", 1)

add("PoliceStorageGuns", "MilitaryTowerDefense.AmmoCrate556", 0.4)
add("PoliceStorageGuns", "MilitaryTowerDefense.FieldRepairKit", 0.5)
add("PoliceStorageGuns", "MilitaryTowerDefense.SignalFlare", 0.8)

add("GunStoreAmmunition", "MilitaryTowerDefense.AmmoCrate556", 0.3)
add("GunStoreAmmunition", "MilitaryTowerDefense.AmmoCrate308", 0.2)
add("GunStoreAmmunition", "MilitaryTowerDefense.SignalFlare", 0.4)

add("ArmyStorageAmmunition", "MilitaryTowerDefense.AmmoCrate556", 1)
add("ArmyStorageAmmunition", "MilitaryTowerDefense.AmmoCrate308", 0.6)
add("ArmyStorageAmmunition", "MilitaryTowerDefense.MortarShellCrate", 0.4)
add("ArmyStorageAmmunition", "MilitaryTowerDefense.SupplyCrate", 0.2)

add("ArmyStorageGuns", "MilitaryTowerDefense.ShotgunShellCrate", 0.4)
add("ArmyStorageGuns", "MilitaryTowerDefense.Round40mmCrate", 0.3)
add("ArmyStorageGuns", "MilitaryTowerDefense.FieldMedkit", 0.8)
add("ArmyStorageGuns", "MilitaryTowerDefense.KitMotionSensor", 0.3)
add("ArmyStorageMedical", "MilitaryTowerDefense.FieldMedkit", 1.5)
add("GunStoreAmmunition", "MilitaryTowerDefense.ShotgunShellCrate", 0.4)
add("PoliceStorageGuns", "MilitaryTowerDefense.ShotgunShellCrate", 0.5)
add("PoliceStorageGuns", "MilitaryTowerDefense.FieldMedkit", 0.4)

print("[MilitaryTowerDefense] MTD_Distributions loaded (0.1.26)")
