if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Sandbox"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
MTD.Client = MTD.Client or {}

-- 0.1.17: claymore detection range display.
-- Server check (MTD_Combat.lua): zombiesInRange(emp.x, emp.y, emp.z, range) with
-- range = def.range * TurretRangeMult, dist^2 <= range^2, same z.
-- emp.x / emp.y are the integer grid coordinates of the mine's square, i.e. the
-- square's corner (its north/top vertex on screen), NOT the square centre.
-- So the ring is centred on (x, y) of that square and uses the same radius.
--
-- Shown:
--   * while placing a claymore kit: ring around the cursor square;
--   * while the mouse points at a deployed, still armed claymore (same
--     "mouse points at" rule as the status panel). Moving the mouse away hides it.
--     Walking near a claymore does not show it.
-- Drawn in OnPreUIDraw from MTD_StatusOverlay BEFORE the status panel, so the
-- panel stays on top of the ring.
-- Lines are quads made with renderPoly (4 vertices, 12 args, checked with javap).

local SEGMENTS = 48
local MOUSE_TILES = 1.6 -- same as MTD_StatusOverlay
local SCAN_MS = 150
local RING_R, RING_G, RING_B, RING_A = 1.0, 0.72, 0.18, 0.85
local EDGE_R, EDGE_G, EDGE_B, EDGE_A = 0.05, 0.03, 0.0, 0.55

local disabled = false
local errorLogged = false
local hover = nil
local lastScanMs = -1

local function nowMs()
    if MTD.nowMs then return MTD.nowMs() end
    return getTimestampMs and getTimestampMs() or 0
end

local function claymoreRadius()
    local def = MTD.getDef and MTD.getDef("Claymore") or nil
    local base = def and def.range or 4
    local mult = 1
    if MTD.getSandbox then
        local sb = MTD.getSandbox()
        mult = sb and sb.TurretRangeMult or 1
    end
    local r = base * mult
    if type(r) ~= "number" or r <= 0 then r = base end
    return r
end

local function worldToScreen(x, y, z)
    if not isoToScreenX or not isoToScreenY then return nil, nil end
    -- isoToScreenX returns only the screen X; Y must come from isoToScreenY.
    local sx = isoToScreenX(0, x, y, z or 0)
    local sy = isoToScreenY(0, x, y, z or 0)
    if type(sx) ~= "number" or type(sy) ~= "number" then return nil, nil end
    return sx, sy
end

local function drawSegment(renderer, x0, y0, x1, y1, hw, r, g, b, a)
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.01 then return end
    local nx = -dy / len * hw
    local ny = dx / len * hw
    renderer:renderPoly(
        x0 + nx, y0 + ny,
        x1 + nx, y1 + ny,
        x1 - nx, y1 - ny,
        x0 - nx, y0 - ny,
        r, g, b, a
    )
end

