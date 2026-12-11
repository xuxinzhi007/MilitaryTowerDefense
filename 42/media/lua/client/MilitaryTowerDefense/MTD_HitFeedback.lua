if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- 0.1.7: damage number + remaining-health bar above zombies hit by emplacements.
-- The server sends one "ZombieHit" per hit (position, damage dealt, HP after,
-- max HP, killed). Nothing here scans zombies or asks the server.

MTD.Client = MTD.Client or {}

local LIFE_MS = 1600
local FADE_MS = 500
local MAX_HITS = 40
local RISE_PX = 14

local hits = {}

function MTD.Client.addZombieHit(args)
    if not args then return end
    -- 0.1.9: small hit spark at the impact point (drawn by MTD_Tracers).
    if MTD.Client.addHitSpark then
        MTD.Client.addHitSpark(args)
    end
    local now = MTD.nowMs()
    hits[#hits + 1] = {
        x = tonumber(args.x) or 0,
        y = tonumber(args.y) or 0,
        z = tonumber(args.z) or 0,
        dmg = tonumber(args.dmg) or 0,
        hp = math.max(0, tonumber(args.hp) or 0),
        mhp = math.max(0.01, tonumber(args.mhp) or 1),
        killed = args.killed and true or false,
        start = now + (tonumber(args.delay) or 0),
    }
    while #hits > MAX_HITS do
        table.remove(hits, 1)
    end
end

local function fmtDamage(d)
    if d >= 10 then return tostring(math.floor(d + 0.5)) end
    local s = string.format("%.2f", d)
    s = s:gsub("0+$", ""):gsub("%.$", "")
    return s
end

local function drawHit(h, age)
    if not isoToScreenX or not isoToScreenY then return end
    -- 0.1.10: isoToScreenX returns only X; Y comes from isoToScreenY.
    -- The old call left sy = nil, so sy - 118 threw and no damage number was drawn.
    local sx = isoToScreenX(0, h.x, h.y, h.z)
    local sy = isoToScreenY(0, h.x, h.y, h.z)
    if type(sx) ~= "number" or type(sy) ~= "number" then return end
    local alpha = 1
    if age > LIFE_MS - FADE_MS then
        alpha = math.max(0, (LIFE_MS - age) / FADE_MS)
    end
    local rise = RISE_PX * math.min(1, age / LIFE_MS)
    -- Above the zombie's head.
    local top = sy - 118 - rise
    local tm = getTextManager()
    local font = UIFont.Small
    local lh = tm:getFontHeight(font)

    local text, cr, cg, cb
    if h.killed then
        text = getText("IGUI_MTD_Hit_Killed", fmtDamage(h.dmg))
        cr, cg, cb = 1.0, 0.85, 0.25
    else
        text = "-" .. fmtDamage(h.dmg)
        cr, cg, cb = 1.0, 0.35, 0.25
    end
    local tw = tm:MeasureStringX(font, text)
    -- shadow for readability
    tm:DrawString(font, sx - tw * 0.5 + 1, top + 1, text, 0, 0, 0, alpha * 0.8)
    tm:DrawString(font, sx - tw * 0.5, top, text, cr, cg, cb, alpha)

    local r = getRenderer()
    if not r then return end
    local bw, bh = 36, 4
    local bx = sx - bw * 0.5
    local by = top + lh + 1
    local frac = h.killed and 0 or math.max(0, math.min(1, h.hp / h.mhp))
    r:renderRect(bx - 1, by - 1, bw + 2, bh + 2, 0, 0, 0, 0.7 * alpha)
    r:renderRect(bx, by, bw, bh, 0.2, 0.2, 0.2, 0.8 * alpha)
    if frac > 0 then
        local br, bg, bb = 0.3, 0.85, 0.3
        if frac <= 0.3 then br, bg, bb = 0.9, 0.25, 0.2
        elseif frac <= 0.6 then br, bg, bb = 0.95, 0.75, 0.2 end
        r:renderRect(bx, by, bw * frac, bh, br, bg, bb, 0.95 * alpha)
    end
end

local function onPreUIDraw()
    if #hits == 0 then return end
    local now = MTD.nowMs()
    for i = #hits, 1, -1 do
        local h = hits[i]
        local age = now - h.start
        if age >= LIFE_MS then
            table.remove(hits, i)
        elseif age >= 0 then
            drawHit(h, age)
        end
    end
end

Events.OnPreUIDraw.Add(onPreUIDraw)

print("[MilitaryTowerDefense] MTD_HitFeedback loaded")
