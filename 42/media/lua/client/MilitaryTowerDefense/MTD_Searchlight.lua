-- Searchlight real light, created on the rendering side (client / singleplayer).
-- IsoLightSource is a local render light; dedicated servers do not render, so the
-- light is managed here from the synced emplacement list (global ModData).
if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local lights = {} -- key -> IsoLightSource
local lastCheckMs = 0
local CHECK_MS = 1500

local function searchlightShouldBeOn(emp, sb)
    if not emp or emp.type ~= "Searchlight" then return false end
    if not emp.enabled then return false end
    if (emp.health or 0) <= 0 then return false end
    local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
    if not sq then return false end
    -- 0.1.16: no power requirement. haveElectricity() only reports generator
    -- power, which kept outdoor searchlights dark.
    return true
end

local function addLight(emp)
    local def = MTD.getDef("Searchlight")
    local radius = (def and def.lightRadius) or 20
    local cell = getCell()
    if not cell or not cell.addLamppost then return nil end
    -- Warm white floodlight
    return cell:addLamppost(emp.x, emp.y, emp.z, 1.0, 0.95, 0.8, radius)
end

local function removeLight(key)
    local light = lights[key]
    if light then
        local cell = getCell()
        if cell and cell.removeLamppost then
            cell:removeLamppost(light)
        end
    end
    lights[key] = nil
end

function MTD.updateSearchlights()
    local data = ModData.get(MTD.MODDATA_KEY)
    local sb = MTD.getSandbox()
    local wanted = {}
    if data and data.emplacements then
        for key, emp in pairs(data.emplacements) do
            if searchlightShouldBeOn(emp, sb) then
                wanted[key] = emp
            end
        end
    end
    for key, _ in pairs(lights) do
        if not wanted[key] then removeLight(key) end
    end
    for key, emp in pairs(wanted) do
        if not lights[key] then
            local l = addLight(emp)
            if l then lights[key] = l end
        end
    end
end

local function onTick()
    local now = MTD.nowMs()
    if now - lastCheckMs < CHECK_MS then return end
    lastCheckMs = now
    MTD.updateSearchlights()
end

Events.OnTick.Add(onTick)

print("[MilitaryTowerDefense] MTD_Searchlight loaded")
