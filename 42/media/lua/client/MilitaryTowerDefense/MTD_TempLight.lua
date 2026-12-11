-- Temporary flare / tripflare lights on the rendering side (client / singleplayer).
if isServer() then return end

require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.Client = MTD.Client or {}

local lights = {} -- id -> { light=IsoLightSource, untilMs=number }
local nextId = 1
local lastSweepMs = 0

function MTD.Client.addTempLight(args)
    if not args then return end
    local cell = getCell()
    if not cell or not cell.addLamppost then return end
    local x = args.x or 0
    local y = args.y or 0
    local z = args.z or 0
    local radius = args.radius or 16
    local r = args.r or 1.0
    local g = args.g or 0.7
    local b = args.b or 0.3
    local duration = args.durationMs or 15000
    local light = cell:addLamppost(x, y, z, r, g, b, radius)
    if not light then return end
    local id = nextId
    nextId = nextId + 1
    lights[id] = {
        light = light,
        untilMs = (MTD.nowMs and MTD.nowMs() or 0) + duration,
    }
end

local function sweep()
    local now = MTD.nowMs and MTD.nowMs() or 0
    if now - lastSweepMs < 500 then return end
    lastSweepMs = now
    local cell = getCell()
    local remove = {}
    for id, entry in pairs(lights) do
        if not entry or (entry.untilMs or 0) <= now then
            remove[#remove + 1] = id
        end
    end
    for i = 1, #remove do
        local id = remove[i]
        local entry = lights[id]
        if entry and entry.light and cell and cell.removeLamppost then
            cell:removeLamppost(entry.light)
        end
        lights[id] = nil
    end
end

Events.OnTick.Add(sweep)

print("[MilitaryTowerDefense] MTD_TempLight loaded (0.1.25)")
