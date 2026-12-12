if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function broadcast(text)
    MTD.notifyAll(text)
end

-- Horde zombies are tagged in their own mod data (saved with the zombie),
-- and also kept in a runtime list, so the horde can end when they are cleared.
--
-- 0.1.19: the tag is "<base id>#<horde serial>". Each new horde gets a new
-- serial, so tagged leftovers of an earlier horde are not counted.
-- The runtime list keeps the zombie's persistent outfit id as well, because the
-- game reuses IsoZombie objects: resetForReuse() wipes the mod data, and the
-- same object can later come back as an unrelated zombie. Only an entry whose
-- mod-data tag still matches this horde counts.
MTD._hordeZombies = MTD._hordeZombies or {}

local function currentHordeTag(base)
    if base.hordeSerial then
        return tostring(base.id) .. "#" .. tostring(base.hordeSerial)
    end
    -- Horde started by an older version: it tagged with the plain base id.
    return base.id
end

local function outfitIdOf(zombie)
    if not zombie or not zombie.getPersistentOutfitID then return nil end
    local ok, id = pcall(function() return zombie:getPersistentOutfitID() end)
    if ok then return id end
    return nil
end

local function tagHordeZombie(zombie, base)
    if not zombie then return false end
    local md = zombie:getModData()
    if not md then return false end
    md.MTD_Horde = currentHordeTag(base)
    local list = MTD._hordeZombies[base.id]
    if not list then
        list = {}
        MTD._hordeZombies[base.id] = list
    end
    table.insert(list, { z = zombie, oid = outfitIdOf(zombie) })
    base.hordeTagged = (base.hordeTagged or 0) + 1
    return true
end

local function hordeTagOf(zombie)
    if not zombie or not zombie.hasModData or not zombie:hasModData() then return nil end
    local md = zombie:getModData()
    return md and md.MTD_Horde or nil
end

-- ---------------------------------------------------------------------------
-- 0.1.19: direction. Each horde comes from one side of the base.
-- PZ world axes: +x = east, +y = south.
-- ---------------------------------------------------------------------------
local DIR_KEYS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
-- Unit vectors for dir index 1..8 (N, NE, E, SE, S, SW, W, NW)
local DIR_VEC = {
    { 0, -1 }, { 0.7071, -0.7071 }, { 1, 0 }, { 0.7071, 0.7071 },
    { 0, 1 }, { -0.7071, 0.7071 }, { -1, 0 }, { -0.7071, -0.7071 },
}
local SECTOR_SPREAD = 0.30 -- radians each side of the sector centre (~17 degrees)

local function dirAngle(dir)
    -- angle of the sector centre, atan2(dy, dx)
    local v = DIR_VEC[dir] or DIR_VEC[1]
    return math.atan2(v[2], v[1])
end

function MTD.hordeDirName(dir)
    local k = DIR_KEYS[dir or 0]
    if not k then return "?" end
    return getText("IGUI_MTD_Dir_" .. k)
end

-- Choose the side for a new horde: not the same side as the previous horde.
local function chooseDirection(base)
    local d = ZombRand(8) + 1
    if base.hordeLastDir and d == base.hordeLastDir then
        d = ((d - 1 + 1 + ZombRand(7)) % 8) + 1
    end
    return d
end

local function squareSpawnable(sq)
    if not sq then return false end
    if sq.getFloor and not sq:getFloor() then return false end
    if sq.isSolid and sq:isSolid() then return false end
    if sq.isWaterSquare and sq:isWaterSquare() then return false end
    return true
end

-- Look for a spawnable, loaded square in one sector. Returns x, y or nil.
local function findSquareInSector(base, dir, radius)
    local cx, cy, cz = base.x, base.y, base.z or 0
    local centre = dirAngle(dir)
    for attempt = 1, 6 do
        local angle = centre + (ZombRand(2001) / 1000 - 1) * SECTOR_SPREAD
        local dist = math.max(12, radius - ZombRand(8))
        local x0 = math.floor(cx + math.cos(angle) * dist)
        local y0 = math.floor(cy + math.sin(angle) * dist)
        -- Try the point itself, then a few neighbours.
        for _, off in ipairs({ { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 2, 1 }, { -2, -1 } }) do
            local x, y = x0 + off[1], y0 + off[2]
            local sq = getCell():getGridSquare(x, y, cz)
            if squareSpawnable(sq) then
                return x, y
            end
        end
    end
    return nil
