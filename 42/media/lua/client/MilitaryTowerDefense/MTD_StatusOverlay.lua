if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_ClaymoreRange" -- 0.1.17: loaded before this file registers OnPreUIDraw

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- 0.1.6: small status panel above emplacements the mouse points at or the
-- player stands next to. Data comes from the object's modData mirror (md.MTD.st),
-- pushed "EmpState" / "HealthBar" messages, or (SP) the live server record.
-- No per-frame server requests, no zombie scans. Nearby squares are rescanned
-- every SCAN_MS; each frame only draws the few cached panels.
--
-- 0.1.10: only ONE full status panel is shown at a time, so panels of nearby
-- emplacements no longer overlap and cover each other's text.
--   * If the mouse points at an emplacement, that one gets the panel.
--   * Otherwise the emplacement the player stands next to (closest) gets it.
-- The chosen emplacement is published in MTD.Client._statusPanelKey /
-- _statusPanelRect so the always-on ammo labels can stay clear of the panel.

MTD.Client = MTD.Client or {}
MTD.Client._empState = MTD.Client._empState or {}

local SCAN_MS = 200
local MOUSE_TILES = 1.6
local STATE_TTL_MS = 600000

local panels = {}
local lastScanMs = -1
local disabled = false
local errorLogged = false

local function nowMs()
    return MTD.nowMs()
end

local function copyState(args)
    return {
        t = args.t or args.type,
        h = tonumber(args.h or args.health) or 0,
        mh = tonumber(args.mh or args.maxHealth) or 1,
        a = tonumber(args.a or args.ammo) or 0,
        ma = tonumber(args.ma or args.maxAmmo) or 0,
        en = (args.en ~= false) and (args.enabled ~= false),
        sr = args.sr or args.stopReason,
        bc = args.bc or args.broadcasting or false,
        ca = args.ca ~= nil and args.ca or args.claymoreArmed,
        at = nowMs(),
    }
end

function MTD.Client.applyEmpState(args)
    if not args then return end
    local key = args.key
    if not key and args.x then key = MTD.makeKey(args.x, args.y, args.z or 0) end
    if not key then return end
    MTD.Client._empState[key] = copyState(args)
end

-- HealthBar carries only HP; merge into the cached state if we have one.
local _addHealthBar = MTD.Client.addHealthBar
function MTD.Client.addHealthBar(args)
    if _addHealthBar then _addHealthBar(args) end
    if not args then return end
    local key = tostring(args.key or "")
    local st = MTD.Client._empState[key]
    if st then
        st.h = math.max(0, tonumber(args.health) or st.h)
        st.mh = math.max(1, tonumber(args.maxHealth) or st.mh)
        st.at = nowMs()
    end
end

local function findIso(sq)
    if not sq then return nil end
    local objs = sq:getSpecialObjects()
    if not objs then return nil end
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if o and instanceof(o, "IsoThumpable") then
            if o.hasModData and o:hasModData() then
                local md = o:getModData()
                if md and md.MTD and md.MTD.type then
                    return o, md.MTD
                end
            end
        end
    end
    return nil
end

-- Resolve the best status for an emplacement object.
function MTD.Client.resolveStatus(obj, key, mdMTD)
    local st = nil
    -- SP: server record is authoritative and live.
    if not isClient() and MTD.getData then
        local data = MTD.getData()
        local emp = data and data.emplacements and data.emplacements[key]
        if emp then st = MTD.buildStatus(emp) end
    end
    -- MP: pushed EmpState is sent with every mirror change; object modData is the
    -- persisted mirror (available right after the chunk loads).
    local pushed = MTD.Client._empState[key]
    if not st and pushed then
        st = pushed
    end
    if not st and mdMTD and mdMTD.st then
        st = copyState(mdMTD.st)
    end
    if not st then
        -- Fallback: type from modData, HP from the object itself.
        local t = mdMTD and mdMTD.type
        local def = t and MTD.getDef(t) or nil
        if not def then return nil end
        local h = def.maxHealth
        if obj and obj.getHealth then h = obj:getHealth() end
        st = { t = t, h = math.floor(h or 0), mh = def.maxHealth, a = 0, ma = def.maxAmmo or 0, en = true }
        st.unknownAmmo = MTD.statusUsesAmmo(t)
    end
    -- World damage lands on the IsoThumpable first; never show more HP than the object.
    if obj and obj.getHealth and st.h then
        local oh = obj:getHealth()
        if oh and oh < st.h then st.h = math.max(0, math.floor(oh)) end
    end
    return st