-- Ground circle of world radius `radius` around world point (cx, cy, cz).
local function drawGroundRing(cx, cy, cz, radius)
    local renderer = getRenderer()
    if not renderer then return end
    -- Screen pixels per world tile along +x, for zoom-aware line width.
    local ax = worldToScreen(cx, cy, cz)
    local bx, by = worldToScreen(cx + 1, cy, cz)
    local ay = select(2, worldToScreen(cx, cy, cz))
    local ppt = 32
    if ax and bx and ay and by then
        local d = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay))
        if d >= 4 then ppt = d end
    end
    local hw = math.max(1, ppt * 0.045)
    local pts = {}
    for i = 0, SEGMENTS do
        local ang = (i / SEGMENTS) * math.pi * 2
        local wx = cx + math.cos(ang) * radius
        local wy = cy + math.sin(ang) * radius
        local sx, sy = worldToScreen(wx, wy, cz)
        if not sx then return end
        pts[#pts + 1] = { sx, sy }
    end
    -- Dark edge first so the ring stays readable on bright ground.
    for pass = 1, 2 do
        for i = 1, #pts - 1 do
            local p, q = pts[i], pts[i + 1]
            if pass == 1 then
                drawSegment(renderer, p[1], p[2], q[1], q[2], hw + math.max(1, hw * 0.6), EDGE_R, EDGE_G, EDGE_B, EDGE_A)
            else
                drawSegment(renderer, p[1], p[2], q[1], q[2], hw, RING_R, RING_G, RING_B, RING_A)
            end
        end
    end
    -- Four short ticks at the axis ends (the 4-tile points in each direction).
    local tick = radius * 0.12
    for k = 0, 3 do
        local ang = k * math.pi * 0.5
        local ux, uy = math.cos(ang), math.sin(ang)
        local x0, y0 = worldToScreen(cx + ux * (radius - tick), cy + uy * (radius - tick), cz)
        local x1, y1 = worldToScreen(cx + ux * (radius + tick), cy + uy * (radius + tick), cz)
        if x0 and x1 then
            drawSegment(renderer, x0, y0, x1, y1, hw, RING_R, RING_G, RING_B, RING_A)
        end
    end
end

-- Placement cursor: returns square x, y, z when the player is placing a claymore.
local function placementSquare()
    local cell = getCell()
    if not cell or not cell.getDrag then return nil end
    local drag = cell:getDrag(0)
    if not drag or type(drag) ~= "table" then return nil end
    if drag.typeKey ~= "Claymore" then return nil end
    local sq = drag.square
    if sq and sq.getX then
        return sq:getX(), sq:getY(), sq:getZ()
    end
    -- Fallback: square under the mouse at the player's level.
    local player = getSpecificPlayer(0) or getPlayer()
    if not player or not screenToIsoX or not getMouseX then return nil end
    local z = math.floor(player:getZ() or 0)
    local wx = screenToIsoX(0, getMouseX(), getMouseY(), z)
    local wy = screenToIsoY(0, getMouseX(), getMouseY(), z)
    if type(wx) ~= "number" or type(wy) ~= "number" then return nil end
    return math.floor(wx), math.floor(wy), z
end

local function findIso(sq)
    if not sq then return nil, nil end
    local objs = sq:getSpecialObjects()
    if not objs then return nil, nil end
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
    return nil, nil
end

local function mouseWorld(player)
    if not screenToIsoX or not screenToIsoY or not getMouseX then return nil, nil end
    local z = player:getZ() or 0
    local mx, my = getMouseX(), getMouseY()
    return screenToIsoX(0, mx, my, z), screenToIsoY(0, mx, my, z)
end

local function isWaitingClaymore(obj, key, mdMTD)
    if not mdMTD or mdMTD.type ~= "Claymore" then return false end
    local st = nil
    if MTD.Client.resolveStatus then
        st = MTD.Client.resolveStatus(obj, key, mdMTD)
    end
    if st then
        if st.ca == false then return false end
        if (st.h or 1) <= 0 then return false end
        if st.en == false then return false end
    end
    return true
end

-- Same rule as the status panel: the emplacement closest to the mouse within
-- MOUSE_TILES of its square centre. Only a waiting claymore gets a ring.
local function rescanHover()
    hover = nil
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then return end
    local cell = getCell()
    if not cell then return end
    local wx, wy = mouseWorld(player)
    if type(wx) ~= "number" or type(wy) ~= "number" then return end
    local pz = math.floor(player:getZ() or 0)
    local cx, cy = math.floor(player:getX()), math.floor(player:getY())
    local best, bestDm = nil, nil
    local r = 12
    for dx = -r, r do
        for dy = -r, r do
            local x, y = cx + dx, cy + dy
            local obj, mdMTD = findIso(cell:getGridSquare(x, y, pz))
            if obj then
                local ddx, ddy = wx - (x + 0.5), wy - (y + 0.5)
                local dm = math.sqrt(ddx * ddx + ddy * ddy)
                if dm <= MOUSE_TILES and (not bestDm or dm < bestDm) then
                    bestDm = dm
                    best = { obj = obj, md = mdMTD, x = x, y = y, z = pz }
                end
            end
        end
    end
    if not best then return end
    local key = MTD.makeKey(best.x, best.y, best.z)
    if isWaitingClaymore(best.obj, key, best.md) then
        best.key = key
        hover = best
    end
end

-- Each frame: the cached claymore must still exist and the mouse must still
-- point at it, so the ring disappears as soon as the mouse moves away.
local function hoverStillValid()
    local h = hover
    if not h then return false end
    if not h.obj or not h.obj.getSquare or not h.obj:getSquare() then return false end
    local sq = h.obj:getSquare()
    if sq:getX() ~= h.x or sq:getY() ~= h.y then return false end
    local obj, mdMTD = findIso(sq)
    if obj ~= h.obj then return false end
    if not isWaitingClaymore(obj, h.key, mdMTD) then return false end
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then return false end
    local wx, wy = mouseWorld(player)
    if type(wx) ~= "number" or type(wy) ~= "number" then return false end
    local ddx, ddy = wx - (h.x + 0.5), wy - (h.y + 0.5)
    return math.sqrt(ddx * ddx + ddy * ddy) <= MOUSE_TILES
end

-- Called by MTD_StatusOverlay before it draws the status panel.
function MTD.Client.drawClaymoreRange()
    if disabled then return end
    local ok, err = pcall(function()
        local radius = claymoreRadius()
        local px, py, pz = placementSquare()
        if px then
            drawGroundRing(px, py, pz, radius)
        end
        local now = nowMs()
        if now - lastScanMs >= SCAN_MS or now < lastScanMs then
            lastScanMs = now
            rescanHover()
        end
        if hover and not hoverStillValid() then
            hover = nil
        end
        if hover and not (px and px == hover.x and py == hover.y and pz == hover.z) then
            drawGroundRing(hover.x, hover.y, hover.z, radius)
        end
    end)
    if not ok then
        disabled = true
        hover = nil
        if not errorLogged then
            errorLogged = true
            print("[MilitaryTowerDefense] MTD_ClaymoreRange draw error, range display disabled: " .. tostring(err))
        end
    end
end

print("[MilitaryTowerDefense] MTD_ClaymoreRange loaded (0.1.17)")