end

-- Preferred sector first, then the neighbouring sectors, and so on.
-- Returns x, y, dir actually used.
local function findSpawnSquare(base, radius)
    local pref = base.hordeDir or 1
    local order = { 0, 1, -1, 2, -2, 3, -3, 4 }
    for _, delta in ipairs(order) do
        local dir = ((pref - 1 + delta) % 8) + 1
        local x, y = findSquareInSector(base, dir, radius)
        if x then return x, y, dir end
    end
    return nil
end

-- Send a spawned horde zombie toward the base it was called to.
local function sendTowardBase(zombie, base)
    if not zombie or not zombie.pathToLocation then return end
    pcall(function()
        zombie:pathToLocation(math.floor(base.x), math.floor(base.y), math.floor(base.z or 0))
    end)
end

local SPAWN_FAIL_NOTICE_TICKS = 20 -- spawn ticks (~20 game minutes) with nothing spawned

local function announceDirection(base, dir, count, kind)
    local dirName = MTD.hordeDirName(dir)
    if kind == "reinforce" then
        broadcast(getText("IGUI_MTD_HordeReinforceDir", dirName, tostring(count),
            tostring(base.hordeTarget or 0)))
    else
        broadcast(getText("IGUI_MTD_HordeDir", tostring(base.hordeWave or 0), dirName, tostring(count)))
    end
end

-- Spawn up to `count` horde zombies from the horde's side.
-- Returns spawned count, and the direction actually used (nil if none spawned).
local function spawnBatch(base, count, radius)
    local spawned = 0
    local usedDir = nil
    local cz = base.z or 0
    for i = 1, count do
        local x, y, dir = findSpawnSquare(base, radius)
        if x then
            -- Signature from ISSpawnHordeUI (42.22.2):
            -- addZombiesInOutfit(x,y,z,count,outfit,femaleChance,crawler,isFallOnFront,isFakeDead,knockedDown,isInvulnerable,isSitting,health,...)
            -- Returns java.util.ArrayList<IsoZombie> (tutorial Lua reads it with :get(0)).
            -- 0.1.18: health (arg 13) is a primitive float; nil threw and no horde zombie spawned.
            -- 1.0 is the default of the vanilla ISSpawnHordeUI health slider.
            local ok, list = pcall(addZombiesInOutfit, x, y, cz, 1, nil, 50, false, false, false, false, false, false, 1.0, false, 0, false, false, false)
            if not ok then
                print("[MilitaryTowerDefense] horde spawn failed: " .. tostring(list))
                list = nil
            end
            if list and list.size then
                for k = 0, list:size() - 1 do
                    local z = list:get(k)
                    if z and tagHordeZombie(z, base) then
                        sendTowardBase(z, base)
                        spawned = spawned + 1
                        usedDir = usedDir or dir
                    end
                end
            end
        end
    end
    -- Pull attention toward the base (also draws in zombies that already existed).
    addSound(nil, math.floor(base.x), math.floor(base.y), math.floor(cz), radius + 10, 80)
    return spawned, usedDir
end

local function forEachPlayer(fn)
    local seen = {}
    if getOnlinePlayers then
        local players = getOnlinePlayers()
        if players then
            for i = 0, players:size() - 1 do
                local p = players:get(i)
                if p and not seen[p] then seen[p] = true; fn(p) end
            end
        end
    end
    if getNumActivePlayers and getSpecificPlayer then
        for i = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(i)
            if p and not seen[p] then seen[p] = true; fn(p) end
        end
    end
end

local function anyPlayerNear(base, radius)
    local r2 = radius * radius
    local found = false
    forEachPlayer(function(p)
        if not found and (p:getZ() or 0) == (base.z or 0) then
            if MTD.dist2(base.x, base.y, p:getX(), p:getY()) <= r2 then found = true end
        end
    end)
    return found
end