end

function MTD.Client.statusForObject(obj)
    if not obj or not obj.getSquare then return nil end
    local sq = obj:getSquare()
    if not sq then return nil end
    local md = obj:getModData()
    local key = MTD.makeKey(sq:getX(), sq:getY(), sq:getZ())
    return MTD.Client.resolveStatus(obj, key, md and md.MTD or nil), key
end

local function mouseWorld(player)
    if not screenToIsoX or not getMouseX then return nil, nil end
    local z = player:getZ() or 0
    local mx, my = getMouseX(), getMouseY()
    return screenToIsoX(0, mx, my, z), screenToIsoY(0, mx, my, z)
end

local function rescan()
    panels = {}
    MTD.Client._statusPanelKey = nil
    MTD.Client._statusPanelRect = nil
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then return end
    local cell = getCell()
    if not cell then return end
    local px, py, pz = player:getX(), player:getY(), math.floor(player:getZ() or 0)
    local wx, wy = mouseWorld(player)
    if type(wx) ~= "number" or type(wy) ~= "number" then wx, wy = nil, nil end
    local bestMouse = nil
    local seen = {}
    local r = 12
    local cx, cy = math.floor(px), math.floor(py)
    for dx = -r, r do
        for dy = -r, r do
            local x, y = cx + dx, cy + dy
            local sq = cell:getGridSquare(x, y, pz)
            local obj, mdMTD = findIso(sq)
            if obj then
                local ex, ey = x + 0.5, y + 0.5
                local dp = math.sqrt(MTD.dist2(px, py, ex, ey))
                local dm = wx and math.sqrt(MTD.dist2(wx, wy, ex, ey)) or 999
                -- 0.1.10: only the emplacement the mouse points at; no proximity popups.
                    local key = MTD.makeKey(x, y, pz)
                    if not seen[key] then
                        seen[key] = true
                        local st = MTD.Client.resolveStatus(obj, key, mdMTD)
                        if st then
                            local cand = { key = key, obj = obj, x = ex, y = ey, z = pz, st = st, dp = dp, dm = dm }
                            if dm <= MOUSE_TILES and (not bestMouse or dm < bestMouse.dm) then
                                bestMouse = cand
                            end
                        end
                    end
            end
        end
    end
    -- 0.1.10: one panel only, and only while the mouse points at an emplacement.
    local chosen = bestMouse
    if chosen then
        panels[1] = chosen
    end
    -- Drop stale pushed states occasionally.
    local now = nowMs()
    for k, v in pairs(MTD.Client._empState) do
        if v.at and now - v.at > STATE_TTL_MS then MTD.Client._empState[k] = nil end
    end
end

local function worldToScreen(x, y, z)
    if isoToScreenX and isoToScreenY then
        local sx = isoToScreenX(0, x, y, z or 0)
        local sy = isoToScreenY(0, x, y, z or 0)
        if type(sx) ~= "number" or type(sy) ~= "number" then return nil, nil end
        return sx, sy
    end
    return nil, nil
end

local function hpColor(frac)
    if frac > 0.55 then return 0.3, 0.9, 0.3 end
    if frac > 0.28 then return 0.95, 0.8, 0.15 end
    return 0.95, 0.25, 0.2
end

