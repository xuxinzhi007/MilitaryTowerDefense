if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Sandbox"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- 0.1.9: persistent horde panel.
-- Shown while the player is near a base anchor (deployed command terminal or
-- radio attractor). Countdown is computed every frame from the base's
-- nextHordeAtHours and the current world age, so it keeps moving between
-- status updates. Status is requested once after entering the game, then every
-- REFRESH_MS of real time (never per frame). The server also pushes status when
-- a horde starts/ends or the attractor changes (see MTD.pushStatusToClients).

MTD.Client = MTD.Client or {}

local REFRESH_MS = 45000
local NEAR_BASE_TILES = 60
local FIRST_REQUEST_DELAY_MS = 1500
local PANEL_X = 16
local PANEL_Y = 110

local status = nil
local statusAtMs = 0
local lastRequestMs = nil
local enteredMs = nil
local requestedOnce = false

local function nowMs()
    return MTD.nowMs()
end

local function requestStatus()
    if MTD.Client and MTD.Client.requestStatus then
        lastRequestMs = nowMs()
        MTD.Client.requestStatus()
    end
end

MTD.Client.addStatusListener(function(s)
    if s and s.bases then
        status = s
        statusAtMs = nowMs()
    end
end)

local function onTick()
    local player = getSpecificPlayer(0) or (getPlayer and getPlayer() or nil)
    if not player then return end
    local now = nowMs()
    if not enteredMs then enteredMs = now end
    if not requestedOnce then
        if now - enteredMs >= FIRST_REQUEST_DELAY_MS then
            requestedOnce = true
            requestStatus()
        end
        return
    end
    if lastRequestMs and (now - lastRequestMs >= REFRESH_MS or now < lastRequestMs) then
        requestStatus()
    end
end
Events.OnTick.Add(onTick)

-- Nearest base whose anchor is within NEAR_BASE_TILES of the player (any floor,
-- horizontal distance). Returns nil when the player has no base nearby.
local function nearestBase(player)
    if not status or not status.bases then return nil, 0 end
    local px, py = player:getX(), player:getY()
    local best, bestD = nil, nil
    local count = 0
    for _, b in ipairs(status.bases) do
        if b.x and b.y then
            local d = math.sqrt(MTD.dist2(px, py, b.x + 0.5, b.y + 0.5))
            if d <= NEAR_BASE_TILES then
                count = count + 1
                if not bestD or d < bestD then
                    best, bestD = b, d
                end
            end
        end
    end
    return best, count
end

local function fmtCountdown(hours)
    if hours <= 0 then
        return getText("IGUI_MTD_Hud_Imminent")
    end
    local totalMin = math.floor(hours * 60 + 0.5)
    local d = math.floor(totalMin / (24 * 60))
    local h = math.floor((totalMin % (24 * 60)) / 60)
    local m = totalMin % 60
    if d > 0 then
        return getText("IGUI_MTD_Hud_TimeDH", tostring(d), tostring(h))
    end
    if h > 0 then
        return getText("IGUI_MTD_Hud_TimeHM", tostring(h), tostring(m))
    end
    return getText("IGUI_MTD_Hud_TimeM", tostring(math.max(1, m)))
end

-- Returns list of { text, r, g, b } lines, or nil when nothing should be shown.
local function buildLines(player)
    local base, count = nearestBase(player)
    if not base then return nil end
    local lines = {}
    local function add(text, r, g, b)
        lines[#lines + 1] = { text = text, r = r or 0.92, g = g or 0.92, b = b or 0.88 }
    end

    add(getText("IGUI_MTD_Hud_Title"), 0.95, 0.82, 0.40)

    local nowH = MTD.worldAgeHours()
    if base.hordeActive then
        add(getText("IGUI_MTD_Hud_Active", tostring(base.hordeWave or 0)), 1.0, 0.38, 0.28)
        add(getText("IGUI_MTD_Hud_Progress", tostring(base.hordeSpawned or 0), tostring(base.hordeTarget or 0)), 1.0, 0.70, 0.45)
        -- 0.1.19: one short line with the side the horde comes from.
        local dirKeys = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
        local dk = base.hordeDir and dirKeys[base.hordeDir] or nil
        if dk then
            add(getText("IGUI_MTD_Hud_Dir", getText("IGUI_MTD_Dir_" .. dk)), 1.0, 0.70, 0.45)
        end
    else
        local periodic = true
        if base.periodicEnabled ~= nil then
            periodic = base.periodicEnabled and true or false
        elseif MTD.getSandbox then
            periodic = MTD.getSandbox().EnablePeriodicHorde ~= false
        end
        if periodic then
            local left
            if base.nextHordeAtHours then
                left = base.nextHordeAtHours - nowH
            else
                -- Fallback: hours at status time minus game time elapsed since.
                left = (base.hoursToHorde or 0) - (nowH - (status.worldAgeHours or nowH))
            end
            local warn = left > 0 and left <= 12
            if warn then
                add(getText("IGUI_MTD_Hud_Next", fmtCountdown(left)), 1.0, 0.66, 0.22)
            else
                add(getText("IGUI_MTD_Hud_Next", fmtCountdown(left)), 0.92, 0.92, 0.88)
            end
        else
            add(getText("IGUI_MTD_Hud_PeriodicOff"), 0.70, 0.70, 0.66)
        end
        add(getText("IGUI_MTD_Hud_WaveDone", tostring(base.hordeWave or 0)), 0.75, 0.75, 0.70)
    end

    if base.attractorOn then
        add(getText("IGUI_MTD_Hud_AttrOn", tostring(base.attractorBy or "?")), 0.55, 0.85, 1.0)
    end
    if count > 1 then
        add(getText("IGUI_MTD_Hud_MultiBase", tostring(count)), 0.62, 0.62, 0.58)
    end
    return lines
end

local function drawPanel(lines)
    local tm = getTextManager()
    local r = getRenderer()
    if not tm or not r then return end
    local fontTitle = UIFont.Small
    local lh = tm:getFontHeight(fontTitle)
    local w = 0
    for i = 1, #lines do
        w = math.max(w, tm:MeasureStringX(fontTitle, lines[i].text))
    end
    local padX, padY = 8, 5
    local pw = w + padX * 2
    local ph = #lines * lh + padY * 2
    local x, y = PANEL_X, PANEL_Y
    r:renderRect(x - 1, y - 1, pw + 2, ph + 2, 0.45, 0.38, 0.20, 0.85)
    r:renderRect(x, y, pw, ph, 0.04, 0.04, 0.04, 0.70)
    for i = 1, #lines do
        local l = lines[i]
        tm:DrawString(fontTitle, x + padX, y + padY + (i - 1) * lh, l.text, l.r, l.g, l.b, 1)
    end
end

local function onPreUIDraw()
    if not status then return end
    local player = getSpecificPlayer(0) or (getPlayer and getPlayer() or nil)
    if not player then return end
    if player.isDead and player:isDead() then return end
    local lines = buildLines(player)
    if lines then
        drawPanel(lines)
    end
end
Events.OnPreUIDraw.Add(onPreUIDraw)

print("[MilitaryTowerDefense] MTD_HUD loaded (0.1.9 horde panel)")