-- Living zombies of THIS horde that are currently loaded.
-- A zombie counts only while its mod-data tag equals this horde's tag.
-- Zombies that already existed and were only pulled in by sound are never
-- tagged, so they are not counted. Runtime-list entries whose tag is gone
-- (object reused by the game) are not counted either.
function MTD.countLivingHordeZombies(base)
    local want = currentHordeTag(base)
    local seen = {}
    local alive = 0
    local cellList = MTD.getZombieList()
    if cellList then
        for i = 0, cellList:size() - 1 do
            local z = cellList:get(i)
            if z and hordeTagOf(z) == want and MTD.isZombieAlive(z) then
                seen[z] = true
                alive = alive + 1
            end
        end
    end
    local runtime = MTD._hordeZombies[base.id]
    if runtime then
        for _, entry in ipairs(runtime) do
            local z = entry
            local oid = nil
            if type(entry) == "table" then
                z = entry.z
                oid = entry.oid
            end
            if z and not seen[z] and hordeTagOf(z) == want and MTD.isZombieAlive(z) then
                local same = true
                if oid ~= nil then
                    local now = outfitIdOf(z)
                    if now ~= nil and now ~= oid then same = false end
                end
                if same then
                    seen[z] = true
                    alive = alive + 1
                end
            end
        end
    end
    return alive
end

-- Keep spawned horde zombies heading for the base while they are still far
-- away and not busy with a player or a corpse.
local REDIRECT_MIN_DIST = 10
local function redirectHordeZombies(base)
    local want = currentHordeTag(base)
    local cellList = MTD.getZombieList()
    if not cellList then return end
    local minD2 = REDIRECT_MIN_DIST * REDIRECT_MIN_DIST
    for i = 0, cellList:size() - 1 do
        local z = cellList:get(i)
        if z and hordeTagOf(z) == want and MTD.isZombieAlive(z) then
            local d2 = MTD.dist2(base.x + 0.5, base.y + 0.5, z:getX(), z:getY())
            if d2 > minD2 then
                local busy = false
                if z.getTarget and z:getTarget() then busy = true end
                if not busy and z.getEatBodyTarget and z:getEatBodyTarget() then busy = true end
                if not busy then sendTowardBase(z, base) end
            end
        end
    end
end

-- Spawned-out horde is cleared when no living horde zombie remains and a player
-- is close enough that the area around the base is loaded.
local function hordeCleared(base)
    if (base.hordeTarget or 0) <= 0 then return false end
    if (base.hordeSpawned or 0) < (base.hordeTarget or 0) then return false end
    -- If none of the spawned zombies could be tagged, we cannot tell whether
    -- they are dead; do not hand out the reward on an empty count.
    if (base.hordeTagged or 0) <= 0 then return false end
    -- 0.1.19: nothing of this horde was actually spawned -> no "cleared" reward.
    if (base.hordeSpawned or 0) <= 0 then return false end
    local sb = MTD.getSandbox()
    local radius = (sb.HordeSpawnRadius or 35) + 25
    if not anyPlayerNear(base, radius) then return false end
    return MTD.countLivingHordeZombies(base) == 0
end

-- Periodic spawn. If no spawn square around the base is loaded, the batch is
-- retried on the next spawn tick (other directions are tried first).
function MTD.tickHordeSpawn(base)
    if not base or not base.hordeActive then return end
    local sb = MTD.getSandbox()
    -- 0.1.21: optional wave chase. Default on = same as 0.1.19 redirect behavior.
    if sb.HordeKeepChase ~= false then
        redirectHordeZombies(base)
    end
    local remain = (base.hordeTarget or 0) - (base.hordeSpawned or 0)
    if remain <= 0 then return end
    -- 0.1.21: batch size from sandbox (default 12).
    local batch = math.min(sb.HordeSpawnBatchSize or 12, remain)
    local pending = base.hordePendingReinforce or 0
    local got, dir = spawnBatch(base, batch, sb.HordeSpawnRadius or 35)
    base.hordeSpawned = (base.hordeSpawned or 0) + got
    if got > 0 then
        base.hordeSpawnFailTicks = 0
        if dir and dir ~= base.hordeDir then
            -- Preferred side was not loaded; the horde comes from this side instead.
            base.hordeDir = dir
        end
        if not base.hordeDirAnnounced then
            base.hordeDirAnnounced = true
            announceDirection(base, base.hordeDir, base.hordeTarget or 0, "start")
        elseif pending > 0 and not base.hordeReinforceAnnounced then
            base.hordeReinforceAnnounced = true
            announceDirection(base, base.hordeDir, pending, "reinforce")
        end
        if pending > 0 then
            base.hordePendingReinforce = 0
        end
    else
        base.hordeSpawnFailTicks = (base.hordeSpawnFailTicks or 0) + 1
        if base.hordeSpawnFailTicks == SPAWN_FAIL_NOTICE_TICKS then
            broadcast(getText("IGUI_MTD_HordeSpawnBlocked"))
        end
    end
