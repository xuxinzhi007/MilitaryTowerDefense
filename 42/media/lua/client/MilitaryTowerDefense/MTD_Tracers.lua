if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "ISUI/ISUIElement"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- World-aligned muzzle flash / tracer / impact / health-bar FX.
MTD.Client = MTD.Client or {}
MTD.Client._tracers = MTD.Client._tracers or {}
MTD.Client._healthBars = MTD.Client._healthBars or {}

local MAX_TRACERS = 24
local MAX_HEALTH_BARS = 12
local DEFAULT_LIFE_MS = 160
local MORTAR_FLIGHT_MS = 700
local MORTAR_BLAST_MS = 2800
local CLAYMORE_BLAST_MS = 1800
local DESTROY_MS = 2200
local HEALTH_BAR_MS = 4500

local SOUND_BY_KIND = {
    mg = "M16Shoot",
    sniper = "M14Shoot",
    mortar_launch = "Explosion",
    mortar_impact = "PipeBombExplode",
    claymore = "PipeBombExplode",
    destroyed = "BreakObject",
}

local function nowMs()
    if MTD.nowMs then return MTD.nowMs() end
    return getTimestampMs and getTimestampMs() or (os.time() * 1000)
end

-- Match vanilla isoToScreenX/Y: camera fix + IsoUtils + off + /zoom + screen origin.
-- Drawing without /zoom makes tracers drift away from the world object when zoomed.
local function worldToScreen(x, y, z)
    local sx, sy
    if isoToScreenX and isoToScreenY then
        sx = isoToScreenX(0, x, y, z or 0)
        sy = isoToScreenY(0, x, y, z or 0)
        return sx, sy
    end
    sx = IsoUtils.XToScreen(x, y, z or 0, 0)
    sy = IsoUtils.YToScreen(x, y, z or 0, 0)
    local zoom = 1
    if getPlayerCamera then
        local cam = getPlayerCamera(0)
        if cam and cam.getZoom then
            zoom = cam:getZoom() or 1
        end
    elseif getCore and getCore().getZoom then
        zoom = getCore():getZoom(0) or 1
    end
    if zoom == 0 then zoom = 1 end
    sx = (sx - getCameraOffX()) / zoom
    sy = (sy - getCameraOffY()) / zoom
    if getPlayerScreenLeft and getPlayerScreenTop then
        sx = sx + getPlayerScreenLeft(0)
        sy = sy + getPlayerScreenTop(0)
    end
    return sx, sy
end

local function playNearSound(name, x, y, z)
    if not name then return end
    local player = getSpecificPlayer(0) or getPlayer()
    if not player or not player.playSound then return end
    local px, py = player:getX(), player:getY()
    local dx, dy = (x or 0) - px, (y or 0) - py
    if (dx * dx + dy * dy) > (70 * 70) then return end
    -- Engine plays on the player; world-positioned shot audio is limited.
    player:playSound(name)
end

function MTD.Client.addTracer(args)
    if not args then return end
    local list = MTD.Client._tracers
    local kind = args.kind or "mg"
    local life = tonumber(args.lifeMs)
    if not life then
        if kind == "mortar" then life = MORTAR_FLIGHT_MS
        elseif kind == "claymore" then life = 280
        elseif kind == "sniper" then life = 220
        else life = DEFAULT_LIFE_MS end
    end
    local x0 = tonumber(args.x0) or 0
    local y0 = tonumber(args.y0) or 0
    local z0 = tonumber(args.z0) or 0
    -- 0.1.9: one claymore detonation sends four direction lines; merge them into
    -- a single blast so the explosion is not drawn four times.
    if kind == "claymore" then
        for i = #list, 1, -1 do
            local o = list[i]
            if o.kind == "claymore" and nowMs() - (o.born or 0) < 120
                and math.abs(o.x0 - x0) < 0.1 and math.abs(o.y0 - y0) < 0.1 then
                return
            end
        end
    end
    local flight = life
    if kind == "mortar" then
        -- Server sends the flight time (700 ms); keep the tracer alive afterwards
        -- so the explosion, smoke and scorch can play out.
        flight = life
        life = flight + MORTAR_BLAST_MS
    elseif kind == "claymore" then
        life = math.max(life, CLAYMORE_BLAST_MS)
    elseif kind == "destroyed" then
        life = DESTROY_MS
    end
    list[#list + 1] = {
        x0 = x0, y0 = y0, z0 = z0,
        x1 = tonumber(args.x1) or 0,
        y1 = tonumber(args.y1) or 0,
        z1 = tonumber(args.z1) or 0,
        kind = kind,
        born = nowMs(),
        expires = nowMs() + life,
        life = life,
        impactSoundPlayed = false,
        flight = flight,
        radius = tonumber(args.radius),
    }
    while #list > MAX_TRACERS do
        table.remove(list, 1)
    end
    if args.playSound ~= false then
        if kind == "mortar" then
            playNearSound(SOUND_BY_KIND.mortar_launch, x0, y0, z0)
        elseif kind == "claymore" then
            playNearSound(SOUND_BY_KIND.claymore, x0, y0, z0)
        elseif kind == "destroyed" then
            playNearSound(SOUND_BY_KIND.destroyed, x0, y0, z0)
        else
            playNearSound(SOUND_BY_KIND[kind] or SOUND_BY_KIND.mg, x0, y0, z0)
        end
    end
end

