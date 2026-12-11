-- 0.1.14: short warm world light at explosions (visual only).
-- Mortar impact, claymore detonation and destroyed emplacements get one
-- IsoLightSource each, created through the same cell:addLamppost call the
-- searchlight uses, then faded and removed by this file.
-- No IsoFireManager.explode / StartSmoke: those start real fire and damage.
-- Client / singleplayer only (this folder is not loaded by a dedicated server).
if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
MTD.Client = MTD.Client or {}

local MAX_BLAST_LIGHTS = 6
-- Warm orange fireball light.
local BASE_R, BASE_G, BASE_B = 1.0, 0.55, 0.2

-- Per kind: peak radius (tiles), peak brightness, light duration (ms).
-- Durations end when the fireball turns into smoke in the sprite animation.
local PROFILE = {
    mortar = { radius = 11, peak = 1.0, durMs = 1700 },
    claymore = { radius = 7, peak = 0.85, durMs = 1100 },
    destroyed = { radius = 8, peak = 0.85, durMs = 1400 },
}

local lights = {} -- array of { light = IsoLightSource, born = ms, prof = table }
local errorLogged = false

local function nowMs()
    if MTD.nowMs then return MTD.nowMs() end
    return getTimestampMs and getTimestampMs() or (os.time() * 1000)
end

local function logOnce(msg)
    if errorLogged then return end
    errorLogged = true
    print("[MilitaryTowerDefense] blast light error: " .. tostring(msg))
end

local function removeAt(i)
    local e = lights[i]
    if e and e.light then
        local cell = getCell()
        if cell and cell.removeLamppost then
            local ok, err = pcall(function() cell:removeLamppost(e.light) end)
            if not ok then logOnce(err) end
        end
    end
    table.remove(lights, i)
end

function MTD.Client.clearBlastLights()
    for i = #lights, 1, -1 do
        removeAt(i)
    end
end

-- Called once per explosion, at the moment it starts.
function MTD.Client.addBlastLight(kind, x, y, z)
    local prof = PROFILE[kind]
    if not prof then return end
    local cell = getCell()
    if not cell or not cell.addLamppost then return end
    while #lights >= MAX_BLAST_LIGHTS do
        removeAt(1) -- oldest first
    end
    local ok, light = pcall(function()
        return cell:addLamppost(math.floor(x or 0), math.floor(y or 0), math.floor(z or 0),
            BASE_R * prof.peak, BASE_G * prof.peak, BASE_B * prof.peak, prof.radius)
    end)
    if not ok then
        logOnce(light)
        return
    end
    if light then
        lights[#lights + 1] = { light = light, born = nowMs(), prof = prof }
    end
end

-- Brightest and widest at detonation, fading and shrinking until the smoke phase.
local function intensityAt(t)
    if t < 0.06 then return 0.8 + 0.2 * (t / 0.06) end
    local k = (t - 0.06) / 0.94
    return (1 - k) * (1 - k)
end

local function updateLights()
    if #lights == 0 then return end
    local now = nowMs()
    for i = #lights, 1, -1 do
        local e = lights[i]
        local t = (now - e.born) / e.prof.durMs
        if t >= 1 or not e.light then
            removeAt(i)
        else
            local inten = intensityAt(t) * e.prof.peak
            local radius = math.max(2, math.floor(e.prof.radius * (1 - 0.55 * t) + 0.5))
            local ok, err = pcall(function()
                local l = e.light
                if l.setR then l:setR(BASE_R * inten) end
                if l.setG then l:setG(BASE_G * inten) end
                if l.setB then l:setB(BASE_B * inten) end
                if l.setRadius then l:setRadius(radius) end
            end)
            if not ok then
                logOnce(err)
                removeAt(i)
            end
        end
    end
end

-- Watch the tracer list that MTD_Tracers.lua fills from server FX messages.
local function scanTracers()
    local list = MTD.Client._tracers
    if not list then return end
    local now = nowMs()
    for i = 1, #list do
        local tr = list[i]
        if tr and not tr.blastLightDone then
            local kind = tr.kind
            if kind == "mortar" then
                local flight = tr.flight or 700
                if now - (tr.born or now) >= flight then
                    tr.blastLightDone = true
                    MTD.Client.addBlastLight("mortar", tr.x1, tr.y1, tr.z1)
                end
            elseif kind == "claymore" or kind == "destroyed" then
                tr.blastLightDone = true
                MTD.Client.addBlastLight(kind, tr.x0, tr.y0, tr.z0)
            end
        end
    end
end

local function onTick()
    local ok, err = pcall(scanTracers)
    if not ok then logOnce(err) end
    local ok2, err2 = pcall(updateLights)
    if not ok2 then
        logOnce(err2)
        pcall(MTD.Client.clearBlastLights)
    end
end

Events.OnTick.Add(onTick)
if Events.OnMainMenuEnter then
    Events.OnMainMenuEnter.Add(function() MTD.Client.clearBlastLights() end)
end

print("[MilitaryTowerDefense] MTD_BlastLight loaded (0.1.14)")