end

function MTD.checkHordeEnd(base)
    if not base or not base.hordeActive then return end
    if hordeCleared(base) then
        MTD.endHorde(base)
    end
end

-- 0.1.19: wave 1 = HordeBaseCount, each later wave adds HordePerWaveBonus.
-- Defaults: 60, +22 per wave, cap 220.
function MTD.hordeTargetCount(base)
    local sb = MTD.getSandbox()
    local wave = math.max(1, base.hordeWave or 1)
    local n = (sb.HordeBaseCount or 60) + (wave - 1) * (sb.HordePerWaveBonus or 22)
    local cap = sb.HordeMaxCount or 220
    if n > cap then n = cap end
    if n < 1 then n = 1 end
    return math.floor(n)
end

local function nextSerial(base)
    base.hordeSerial = (base.hordeSerial or 0) + 1
    return base.hordeSerial
end

function MTD.startHorde(base, early, byName)
    if not base or base.hordeActive then return false end
    local sb = MTD.getSandbox()
    MTD._hordeZombies[base.id] = {}
    nextSerial(base)
    base.hordeTagged = 0
    base.hordeActive = true
    base.hordeWave = (base.hordeWave or 0) + 1
    base.hordeSpawned = 0
    base.hordeTarget = MTD.hordeTargetCount(base)
    base.warningSent = false
    base.earlyTriggered = early and true or false
    base.earlyBonus = early and (sb.EarlyRewardMult or 1.5) or 1.0
    base.hordeStartedAtHours = MTD.worldAgeHours()
    base.nextSpawnAtHours = base.hordeStartedAtHours
    base.hordeDir = chooseDirection(base)
    base.hordeLastDir = base.hordeDir
    base.hordeDirAnnounced = false
    base.hordePendingReinforce = 0
    base.hordeReinforceAnnounced = false
    base.hordeSpawnFailTicks = 0
    base.hordeEscalations = 0
    if early and byName then
        broadcast(getText("IGUI_MTD_HordeEarlyBy", byName))
    end
    broadcast(getText("IGUI_MTD_HordeStarted", tostring(base.hordeWave), tostring(base.hordeTarget)))
    print(string.format("[MilitaryTowerDefense] horde start wave=%s target=%s dir=%s early=%s",
        tostring(base.hordeWave), tostring(base.hordeTarget), tostring(DIR_KEYS[base.hordeDir]), tostring(early and true or false)))
    MTD.saveTransmit()
    return true
end

-- 0.1.19: the radio was switched on again while this horde is still going.
-- Raise this horde by one wave step and count it as a wave, so later hordes
-- keep growing too. Returns the number of zombies added (0 if already at cap).
function MTD.escalateHorde(base, byName)
    if not base or not base.hordeActive then return 0 end
    local sb = MTD.getSandbox()
    local cap = sb.HordeMaxCount or 220
    base.hordeWave = (base.hordeWave or 1) + 1
    base.hordeEscalations = (base.hordeEscalations or 0) + 1
    local before = base.hordeTarget or 0
    local step = sb.HordePerWaveBonus or 22
    local target = before + step
    local planned = MTD.hordeTargetCount(base)
    if planned > target then target = planned end
    if target > cap then target = cap end
    if target < before then target = before end
    local added = target - before
    base.hordeTarget = target
    if added > 0 then
        base.hordePendingReinforce = (base.hordePendingReinforce or 0) + added
        base.hordeReinforceAnnounced = false
        broadcast(getText("IGUI_MTD_HordeEscalated", tostring(byName or "?"), tostring(added), tostring(target)))
    else
        broadcast(getText("IGUI_MTD_HordeEscalatedCap", tostring(byName or "?"), tostring(target)))
    end
    print(string.format("[MilitaryTowerDefense] horde escalated by=%s added=%s target=%s wave=%s",
        tostring(byName), tostring(added), tostring(target), tostring(base.hordeWave)))
    MTD.saveTransmit()
    return added