function MTD.Client.addHealthBar(args)
    if not args then return end
    local list = MTD.Client._healthBars
    local key = tostring(args.key or ((args.x or 0) .. "," .. (args.y or 0) .. "," .. (args.z or 0)))
    local entry = {
        key = key,
        x = (tonumber(args.x) or 0),
        y = (tonumber(args.y) or 0),
        z = (tonumber(args.z) or 0),
        health = tonumber(args.health) or 0,
        maxHealth = math.max(1, tonumber(args.maxHealth) or 1),
        expires = nowMs() + HEALTH_BAR_MS,
    }
    for i = 1, #list do
        if list[i].key == key then
            list[i] = entry
            return
        end
    end
    list[#list + 1] = entry
    while #list > MAX_HEALTH_BARS do
        table.remove(list, 1)
    end
end

-- 0.1.9: small hit spark where a MG / sniper round hits a zombie.
-- Driven by the existing "ZombieHit" message (MTD_HitFeedback wraps addZombieHit).
MTD.Client._hitSparks = MTD.Client._hitSparks or {}
local MAX_SPARKS = 24
local SPARK_MS = 380

function MTD.Client.addHitSpark(args)
    if not args then return end
    local list = MTD.Client._hitSparks
    local now = nowMs()
    list[#list + 1] = {
        x = tonumber(args.x) or 0,
        y = tonumber(args.y) or 0,
        z = tonumber(args.z) or 0,
        start = now + (tonumber(args.delay) or 0),
        seed = (#list * 37 + math.floor((tonumber(args.x) or 0) * 13)) % 360,
    }
    while #list > MAX_SPARKS do
        table.remove(list, 1)
    end
end

local function drawTracerLine(x0, y0, x1, y1, r, g, b, a, thickness)
    local dx = x1 - x0
    local dy = y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return end
    local renderer = getRenderer()
    if not renderer then return end
    local hw = ((thickness or 2) * 0.5)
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

local function mortarPoint(sx0, sy0, sx1, sy1, t)
    t = math.min(1, math.max(0, t))
    local x = sx0 + (sx1 - sx0) * t
    local y = sy0 + (sy1 - sy0) * t - 90 * math.sin(t * math.pi)
    return x, y
end

local function drawFlash(sx, sy, scale, r, g, b, a)
    local s = scale or 6
    getRenderer():renderRect(sx - s, sy - s * 0.5, s * 2, s, r, g, b, a)
    getRenderer():renderRect(sx - s * 0.5, sy - s, s, s * 2, r, g, b, a * 0.85)
end

local function drawSmokePuff(sx, sy, scale, a)
    local s = scale or 10
    getRenderer():renderRect(sx - s, sy - s * 0.7, s * 2, s * 1.4, 0.55, 0.55, 0.5, a * 0.55)
    getRenderer():renderRect(sx - s * 0.6, sy - s * 1.1, s * 1.2, s * 0.9, 0.7, 0.7, 0.65, a * 0.35)
end

-- ---------------------------------------------------------------------------
-- 0.1.9 richer drawn effects. Build 42 exposes no Lua API for a visual-only
-- explosion or particles: IsoFireManager.explode / StartSmoke create real fire,
-- smoke and damage, so they are not used. Everything below is drawn with
-- renderRect / renderPoly in OnPreUIDraw, like the existing tracers.
-- ---------------------------------------------------------------------------

-- Screen pixels per world tile (isometric: one tile is 64 px wide at zoom 1).
local function pxPerTile(x, y, z)
    local ax, ay = worldToScreen(x, y, z)
    local bx, by = worldToScreen(x + 1, y, z)
    local d = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay))
    if d < 4 then d = 32 end
    return d
end

local function drawDiamond(cx, cy, hw, hh, r, g, b, a)
    if a <= 0.01 then return end
    getRenderer():renderPoly(cx, cy - hh, cx + hw, cy, cx, cy + hh, cx - hw, cy, r, g, b, a)
end

local RING_SEGMENTS = 20
local function drawRing(cx, cy, rx, ry, r, g, b, a, thick)
    if a <= 0.01 or rx <= 1 then return end
    local px, py
    for i = 0, RING_SEGMENTS do
        local ang = (i / RING_SEGMENTS) * math.pi * 2
        local x = cx + math.cos(ang) * rx
        local y = cy + math.sin(ang) * ry
        if px then
            drawTracerLine(px, py, x, y, r, g, b, a, thick or 2)
        end
        px, py = x, y
    end
end

-- 0.1.10 explosion drawing (kept as fallback in 0.1.11). Filled ellipses (triangle fan of diamonds is not
-- available, so use a polygon ring) give round fireballs instead of the old
-- diamond shapes; every blast starts with a short white flash at the impact
-- point, then fireball, shock ring, debris and smoke.
local ELLIPSE_SEGMENTS = 18
-- Build 42 renderPoly needs 4 vertices (12 args). Triangle fan: duplicate the
-- centre as the 4th vertex so each wedge is a degenerate quad.
local function drawEllipse(cx, cy, rx, ry, r, g, b, a)
    if a <= 0.01 or rx <= 0.5 or ry <= 0.5 then return end
    local renderer = getRenderer()
    if not renderer then return end
    local px, py
    for i = 0, ELLIPSE_SEGMENTS do
        local ang = (i / ELLIPSE_SEGMENTS) * math.pi * 2
        local x = cx + math.cos(ang) * rx
        local y = cy + math.sin(ang) * ry
        if px then
            renderer:renderPoly(cx, cy, px, py, x, y, cx, cy, r, g, b, a)
        end
        px, py = x, y
    end
end

-- Layered fireball: outer red-orange, middle orange, yellow, hot white core.
local function drawFireball(cx, cy, rad, k, alpha)
    if k <= 0 or alpha <= 0.01 then return end
    local r = rad * k
    drawEllipse(cx, cy, r * 1.25, r * 1.0, 0.85, 0.22, 0.03, 0.55 * alpha)
    drawEllipse(cx, cy - r * 0.05, r * 1.0, r * 0.85, 1.0, 0.42, 0.06, 0.80 * alpha)
    drawEllipse(cx, cy - r * 0.12, r * 0.72, r * 0.66, 1.0, 0.66, 0.14, 0.90 * alpha)
    drawEllipse(cx, cy - r * 0.18, r * 0.45, r * 0.42, 1.0, 0.88, 0.38, 0.95 * alpha)
    drawEllipse(cx, cy - r * 0.2, r * 0.22, r * 0.2, 1.0, 0.98, 0.85, 0.95 * alpha)
end

-- Short white-yellow flash at the impact point.
local function drawBlastFlash(cx, cy, rad, t)
    if t >= 1 then return end
    local a = 1 - t
    drawEllipse(cx, cy, rad * (0.6 + t * 0.9), rad * (0.45 + t * 0.7), 1.0, 0.95, 0.75, 0.9 * a)
    drawEllipse(cx, cy, rad * (0.3 + t * 0.4), rad * (0.25 + t * 0.3), 1.0, 1.0, 0.95, a)
