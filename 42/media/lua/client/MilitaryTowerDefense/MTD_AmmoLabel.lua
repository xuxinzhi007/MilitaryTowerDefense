if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- 0.1.7: always-on small ammo label above ammo-using emplacements (MG, sniper,
-- mortar): "弹药 32/200" + required ammo name, or "弹药耗尽" at 0.
-- Uses the same status sources as the 0.1.6 overlay (SP live record, pushed
-- EmpState, object modData mirror). No server requests, no zombie scans.
-- Squares around the player are rescanned every SCAN_MS; each frame only draws
-- the cached labels that are on screen.
--
-- 0.1.10: isoToScreenX returns only the screen X; the Y comes from isoToScreenY.
-- The old `local sx, sy = isoToScreenX(...)` left sy = nil, so `sy - 6` threw
-- "__sub not defined" every frame. Labels that overlap are now stacked upward
-- so they never cover each other, and a label under the status panel moves
-- above that panel. Any unexpected draw error is logged once, not every frame.

MTD.Client = MTD.Client or {}

local SCAN_MS = 400
local RADIUS = 20
local MAX_LABELS = 16

local labels = {}
local lastScanMs = -1
local disabled = false
local errorLogged = false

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

local function rescan()
    labels = {}
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then return end
    local cell = getCell()
    if not cell then return end
    local px, py, pz = player:getX(), player:getY(), math.floor(player:getZ() or 0)
    local cx, cy = math.floor(px), math.floor(py)
    local found = {}
    for dx = -RADIUS, RADIUS do
        for dy = -RADIUS, RADIUS do
            local x, y = cx + dx, cy + dy
            local sq = cell:getGridSquare(x, y, pz)
            local obj, mdMTD = findIso(sq)
            if obj and MTD.statusUsesAmmo(mdMTD.type) then
                local ex, ey = x + 0.5, y + 0.5
                local d = math.sqrt(MTD.dist2(px, py, ex, ey))
                if d <= RADIUS then
                    local key = MTD.makeKey(x, y, pz)
                    local st = MTD.Client.resolveStatus and MTD.Client.resolveStatus(obj, key, mdMTD) or nil
                    found[#found + 1] = { key = key, obj = obj, md = mdMTD, x = ex, y = ey, z = pz, st = st, d = d }
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.d < b.d end)
    for i = 1, math.min(MAX_LABELS, #found) do
        labels[#labels + 1] = found[i]
    end
end

local function worldToScreen(x, y, z)
    if not isoToScreenX or not isoToScreenY then return nil, nil end
    local sx = isoToScreenX(0, x, y, z or 0)
    local sy = isoToScreenY(0, x, y, z or 0)
    if type(sx) ~= "number" or type(sy) ~= "number" then return nil, nil end
    if sx ~= sx or sy ~= sy then return nil, nil end
    return sx, sy
end

local function overlaps(a, b)
    return a.x < b.x + b.w + 2 and b.x < a.x + a.w + 2
        and a.y < b.y + b.h + 2 and b.y < a.y + a.h + 2
end

-- Build the text and size of one label. Returns nil when nothing to draw.
local function prepareLabel(l)
    local obj = l.obj
    if not obj or not obj.getSquare or not obj:getSquare() then return nil end
    local md = obj:getModData()
    if MTD.Client.resolveStatus then
        local st = MTD.Client.resolveStatus(obj, l.key, md and md.MTD or l.md)
        if st then l.st = st end
    end
    local st = l.st
    if not st or not MTD.statusUsesAmmo(st.t) then return nil end
    local sx, sy = worldToScreen(l.x, l.y, l.z)
    if not sx then return nil end

    local a = math.floor(st.a or 0)
    local ma = math.floor(st.ma or 0)
    local line1, empty, unknown
    if st.unknownAmmo then
        line1 = getText("IGUI_MTD_Label_AmmoUnknown")
        unknown = true
    elseif a <= 0 then
        line1 = getText("IGUI_MTD_Label_AmmoEmpty", "0", tostring(ma))
        empty = true
    else
        line1 = getText("IGUI_MTD_Label_Ammo", tostring(a), tostring(ma))
    end
    local need = MTD.requiredAmmoName and MTD.requiredAmmoName(st.t) or nil
    local line2 = need and getText("IGUI_MTD_Label_NeedAmmo", need) or nil

    local tm = getTextManager()
    local font = UIFont.Small
    local lh = tm:getFontHeight(font)
    local w = tm:MeasureStringX(font, line1)
    if line2 then w = math.max(w, tm:MeasureStringX(font, line2)) end
    local n = line2 and 2 or 1
    local padX, padY = 4, 2
    local pw = w + padX * 2
    local ph = n * lh + padY * 2

    -- Just above the tile the emplacement stands on.
    local x = sx - pw * 0.5
    local y = (sy - 6) - ph
    return {
        key = l.key, sx = sx, sy = sy, x = x, y = y, w = pw, h = ph,
        line1 = line1, line2 = line2, empty = empty, unknown = unknown,
        lh = lh, padX = padX, padY = padY,
    }
end

local function drawPrepared(p)
    local r = getRenderer()
    if not r then return end
    local tm = getTextManager()
    local font = UIFont.Small
    r:renderRect(p.x, p.y, p.w, p.h, 0.02, 0.02, 0.02, 0.6)
    local cr, cg, cb = 0.95, 0.92, 0.75
    if p.empty then cr, cg, cb = 1.0, 0.35, 0.25 end
    if p.unknown then cr, cg, cb = 0.75, 0.75, 0.75 end
    local tx = p.x + p.w * 0.5 - tm:MeasureStringX(font, p.line1) * 0.5
    tm:DrawString(font, tx, p.y + p.padY, p.line1, cr, cg, cb, 1)
    if p.line2 then
        tx = p.x + p.w * 0.5 - tm:MeasureStringX(font, p.line2) * 0.5
        tm:DrawString(font, tx, p.y + p.padY + p.lh, p.line2, 0.8, 0.85, 0.95, 1)
    end
end

local function drawAll()
    local sw = getCore() and getCore():getScreenWidth() or 1920
    local sh = getCore() and getCore():getScreenHeight() or 1080
    local panelKey = MTD.Client._statusPanelKey
    local panelRect = MTD.Client._statusPanelRect
    local prepared = {}
    for i = 1, #labels do
        local p = prepareLabel(labels[i])
        if p then prepared[#prepared + 1] = p end
    end
    -- Lower labels (closer to the bottom of the screen) keep their place first.
    table.sort(prepared, function(a, b)
        if a.sy ~= b.sy then return a.sy > b.sy end
        return a.sx < b.sx
    end)
    local placed = {}
    for i = 1, #prepared do
        local p = prepared[i]
        -- The full status panel already shows ammo for its emplacement.
        if not (panelKey and p.key == panelKey) then
            local guard = 0
            local moved = true
            while moved and guard < 24 do
                moved = false
                guard = guard + 1
                if panelRect and overlaps(p, panelRect) then
                    p.y = panelRect.y - p.h - 3
                    moved = true
                end
                for j = 1, #placed do
                    if overlaps(p, placed[j]) then
                        p.y = placed[j].y - p.h - 3
                        moved = true
                    end
                end
            end
            placed[#placed + 1] = p
            if not (p.x + p.w < 0 or p.x > sw or p.y + p.h < 0 or p.y > sh) then
                drawPrepared(p)
            end
        end
    end
end

local function onPreUIDraw()
    if disabled then return end
    local ok, err = pcall(function()
        local now = MTD.nowMs()
        if now - lastScanMs >= SCAN_MS or now < lastScanMs then
            lastScanMs = now
            rescan()
        end
        drawAll()
    end)
    if not ok then
        disabled = true
        if not errorLogged then
            errorLogged = true
            print("[MilitaryTowerDefense] MTD_AmmoLabel draw error, labels disabled: " .. tostring(err))
        end
    end
end

Events.OnPreUIDraw.Add(onPreUIDraw)

print("[MilitaryTowerDefense] MTD_AmmoLabel loaded (0.1.10)")