end

function MTD.endHorde(base)
    if not base then return end
    base.hordeActive = false
    local sb = MTD.getSandbox()
    local intervalHours = (sb.HordeIntervalDays or 7) * 24
    -- Reset timer from end of this horde (agreed design)
    base.nextHordeAtHours = MTD.worldAgeHours() + intervalHours
    base.warningSent = false
    local reward = MTD.grantHordeRewards(base) or { size = 0, ammo = 0, mortar = 0 }
    broadcast(getText("IGUI_MTD_HordeEnded", tostring(base.hordeWave), tostring(reward.size), tostring(reward.ammo), tostring(reward.mortar)))
    base.earlyTriggered = false
    base.earlyBonus = 1.0
    base.hordePendingReinforce = 0
    MTD._hordeZombies[base.id] = nil
    MTD.saveTransmit()
end

-- 0.1.13: reward is proportional to this horde's size.
-- 0.1.19: size = zombies of this horde actually spawned (base.hordeSpawned).
-- If none were spawned, the size is 0 (no fallback to the planned target).
-- Ammo: 1 usable round per horde zombie, times the early-trigger multiplier,
-- split about 2:1 between 5.56 (MG nest) and 7.62 (sniper nest).
-- Every full 20 rounds of one caliber is dropped as one ammo box, the rest loose.
-- Mortar shells: 1 per 10 horde zombies, times the early-trigger multiplier.
-- Scrap metal / bandages: small amounts that grow slowly with size.
MTD.REWARD_ROUNDS_PER_ZOMBIE = 1
MTD.REWARD_BOX_SIZE = 20
MTD.REWARD_556_SHARE = 2 / 3

local function roundNearest(x)
    return math.floor(x + 0.5)
end

function MTD.hordeRewardSize(base)
    local size = base and base.hordeSpawned or 0
    if size < 0 then size = 0 end
    return size
end

-- Pure calculation (no game state written), returns a table of counts.
function MTD.calcHordeReward(size, mult)
    size = tonumber(size) or 0
    mult = tonumber(mult) or 1.0
    if size < 0 then size = 0 end
    if mult < 0 then mult = 0 end
    local scaled = size * mult
    local ammo = roundNearest(scaled * MTD.REWARD_ROUNDS_PER_ZOMBIE)
    local r556 = roundNearest(ammo * MTD.REWARD_556_SHARE)
    if r556 > ammo then r556 = ammo end
    local r308 = ammo - r556
    local box = MTD.REWARD_BOX_SIZE
    return {
        size = size,
        mult = mult,
        ammo = ammo,
        rounds556 = r556,
        rounds308 = r308,
        boxes556 = math.floor(r556 / box),
        loose556 = r556 % box,
        boxes308 = math.floor(r308 / box),
        loose308 = r308 % box,
        mortar = math.floor(scaled / 10),
        scrap = math.floor(scaled / 25),
        bandage = math.floor(scaled / 40),
        -- 0.1.25 logistics extras (kept modest).
        repairKits = math.floor(scaled / 50),
        supplyCrates = math.floor(scaled / 80),
        signalFlares = math.floor(scaled / 60),
        fieldMedkits = math.floor(scaled / 70),
        shells40 = math.floor(scaled / 55),
        shotgunBoxes = math.floor(scaled / 90),
    }
end

local function dropOne(sq, fullType)
    sq:AddWorldInventoryItem(fullType, ZombRand(100) / 100, ZombRand(100) / 100, 0)
end

local function dropPacked(sq, looseType, boxType, boxes, loose)
    for i = 1, boxes do dropOne(sq, boxType) end
    for i = 1, loose do dropOne(sq, looseType) end
end