end

-- Rising smoke column made of soft round puffs.
local function drawSmokeColumn(cx, cy, t, scale, alpha, tint)
    if alpha <= 0.01 then return end
    local g = tint or 0.42
    for i = 0, 5 do
        local ph = math.min(1, t * 1.2 + i * 0.08)
        local px = cx + math.sin(i * 2.1 + t * 3) * scale * 0.35
        local py = cy - scale * (0.3 + ph * (1.2 + i * 0.35))
        local s = scale * (0.35 + ph * 0.45 + i * 0.05)
        local a = alpha * (0.6 - i * 0.06)
        drawEllipse(px, py, s, s * 0.75, g, g, g * 0.95, a)
        drawEllipse(px - s * 0.3, py + s * 0.1, s * 0.6, s * 0.45, g + 0.12, g + 0.12, g + 0.1, a * 0.7)
    end
end

-- 0.1.23: debris chunks on a real screen-space parabola — rise, fall, then settle.
-- Deterministic per blast index so frames stay stable. Not geometric puzzle blocks.
local function drawDebris(cx, cy, ppt, t, count, maxTiles, alpha, dirs)
    if alpha <= 0.01 or t <= 0 then return end
    t = math.min(1, t)
    for i = 1, count do
        local ang
        if dirs then
            ang = dirs[((i - 1) % #dirs) + 1] + (((i * 7) % 5) - 2) * 0.12
        else
            ang = (i / count) * math.pi * 2 + (i % 3) * 0.37
        end
        local reach = maxTiles * (0.55 + ((i * 13) % 10) / 20)
        -- Ease-out horizontal travel; classic 4t(1-t) height that returns to ground.
        local ease = 1 - (1 - t) * (1 - t)
        local d = reach * ease
        local wx = math.cos(ang) * d
        local wy = math.sin(ang) * d
        local ox = (wx - wy) * ppt
        local oy = (wx + wy) * ppt * 0.5
        local peak = ppt * (0.85 + (i % 5) * 0.22)
        local lift = peak * 4 * t * (1 - t)
        local ex, ey = cx + ox, cy + oy - lift

        -- Short trail from a slightly earlier point on the same arc.
        local tPrev = math.max(0, t - 0.08)
        local easePrev = 1 - (1 - tPrev) * (1 - tPrev)
        local dPrev = reach * easePrev
        local wxP, wyP = math.cos(ang) * dPrev, math.sin(ang) * dPrev
        local oxP = (wxP - wyP) * ppt
        local oyP = (wxP + wyP) * ppt * 0.5
        local liftP = peak * 4 * tPrev * (1 - tPrev)
        local bx, by = cx + oxP, cy + oyP - liftP

        local glow = (t < 0.45) and (1 - t / 0.45) or 0
        drawTracerLine(bx, by, ex, ey, 0.35, 0.28, 0.2, 0.75 * alpha, 2.5)
        if glow > 0.05 then
            drawTracerLine(bx, by, ex, ey, 1.0, 0.75, 0.3, 0.65 * alpha * glow, 1.4)
        end
        -- Chunk: elongated while airborne, flatter when nearly landed.
        local air = math.min(1, lift / math.max(1, peak * 0.5))
        local cs = math.max(1.8, ppt * (0.07 + 0.04 * air))
        drawEllipse(ex, ey, cs, cs * (0.55 + 0.35 * (1 - air)), 0.32, 0.26, 0.2, 0.9 * alpha)
        if air > 0.2 then
            drawEllipse(ex, ey - cs * 0.15, cs * 0.55, cs * 0.4, 0.55, 0.4, 0.25, 0.45 * alpha * air)
        end
    end
end

-- Mortar impact. bt = ms since landing. Centred on the landing point.
local function drawMortarBlastDrawn(tr, sx, sy, bt)
    local ppt = pxPerTile(tr.x1, tr.y1, tr.z1)
    local t = math.min(1, bt / MORTAR_BLAST_MS)
    local fade = 1 - t
    local radiusTiles = tr.radius or 4.5

    -- Scorch on the ground: appears at once, lingers, fades late.
    local scorchA = 0.6 * math.min(1, bt / 80) * (t < 0.65 and 1 or (1 - (t - 0.65) / 0.35))
    drawEllipse(sx, sy, ppt * radiusTiles * 0.8, ppt * radiusTiles * 0.4, 0.05, 0.04, 0.03, scorchA)
    drawEllipse(sx, sy, ppt * radiusTiles * 0.45, ppt * radiusTiles * 0.22, 0.12, 0.08, 0.05, scorchA * 0.8)

    -- Shock rings expanding to the blast radius.
    if bt < 800 then
        local rt = bt / 800
        local rr = ppt * radiusTiles * (0.25 + 1.15 * rt)
        drawRing(sx, sy, rr, rr * 0.5, 1.0, 0.9, 0.65, 0.85 * (1 - rt), 4)
        drawRing(sx, sy, rr * 0.78, rr * 0.39, 1.0, 0.7, 0.35, 0.5 * (1 - rt), 2)
    end

    -- Fireball: grows fast, shrinks and fades over ~1.1 s.
    if bt < 1100 then
        local ft = bt / 1100
        local k = ft < 0.2 and (0.4 + ft / 0.2 * 0.6) or (1 - (ft - 0.2) / 0.8 * 0.65)
        drawFireball(sx, sy - ppt * 0.3, ppt * 1.5, k, 1 - ft * 0.55)
    end

    -- Initial flash.
    if bt < 160 then
        drawBlastFlash(sx, sy - ppt * 0.2, ppt * 1.3, bt / 160)
    end

    -- Debris
    if bt < 1100 then
        drawDebris(sx, sy, ppt, bt / 1100, 14, radiusTiles * 1.7, 1 - bt / 1100)
    end

    -- Smoke after the fireball
    if bt > 200 then
        drawSmokeColumn(sx, sy, (bt - 200) / (MORTAR_BLAST_MS - 200), ppt * 1.3, 0.9 * fade, 0.38)
    end
end

-- Claymore: fragmentation blast toward four sides, centred on the mine.
local function drawClaymoreBlastDrawn(tr, sx, sy, age)
    local ppt = pxPerTile(tr.x0, tr.y0, tr.z0)
    local t = math.min(1, age / CLAYMORE_BLAST_MS)
    local fade = 1 - t
    local range = tr.radius or 4
    local dirs = { 0, math.pi * 0.5, math.pi, math.pi * 1.5 }

    if age < 120 then
        drawBlastFlash(sx, sy - ppt * 0.15, ppt * 0.9, age / 120)
    end
    if age < 500 then
        local ft = age / 500
        drawFireball(sx, sy - ppt * 0.2, ppt * 0.9, 0.6 + ft * 0.5, 1 - ft * 0.7)
    end

    -- Fan of fragments in each of the four directions.
    if age < 900 then
        local fa = 1 - age / 900
        for d = 1, 4 do
            local base = dirs[d]
            for j = -2, 2 do
                local ang = base + j * 0.16
                local reach = range * (0.75 + ((d * 3 + j * 5) % 4) * 0.08)
                local dist = reach * math.sqrt(math.min(1, t * 1.8))
                local wx, wy = math.cos(ang) * dist, math.sin(ang) * dist
                local ox = (wx - wy) * ppt
                local oy = (wx + wy) * ppt * 0.5
                local hx, hy = sx + ox, sy + oy - ppt * 0.25
                local tx, ty = sx + ox * 0.7, sy + oy * 0.7 - ppt * 0.25
                drawTracerLine(tx, ty, hx, hy, 1.0, 0.88, 0.4, 0.9 * fa, 2)
            end
        end
    end
    -- Smoke puff drifting out along each direction.
    for d = 1, 4 do
        local base = dirs[d]
        local sd = range * 0.45 * math.min(1, t * 1.5)
        local wx, wy = math.cos(base) * sd, math.sin(base) * sd
        local ox = (wx - wy) * ppt
        local oy = (wx + wy) * ppt * 0.5
        local s = ppt * (0.35 + t * 0.55)
        drawEllipse(sx + ox, sy + oy - ppt * (0.3 + t * 0.6), s, s * 0.75, 0.5, 0.5, 0.47, 0.6 * fade)
    end

    if age < 650 then
        local rt = age / 650
        local rr = ppt * range * (0.2 + 0.9 * rt)
        drawRing(sx, sy, rr, rr * 0.5, 1.0, 0.82, 0.5, 0.65 * (1 - rt), 3)
    end
    if age > 150 then
        drawSmokeColumn(sx, sy, (age - 150) / (CLAYMORE_BLAST_MS - 150), ppt * 0.9, 0.75 * fade, 0.45)
    end
end

-- Destroyed emplacement: flash, short burst, debris, then collapse dust.
local function drawDestroyedDrawn(tr, sx, sy, age)
    local ppt = pxPerTile(tr.x0, tr.y0, tr.z0)
    local t = math.min(1, age / DESTROY_MS)
    local fade = 1 - t
    if age < 140 then
        drawBlastFlash(sx, sy - ppt * 0.25, ppt * 0.8, age / 140)
    end
    if age < 600 then
        local ft = age / 600
        drawFireball(sx, sy - ppt * 0.3, ppt * 0.85, 0.5 + ft * 0.5, 1 - ft * 0.8)
    end
    if age < 800 then
        drawDebris(sx, sy, ppt, age / 800, 9, 1.8, 1 - age / 800)
    end
    -- Dust cloud spreading outward at ground level.
    local spread = ppt * (0.5 + t * 1.4)
    for i = 0, 5 do
        local ang = i * math.pi / 3 + 0.4
        local dx = math.cos(ang) * spread
        local dy = math.sin(ang) * spread * 0.5
        local s = ppt * (0.35 + t * 0.5)
        drawEllipse(sx + dx, sy + dy - ppt * (0.15 + t * 0.7), s, s * 0.7, 0.55, 0.50, 0.42, 0.65 * fade)
    end
    drawSmokeColumn(sx, sy, t, ppt * 1.0, 0.85 * fade, 0.46)
end
-- ---------------------------------------------------------------------------
-- 0.1.11 explosion effects. The main fireball / smoke of each blast is a
-- frame-by-frame sprite animation built from CC0 explosion sheets
-- (dirkwybe "explosion spritesheet low res", OpenGameArt, rendered in Blender),
-- plus CC0 Kenney smoke-particle sprites for the flash, ground dust and soot.
-- Loose PNGs in 42/media/textures/mtd_fx are loaded with getTexture, the same
-- way vanilla loads media/textures icons, and drawn with
-- ISUIElement:drawTextureScaled -> DrawTextureScaledCol (Build 42 has no
-- SpriteRenderer.render(tex, x,y,w,h,r,g,b,a)).
-- If the textures cannot be loaded, the 0.1.10 drawn explosion is used instead.
-- Visual only: IsoFireManager.explode / StartSmoke are never used because they
-- start real fire and smoke.
-- ---------------------------------------------------------------------------

local FX_DIR = "media/textures/mtd_fx/"
local fxTexCache = {}
local fxLogged = false

local function fxTex(name)
    local cached = fxTexCache[name]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local tex = nil
    local path = FX_DIR .. name .. ".png"
    if tryGetTexture then
        tex = tryGetTexture(path)
    elseif getTexture then
        tex = getTexture(path)
    end
    if tex and tex.getWidth and (tex:getWidth() or 0) <= 1 then tex = nil end
    fxTexCache[name] = tex or false
    return tex
end

local function fxFrameName(prefix, idx)
    if idx < 10 then return prefix .. "_0" .. idx end
    return prefix .. "_" .. idx
end

-- Fullscreen overlay that draws textures with DrawTextureScaledCol.
-- SpriteRenderer has no render(tex, x, y, w, h, r, g, b, a) in Build 42.
-- setConsumeMouseEvents(false) so this layer never steals clicks.
local MTD_FxHud = ISUIElement:derive("MTD_FxHud")
function MTD_FxHud:new(x, y, width, height)
    local o = ISUIElement.new(self, x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.commands = {}
    return o
end
function MTD_FxHud:onMouseDown(x, y) return false end
function MTD_FxHud:onMouseUp(x, y) return false end
function MTD_FxHud:onRightMouseDown(x, y) return false end
function MTD_FxHud:onRightMouseUp(x, y) return false end
function MTD_FxHud:onMouseMove(dx, dy) return false end
function MTD_FxHud:onMouseWheel(del) return false end
function MTD_FxHud:prerender()
    local sw = getCore():getScreenWidth()
    local sh = getCore():getScreenHeight()
    if self:getWidth() ~= sw or self:getHeight() ~= sh then
        self:setWidth(sw)
        self:setHeight(sh)
    end
end
function MTD_FxHud:render()
    local cmds = self.commands
    if not cmds or #cmds == 0 then return end
    self.commands = {}
    for i = 1, #cmds do
        local c = cmds[i]
        -- ISUIElement:drawTextureScaled(tex, x, y, w, h, a, r, g, b)
        -- -> javaObject:DrawTextureScaledColor(tex, x, y, w, h, r, g, b, a)
        self:drawTextureScaled(c.tex, c.x, c.y, c.w, c.h, c.a, c.r, c.g, c.b)
    end
end

local fxHud = nil
local function ensureFxHud()
    if fxHud and fxHud.javaObject then return fxHud end
    if not ISUIElement then return nil end
    local sw = getCore():getScreenWidth()
    local sh = getCore():getScreenHeight()
    fxHud = MTD_FxHud:new(0, 0, sw, sh)
    fxHud:initialise()
    fxHud:instantiate()
    fxHud:setCapture(false)
    -- Do not steal mouse: false -> javaObject:setConsumeMouseEvents(false)
    if fxHud.setWantMouseEvents then
        fxHud:setWantMouseEvents(false)
    elseif fxHud.javaObject and fxHud.javaObject.setConsumeMouseEvents then
        fxHud.javaObject:setConsumeMouseEvents(false)
    end
    fxHud:addToUIManager()
    fxHud:setVisible(true)
    return fxHud
end

-- Draw a texture centred at (cx, cy) or standing on cy (anchorBottom).
-- Optional tint r,g,b (default white). Queued onto FxHud for DrawTextureScaledCol.
local function drawFxTex(tex, cx, cy, w, h, a, anchorBottom, lift, r, g, b)
    if not tex or a <= 0.01 or w <= 1 or h <= 1 then return end
    local hud = ensureFxHud()
    if not hud then return end
    local y = anchorBottom and (cy - h + (lift or 0)) or (cy - h * 0.5)
    hud.commands[#hud.commands + 1] = {
        tex = tex,
        x = cx - w * 0.5,
        y = y,
        w = w,
        h = h,
        a = math.min(1, a),
        r = r or 1,
        g = g or 1,
        b = b or 1,
    }
end

-- Play frames 0..count-1 of a sequence across t = 0..1, cross-fading between
-- neighbouring frames so the animation stays smooth at any frame rate.
local function drawFxSeq(prefix, count, t, cx, cy, w, h, a, anchorBottom, lift)
    if a <= 0.01 or t < 0 then return false end
    if t > 1 then t = 1 end
    local f = t * (count - 1)
    local i0 = math.floor(f)
    if i0 > count - 2 then i0 = count - 2 end
    if i0 < 0 then i0 = 0 end
    local frac = f - i0
    local t0 = fxTex(fxFrameName(prefix, i0))
    if not t0 then return false end
    local t1 = fxTex(fxFrameName(prefix, i0 + 1))
    if not t1 or frac < 0.02 then
        drawFxTex(t0, cx, cy, w, h, a, anchorBottom, lift)
    elseif frac > 0.98 then
        drawFxTex(t1, cx, cy, w, h, a, anchorBottom, lift)
    else
        drawFxTex(t0, cx, cy, w, h, a * (1 - frac), anchorBottom, lift)
        drawFxTex(t1, cx, cy, w, h, a * frac, anchorBottom, lift)
    end
    return true
end

local function fxAspect(tex, fallback)
    if tex and tex.getWidth and tex.getHeight then
        local w, h = tex:getWidth() or 0, tex:getHeight() or 0
        if h > 0 and w > 0 then return w / h end
    end
    return fallback or 1
end

local function fxVariant(tr, n)
    local v = math.floor(math.abs((tr.x0 or 0) * 7 + (tr.x1 or 0) * 13 + (tr.y1 or 0) * 3))
    return v % n
end

-- Short white-yellow Kenney flash at the blast point.
local function drawFxFlashSprite(tr, cx, cy, size, t)
    if t < 0 or t >= 1 then return end
    local tex = fxTex(fxFrameName("MTD_fx_flash", fxVariant(tr, 3)))
    if not tex then
        drawBlastFlash(cx, cy, size * 0.5, t)
        return
    end
    local a = (t < 0.25) and 1 or (1 - (t - 0.25) / 0.75)
    local s = size * (0.55 + 0.6 * t)
    drawFxTex(tex, cx, cy, s * fxAspect(tex, 1), s, a, false)
end

-- Dust / dirt kicked outward along the ground (flattened to the isometric ground).
local function drawFxGroundDust(cx, cy, ppt, t, count, reachTiles, alpha, dark)
    if alpha <= 0.01 or t <= 0 then return end
    local ease = 1 - (1 - math.min(1, t)) * (1 - math.min(1, t))
    for i = 0, count - 1 do
        local ang = (i / count) * math.pi * 2 + (i % 2) * 0.4
        local d = reachTiles * (0.7 + ((i * 7) % 5) / 10) * ease
        local wx, wy = math.cos(ang) * d, math.sin(ang) * d
        local ox = (wx - wy) * ppt
        local oy = (wx + wy) * ppt * 0.5
        local name = dark and fxFrameName("MTD_fx_smoke", i % 3) or fxFrameName("MTD_fx_dust", i % 3)
        local tex = fxTex(name)
        local s = ppt * (0.45 + 0.75 * ease) * (0.85 + (i % 3) * 0.1)
        if tex then
            local a = alpha * (dark and 0.55 or 0.7)
            drawFxTex(tex, cx + ox, cy + oy + s * 0.0, s, s * 0.55, math.min(1, a), false, 0, 1, 1, 1)
        else
            drawEllipse(cx + ox, cy + oy, s * 0.5, s * 0.25, 0.6, 0.56, 0.48, alpha * 0.5)
        end
    end
end

-- 0.1.23: glowing sparks on the same fly-out-then-land parabola as debris.
local function drawFxSparks(cx, cy, ppt, t, count, reachTiles, alpha, seedOff)
    if alpha <= 0.01 or t <= 0 or t >= 1 then return end
    seedOff = seedOff or 0
    for i = 1, count do
        local k = i + seedOff
        local ang = (i / count) * math.pi * 2 + (k % 3) * 0.41
        local reach = reachTiles * (0.5 + ((k * 11) % 10) / 18)
        local ease = 1 - (1 - t) * (1 - t)
        local d = reach * ease
        local wx, wy = math.cos(ang) * d, math.sin(ang) * d
        local ox = (wx - wy) * ppt
        local oy = (wx + wy) * ppt * 0.5
        local peak = ppt * (0.85 + (k % 4) * 0.28)
        local h = peak * 4 * t * (1 - t)
        local ex, ey = cx + ox, cy + oy - h
        local tPrev = math.max(0, t - 0.07)
        local easeP = 1 - (1 - tPrev) * (1 - tPrev)
        local dP = reach * easeP
        local wxP, wyP = math.cos(ang) * dP, math.sin(ang) * dP
        local oxP = (wxP - wyP) * ppt
        local oyP = (wxP + wyP) * ppt * 0.5
        local hP = peak * 4 * tPrev * (1 - tPrev)
        local bx, by = cx + oxP, cy + oyP - hP
        local flick = ((k + math.floor(t * 20)) % 3 == 0) and 0.7 or 1
        drawTracerLine(bx, by, ex, ey, 1.0, 0.55, 0.12, 0.5 * alpha * flick, 2.8)
        drawTracerLine(bx, by, ex, ey, 1.0, 0.92, 0.48, 0.95 * alpha * flick, 1.4)
        -- Ember tip fades as it lands.
        if h > ppt * 0.05 then
            local cs = math.max(1.2, ppt * 0.045)
            drawEllipse(ex, ey, cs, cs, 1.0, 0.85, 0.35, 0.85 * alpha * flick)
        end
    end
end

-- Scorch mark: flattened dark ellipse with a soft soot sprite on top.
local function drawFxScorch(cx, cy, ppt, radiusTiles, a)
    if a <= 0.01 then return end
    drawEllipse(cx, cy, ppt * radiusTiles * 0.7, ppt * radiusTiles * 0.34, 0.07, 0.05, 0.04, a * 0.8)
    local tex = fxTex("MTD_fx_smoke_01")
    if tex then
        local w = ppt * radiusTiles * 1.5
        drawFxTex(tex, cx, cy, w, w * 0.48, math.min(1, a * 1.2), false, 0, 0.25, 0.22, 0.2)
    else
        drawEllipse(cx, cy, ppt * radiusTiles * 0.42, ppt * radiusTiles * 0.2, 0.1, 0.07, 0.04, a * 0.8)
    end
end

-- Ground shock ring: thin bright ring plus a wider dust-coloured ring.
local function drawFxShockRing(cx, cy, ppt, radiusTiles, rt, alpha)
    if rt < 0 or rt >= 1 then return end
    local ease = 1 - (1 - rt) * (1 - rt)
    local rr = ppt * radiusTiles * (0.2 + 1.1 * ease)
    drawRing(cx, cy, rr, rr * 0.5, 1.0, 0.95, 0.8, alpha * (1 - rt), 3)
    drawRing(cx, cy, rr * 1.12, rr * 0.56, 0.75, 0.7, 0.6, alpha * 0.45 * (1 - rt), 5)
end

local MORTAR_FRAMES = 39
local CLAYMORE_FRAMES = 48

local function spritesReady(prefix)
    return fxTex(prefix .. "_00") ~= nil
end

-- Mortar impact. bt = ms since landing. Centred on the landing point.
-- Side-view mushroom-cloud sequence: flash, rising fireball, dark smoke, fade.
local function drawMortarBlastSprites(tr, sx, sy, bt)
    local ppt = pxPerTile(tr.x1, tr.y1, tr.z1)
    local t = math.min(1, bt / MORTAR_BLAST_MS)
    local radiusTiles = tr.radius or 4.5

    local scorchA = 0.5 * math.min(1, bt / 80) * (t < 0.6 and 1 or (1 - (t - 0.6) / 0.4))
    drawFxScorch(sx, sy, ppt, radiusTiles, scorchA)

    if bt < 750 then
        drawFxShockRing(sx, sy, ppt, radiusTiles, bt / 750, 0.9)
    end
    if bt > 40 and bt < 1500 then
        local dt = (bt - 40) / 1460
        drawFxGroundDust(sx, sy, ppt, dt, 8, radiusTiles * 1.35, (1 - dt) * 0.9, false)
    end

    -- Sprite: plays through the fire and smoke; fades over the last 15%.
    local seqA = (t < 0.85) and 1 or (1 - (t - 0.85) / 0.15)
    local h = ppt * 4.6
    local tex0 = fxTex("MTD_fx_mortar_00")
    local w = h * fxAspect(tex0, 211 / 219)
    -- The mushroom's stem meets the ground near the bottom edge of the frame.
    drawFxSeq("MTD_fx_mortar", MORTAR_FRAMES, t, sx, sy, w, h, seqA, true, h * 0.02)

    if bt > 60 and bt < 1300 then
        drawFxSparks(sx, sy, ppt, (bt - 60) / 1240, 16, radiusTiles * 1.6, 1 - (bt - 60) / 1240)
    end
    if bt > 900 then
        -- dark soot drifting up after the fire dies
        local st = (bt - 900) / (MORTAR_BLAST_MS - 900)
        local tex = fxTex("MTD_fx_smoke_00")
        if tex then
            local s = ppt * (1.2 + st * 1.2)
            drawFxTex(tex, sx + ppt * 0.2 * st, sy - ppt * (0.6 + st * 1.6), s, s * 0.85, 0.45 * (1 - st), false)
        end
    end

    if bt < 150 then
        drawFxFlashSprite(tr, sx, sy - ppt * 0.25, ppt * 3.2, bt / 150)
    end
end

-- Claymore: radial spark burst seen from above, centred on the mine.
local function drawClaymoreBlastSprites(tr, sx, sy, age)
    local ppt = pxPerTile(tr.x0, tr.y0, tr.z0)
    local t = math.min(1, age / CLAYMORE_BLAST_MS)
    local range = tr.radius or 4

    local scorchA = 0.5 * math.min(1, age / 60) * (1 - t)
    drawFxScorch(sx, sy, ppt, 1.2, scorchA)

    if age < 600 then
        drawFxShockRing(sx, sy, ppt, range * 0.8, age / 600, 0.75)
    end

    local seqA = (t < 0.85) and 1 or (1 - (t - 0.85) / 0.15)
    -- Sparks in the sheet reach the cell edge: size it to the mine's range.
    local w = ppt * range * 2.1
    drawFxSeq("MTD_fx_claymore", CLAYMORE_FRAMES, t, sx, sy, w, w * 0.78, seqA, false)

    if age > 80 and age < 1100 then
        local dt = (age - 80) / 1020
        drawFxGroundDust(sx, sy, ppt, dt, 6, range * 0.55, (1 - dt) * 0.8, true)
    end
    if age < 110 then
        drawFxFlashSprite(tr, sx, sy - ppt * 0.1, ppt * 2.4, age / 110)
    end
end

-- Destroyed emplacement: smaller side-view fireball/smoke burst (same CC0
-- mushroom sequence as the mortar, played a bit faster), debris, sparks and
-- dust spreading at ground level.
local function drawDestroyedSprites(tr, sx, sy, age)
    local ppt = pxPerTile(tr.x0, tr.y0, tr.z0)
    local t = math.min(1, age / DESTROY_MS)
    local fade = 1 - t

    local scorchA = 0.45 * math.min(1, age / 80) * (t < 0.6 and 1 or (1 - (t - 0.6) / 0.4))
    drawFxScorch(sx, sy, ppt, 1.3, scorchA)

    if age > 60 then
        local dt = math.min(1, (age - 60) / 1400)
        drawFxGroundDust(sx, sy, ppt, dt, 7, 1.9, fade * 0.9, false)
    end
    if age < 550 then
        drawFxShockRing(sx, sy, ppt, 1.6, age / 550, 0.6)
    end

    -- Fire/smoke part finishes around 80% of the life, then the smoke fades.
    local st = math.min(1, t / 0.92)
    local seqA = (t < 0.8) and 1 or math.max(0, 1 - (t - 0.8) / 0.2)
    local h = ppt * 3.4
    local w = h * fxAspect(fxTex("MTD_fx_mortar_00"), 211 / 219)
    drawFxSeq("MTD_fx_mortar", MORTAR_FRAMES, st, sx, sy, w, h, seqA, true, h * 0.02)

    if age > 40 and age < 1000 then
        drawFxSparks(sx, sy, ppt, (age - 40) / 960, 10, 2.0, 1 - (age - 40) / 960, 5)
        drawDebris(sx, sy, ppt, (age - 40) / 960, 6, 1.8, 1 - (age - 40) / 960)
    end
    if age < 130 then
        drawFxFlashSprite(tr, sx, sy - ppt * 0.3, ppt * 2.6, age / 130)
    end
end

local fxErrorLogged = false
local function safeFx(fn, fallback, tr, sx, sy, t)
    local ok, err = pcall(fn, tr, sx, sy, t)
    if not ok then
        if not fxErrorLogged then
            fxErrorLogged = true
            print("[MilitaryTowerDefense] explosion sprite draw failed, using drawn fallback: " .. tostring(err))
        end
        pcall(fallback, tr, sx, sy, t)
    end
end


-- 0.1.11 dispatch: sprite animation when the CC0 textures are available,
-- otherwise the 0.1.10 drawn explosion.
local function drawMortarBlast(tr, sx, sy, bt)
    if spritesReady("MTD_fx_mortar") then
        safeFx(drawMortarBlastSprites, drawMortarBlastDrawn, tr, sx, sy, bt)
    else
        if not fxLogged then
            fxLogged = true
            print("[MilitaryTowerDefense] explosion sprites not found in " .. FX_DIR .. ", using drawn explosion")
        end
        drawMortarBlastDrawn(tr, sx, sy, bt)
    end
end

local function drawClaymoreBlast(tr, sx, sy, age)
    if spritesReady("MTD_fx_claymore") then
        safeFx(drawClaymoreBlastSprites, drawClaymoreBlastDrawn, tr, sx, sy, age)
    else
        drawClaymoreBlastDrawn(tr, sx, sy, age)
    end
end

local function drawDestroyed(tr, sx, sy, age)
    if spritesReady("MTD_fx_mortar") then
        safeFx(drawDestroyedSprites, drawDestroyedDrawn, tr, sx, sy, age)
    else
        drawDestroyedDrawn(tr, sx, sy, age)
    end
end


local function drawHitSparks(now)
    local list = MTD.Client._hitSparks
    if not list or #list == 0 then return end
    local kept = {}
    for i = 1, #list do
        local sp = list[i]
        local age = now - sp.start
        if age < SPARK_MS then
            kept[#kept + 1] = sp
            if age >= 0 then
                local sx, sy = worldToScreen(sp.x, sp.y, (sp.z or 0) + 0.45)
                local t = age / SPARK_MS
                local a = 1 - t
                local len = 5 + t * 12
                local base = (sp.seed or 0) * math.pi / 180
                for k = 0, 7 do
                    local ang = base + k * math.pi / 4
                    local x1 = sx + math.cos(ang) * len
                    local y1 = sy + math.sin(ang) * len * 0.8
                    drawTracerLine(sx, sy, x1, y1, 1.0, 0.85, 0.35, 0.95 * a, 2)
                end
                if t < 0.6 then
                    drawEllipse(sx, sy, 6, 5, 1.0, 0.97, 0.8, 0.95 * (1 - t / 0.6))
                end
            end
        end
    end
    MTD.Client._hitSparks = kept
end

local function drawImpact(sx, sy, kind, lifeFrac)
    local a = 0.9 * lifeFrac
    if kind == "mortar" or kind == "claymore" then
        local rad = 14 + (1 - lifeFrac) * 28
        getRenderer():renderRect(sx - rad, sy - rad * 0.55, rad * 2, rad * 1.1, 1.0, 0.4, 0.08, a)
        getRenderer():renderRect(sx - rad * 0.55, sy - rad, rad * 1.1, rad * 2, 1.0, 0.75, 0.2, a * 0.75)
        getRenderer():renderRect(sx - rad * 0.35, sy - rad * 0.35, rad * 0.7, rad * 0.7, 1.0, 0.95, 0.55, a)
        drawSmokePuff(sx, sy - rad * 0.2, rad * 0.8, a)
    else
        local s = 3 + (1 - lifeFrac) * 4
        getRenderer():renderRect(sx - s, sy - s, s * 2, s * 2, 1.0, 0.85, 0.3, a)
    end
end

local function drawShell(sx, sy, a)
    getRenderer():renderRect(sx - 4, sy - 4, 8, 8, 1.0, 0.85, 0.25, a)
    getRenderer():renderRect(sx - 2, sy - 2, 4, 4, 1.0, 1.0, 0.7, a)
end

local function hpColor(frac)
    if frac > 0.55 then
        return 0.25, 0.85, 0.25
    elseif frac > 0.28 then
        return 0.95, 0.8, 0.15
    end
    return 0.95, 0.2, 0.15
end

local function drawHealthBar(sx, sy, health, maxHealth, lifeFrac)
    local w = 42
    local h = 5
    local frac = math.max(0, math.min(1, health / math.max(1, maxHealth)))
    local r, g, b = hpColor(frac)
    local a = 0.35 + 0.65 * lifeFrac
    local x = sx - w * 0.5
    local y = sy - 28
    getRenderer():renderRect(x - 1, y - 1, w + 2, h + 2, 0, 0, 0, a)
    getRenderer():renderRect(x, y, w, h, 0.15, 0.15, 0.15, a)
    getRenderer():renderRect(x, y, w * frac, h, r, g, b, a)
end

local function onPreUIDraw()
    local now = nowMs()
    local list = MTD.Client._tracers
    if list and #list > 0 then
        local kept = {}
        for i = 1, #list do
            local tr = list[i]
            if tr.expires > now then
                kept[#kept + 1] = tr
                local sx0, sy0 = worldToScreen(tr.x0, tr.y0, tr.z0)
                local sx1, sy1 = worldToScreen(tr.x1, tr.y1, tr.z1)
                local lifeFrac = math.max(0.05, (tr.expires - now) / (tr.life or DEFAULT_LIFE_MS))
                local age = now - (tr.born or now)
                if tr.kind == "mortar" then
                    local flight = tr.flight or MORTAR_FLIGHT_MS
                    if age < flight then
                        local t = math.min(1, age / flight)
                        -- Short trail behind the shell (not a full line from muzzle).
                        local trailT0 = math.max(0, t - 0.18)
                        local px, py = mortarPoint(sx0, sy0, sx1, sy1, trailT0)
                        local samples = 5
                        for smp = 1, samples do
                            local tt = trailT0 + (t - trailT0) * (smp / samples)
                            local x, y = mortarPoint(sx0, sy0, sx1, sy1, tt)
                            local fa = 0.35 * (smp / samples)
                            drawTracerLine(px, py, x, y, 1.0, 0.55, 0.15, fa, 2)
                            px, py = x, y
                        end
                        local hx, hy = mortarPoint(sx0, sy0, sx1, sy1, t)
                        drawShell(hx, hy, 0.95)
                    end
                    if age < 120 then
                        drawFlash(sx0, sy0, 11, 1.0, 0.7, 0.2, 0.95)
                        drawSmokePuff(sx0, sy0 - 6, 12, 0.8)
                    end
                    if age >= flight then
                        if not tr.impactSoundPlayed then
                            tr.impactSoundPlayed = true
                            playNearSound(SOUND_BY_KIND.mortar_impact, tr.x1, tr.y1, tr.z1)
                        end
                        -- Impact point on the ground.
                        local gx, gy = worldToScreen(tr.x1, tr.y1, tr.z1 - 0.35)
                        drawMortarBlast(tr, gx, gy, age - flight)
                    end
                elseif tr.kind == "claymore" then
                    drawClaymoreBlast(tr, sx0, sy0, age)
                elseif tr.kind == "destroyed" then
                    local gx, gy = worldToScreen(tr.x0, tr.y0, tr.z0)
                    drawDestroyed(tr, gx, gy, age)
                else
                    local thick = (tr.kind == "sniper") and 3 or 2
                    drawTracerLine(sx0, sy0, sx1, sy1, 1.0, 0.88, 0.25, 0.9 * lifeFrac, thick)
                    if age < 70 then
                        drawFlash(sx0, sy0, (tr.kind == "sniper") and 8 or 5, 1.0, 0.95, 0.55, 0.95)
                    end
                    drawImpact(sx1, sy1, tr.kind, lifeFrac)
                end
            end
        end
        MTD.Client._tracers = kept
    end

    local bars = MTD.Client._healthBars
    if bars and #bars > 0 then
        local keptBars = {}
        for i = 1, #bars do
            local bar = bars[i]
            if bar.expires > now then
                keptBars[#keptBars + 1] = bar
                local sx, sy = worldToScreen(bar.x, bar.y, bar.z)
                local lifeFrac = math.max(0.05, (bar.expires - now) / HEALTH_BAR_MS)
                drawHealthBar(sx, sy, bar.health, bar.maxHealth, lifeFrac)
            end
        end
        MTD.Client._healthBars = keptBars
    end

    drawHitSparks(now)
end

Events.OnPreUIDraw.Add(onPreUIDraw)

print("[MilitaryTowerDefense] MTD_Tracers loaded (0.1.12 sprite explosions)")