local function drawPanel(p)
    local sx, sy = worldToScreen(p.x, p.y, p.z)
    if not sx then return end
    -- Refresh status cheaply from the object so HP/ammo stay current between scans.
    local obj = p.obj
    if obj and obj.getSquare then
        local sq = obj:getSquare()
        if sq then
            local md = obj:getModData()
            local st = MTD.Client.resolveStatus(obj, p.key, md and md.MTD or nil)
            if st then p.st = st end
        end
    end
    local st = p.st
    local lines = MTD.statusLines(st, true)
    if st.unknownAmmo then
        -- Status not synced yet: don't claim 0 ammo.
        for i = #lines, 1, -1 do
            if lines[i] == getText("IGUI_MTD_Status_Ammo", "0", tostring(math.floor(st.ma or 0))) then
                lines[i] = getText("IGUI_MTD_Status_AmmoUnknown")
            end
        end
    end
    local tm = getTextManager()
    local font = UIFont.Small
    local lh = tm:getFontHeight(font)
    local w = 0
    for i = 1, #lines do
        w = math.max(w, tm:MeasureStringX(font, lines[i]))
    end
    local barH = 5
    local padX, padY = 6, 4
    local pw = math.max(w + padX * 2, 70)
    local ph = #lines * lh + padY * 2 + barH + 3
    -- Anchor above the sprite; sit above the damage health bar (drawn at sy - 28).
    local bottom = sy - 44
    local x = sx - pw * 0.5
    local y = bottom - ph
    -- Keep the panel on screen.
    local sw = getCore() and getCore():getScreenWidth() or 1920
    if x < 2 then x = 2 end
    if x + pw > sw - 2 then x = sw - 2 - pw end
    if y < 2 then y = 2 end
    local r = getRenderer()
    if not r then return end
    MTD.Client._statusPanelKey = p.key
    MTD.Client._statusPanelRect = { x = x - 1, y = y - 1, w = pw + 2, h = ph + 2 }
    r:renderRect(x - 1, y - 1, pw + 2, ph + 2, 0.35, 0.35, 0.3, 0.9)
    r:renderRect(x, y, pw, ph, 0.05, 0.05, 0.05, 0.78)
    local reason = MTD.statusStopReason(st)
    for i = 1, #lines do
        local cr, cg, cb = 0.92, 0.92, 0.88
        if i == 1 then cr, cg, cb = 0.95, 0.85, 0.5 end
        if reason and i == #lines then cr, cg, cb = 1.0, 0.45, 0.3 end
        tm:DrawString(font, x + padX, y + padY + (i - 1) * lh, lines[i], cr, cg, cb, 1)
    end
    local frac = math.max(0, math.min(1, (st.h or 0) / math.max(1, st.mh or 1)))
    local br, bg, bb = hpColor(frac)
    local bx = x + padX
    local by = y + padY + #lines * lh + 2
    local bw = pw - padX * 2
    r:renderRect(bx, by, bw, barH, 0.18, 0.18, 0.18, 0.9)
    r:renderRect(bx, by, bw * frac, barH, br, bg, bb, 0.95)
end

local function onPreUIDraw()
    if disabled then return end
    local ok, err = pcall(function()
        MTD.Client._statusPanelKey = nil
        MTD.Client._statusPanelRect = nil
        local now = nowMs()
        if now - lastScanMs >= SCAN_MS or now < lastScanMs then
            lastScanMs = now
            rescan()
        end
        -- 0.1.17: claymore detection ring goes under the status panel.
        if MTD.Client.drawClaymoreRange then
            MTD.Client.drawClaymoreRange()
        end
        for i = 1, #panels do
            local p = panels[i]
            -- Skip if the object was removed since the last scan.
            if p.obj and p.obj.getSquare and p.obj:getSquare() then
                drawPanel(p)
            end
        end
    end)
    if not ok then
        disabled = true
        MTD.Client._statusPanelKey = nil
        MTD.Client._statusPanelRect = nil
        if not errorLogged then
            errorLogged = true
            print("[MilitaryTowerDefense] MTD_StatusOverlay draw error, panel disabled: " .. tostring(err))
        end
    end
end

Events.OnPreUIDraw.Add(onPreUIDraw)

print("[MilitaryTowerDefense] MTD_StatusOverlay loaded (0.1.10 single panel)")