function MTD.grantHordeRewards(base)
    local size = MTD.hordeRewardSize(base)
    local mult = base.earlyBonus or 1.0
    local r = MTD.calcHordeReward(size, mult)
    local sq = getCell():getGridSquare(base.x, base.y, base.z)
    if sq and size > 0 then
        dropPacked(sq, "Base.556Bullets", "Base.556Box", r.boxes556, r.loose556)
        dropPacked(sq, "Base.308Bullets", "Base.308Box", r.boxes308, r.loose308)
        for i = 1, r.mortar do dropOne(sq, "MilitaryTowerDefense.MortarShell") end
        for i = 1, r.scrap do dropOne(sq, "Base.ScrapMetal") end
        for i = 1, r.bandage do
            if i % 2 == 0 then
                dropOne(sq, "Base.AlcoholBandage")
            else
                dropOne(sq, "Base.Bandage")
            end
        end
        for i = 1, (r.repairKits or 0) do dropOne(sq, "MilitaryTowerDefense.FieldRepairKit") end
        for i = 1, (r.supplyCrates or 0) do dropOne(sq, "MilitaryTowerDefense.SupplyCrate") end
        for i = 1, (r.signalFlares or 0) do dropOne(sq, "MilitaryTowerDefense.SignalFlare") end
        for i = 1, (r.fieldMedkits or 0) do dropOne(sq, "MilitaryTowerDefense.FieldMedkit") end
        for i = 1, (r.shells40 or 0) do dropOne(sq, "MilitaryTowerDefense.Round40mm") end
        for i = 1, (r.shotgunBoxes or 0) do dropOne(sq, "Base.ShotgunShellsBox") end
    end
    r.dropped = (sq ~= nil) and size > 0
    print(string.format("[MilitaryTowerDefense] horde reward wave=%s size=%s mult=%s ammo=%s (556=%s: %s boxes + %s loose, 308=%s: %s boxes + %s loose) mortar=%s scrap=%s bandage=%s repair=%s supply=%s flare=%s dropped=%s",
        tostring(base.hordeWave), tostring(r.size), tostring(r.mult), tostring(r.ammo),
        tostring(r.rounds556), tostring(r.boxes556), tostring(r.loose556),
        tostring(r.rounds308), tostring(r.boxes308), tostring(r.loose308),
        tostring(r.mortar), tostring(r.scrap), tostring(r.bandage),
        tostring(r.repairKits or 0), tostring(r.supplyCrates or 0), tostring(r.signalFlares or 0), tostring(r.dropped)))
    return r
end

function MTD.tickHordeBase(base)
    local sb = MTD.getSandbox()
    local nowH = MTD.worldAgeHours()

    if base.hordeActive then
        -- Spawning and the "cleared" check run on faster ticks (see MTD_ServerMain).
        MTD.checkHordeEnd(base)
        return
    end

    if not sb.EnablePeriodicHorde then return end
    -- Abandoned bases keep their record but do not schedule the next periodic horde.
    if base.abandoned then return end
    -- Anchor lookup used to be emplacements[base.id] when the id was the square key.
    -- Stable ids live on the base; the anchor square is anchorKey.
    local emp = nil
    if MTD.anchorEmplacement then
        emp = MTD.anchorEmplacement(base)
    else
        emp = MTD.getData().emplacements[base.id]
    end
    if not emp then return end

    local nextAt = base.nextHordeAtHours or (nowH + 24)
    local warnH = sb.WarningHours or 12
    if (not base.warningSent) and nowH >= (nextAt - warnH) then
        base.warningSent = true
        local hoursLeft = math.max(0, math.floor(nextAt - nowH))
        broadcast(getText("IGUI_MTD_HordeWarning", tostring(hoursLeft)))
        -- Sense layer alarms
        for _, e in pairs(MTD.getData().emplacements) do
            local d = MTD.getDef(e.type)
            if d and d.layer == "sense" and e.enabled then
                -- 0.1.16: sense devices (alarms) no longer need generator power.
                addSound(nil, e.x, e.y, e.z, d.alarmSoundRadius or 30, d.alarmSoundVolume or 40)
            end
        end
        MTD.saveTransmit()
    end

    if nowH >= nextAt then
        MTD.startHorde(base, false, nil)
    end
end

function MTD.tickHordes()
    local data = MTD.getData()
    for _, base in pairs(data.bases) do
        MTD.tickHordeBase(base)
    end
end

print("[MilitaryTowerDefense] MTD_Horde loaded (0.1.26 firebase logistics)")
