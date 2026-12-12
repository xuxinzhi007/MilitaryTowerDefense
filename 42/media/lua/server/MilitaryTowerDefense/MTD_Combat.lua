if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"
require "MilitaryTowerDefense/MTD_Physics"
require "MilitaryTowerDefense/MTD_Persistence"
require "MilitaryTowerDefense/MTD_Emplacement"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Slightly raise muzzle so the line leaves the upper half of the sprite.
local MUZZLE_Z = 0.45

local function emitTracer(x0, y0, z0, x1, y1, z1, kind, playSound, radius, lifeOverride)
    local life = 160
    if kind == "mortar" then
        life = 700
    elseif kind == "claymore" then
        life = 280
    elseif kind == "sniper" then
        life = 220
    end
    if lifeOverride then
        life = lifeOverride
    end
    local args = {
        x0 = x0, y0 = y0, z0 = z0 or 0,
        x1 = x1, y1 = y1, z1 = z1 or 0,
        kind = kind or "mg",
        lifeMs = life,
        playSound = playSound ~= false,
        radius = radius,
    }
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "Tracer", args)
            end
        end
    else
        if MTD.Client and MTD.Client.addTracer then
            MTD.Client.addTracer(args)
        end
    end
end

-- 0.1.9: visual effect event (e.g. destroyed emplacement) sent like a tracer.
function MTD.emitEffect(kind, x, y, z, radius)
    emitTracer(x, y, z, x, y, z, kind, true, radius)
end

local function broadcastTempLight(x, y, z, radius, durationMs, r, g, b)
    local args = {
        x = x, y = y, z = z or 0,
        radius = radius or 16,
        durationMs = durationMs or 15000,
        r = r or 1.0, g = g or 0.75, b = b or 0.35,
    }
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "TempLight", args)
            end
        end
    else
        if MTD.Client and MTD.Client.addTempLight then
            MTD.Client.addTempLight(args)
        end
    end
end
MTD.broadcastTempLight = broadcastTempLight



local STOP_NOTIFY_RANGE = 35

local function empDisplayName(emp)
    local def = MTD.getDef(emp and emp.type)
    if def and def.displayKey then
        return getText(def.displayKey)
    end
    return tostring(emp and emp.type or "?")
end

local function notifyStopOnce(emp, reason, textKey)
    if not emp then return end
    if emp._stopReason == reason then return end
    emp._stopReason = reason
    local text = getText(textKey, empDisplayName(emp))
    if MTD.notifyNear then
        MTD.notifyNear(emp.x, emp.y, emp.z, STOP_NOTIFY_RANGE, text)
    else
        MTD.notifyAll(text)
    end
end

local function clearStopReason(emp)
    if emp then emp._stopReason = nil end
end

-- 0.1.7 hit feedback. Remember the highest health seen for each zombie so the
-- client can draw a remaining-health bar. Keyed by zombie id; pruned after 2 minutes without hits.
local zombieMaxHealth = {}
local zombieMaxHealthSeen = {}
local zombieMaxHealthPruneMs = 0
local ZOMBIE_MAX_TTL_MS = 120000

local function zombieTrackKey(zombie)
    if zombie.getOnlineID then
        local id = zombie:getOnlineID()
        if id and id >= 0 then return "o" .. tostring(id) end
    end
    if zombie.getID then return "i" .. tostring(zombie:getID()) end
    return tostring(zombie)
end

-- Drop entries not hit recently so the table cannot grow without bound.
local function pruneZombieMaxHealth(now)
    if now - zombieMaxHealthPruneMs < 30000 then return end
    zombieMaxHealthPruneMs = now
    for k, t in pairs(zombieMaxHealthSeen) do
        if now - t > ZOMBIE_MAX_TTL_MS then
            zombieMaxHealthSeen[k] = nil
            zombieMaxHealth[k] = nil
        end
    end
end

local function sendZombieHit(zombie, dmg, hpAfter, maxHp, killed, delayMs)
    local args = {
        x = zombie:getX(), y = zombie:getY(), z = zombie:getZ() or 0,
        dmg = dmg, hp = hpAfter, mhp = maxHp, killed = killed and true or false,
        delay = delayMs or 0,
    }
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "ZombieHit", args)
            end
        end
    elseif MTD.Client and MTD.Client.addZombieHit then
        MTD.Client.addZombieHit(args)
    end
end

-- Lethal hits go through Kill() so the zombie runs its normal death path
-- (onKilled -> DoDeath) instead of only having its health field zeroed.
-- 0.1.10: fall back to Kill(nil) and die() if the zombie is still not dead.
local function killZombie(zombie)
    -- Do not wrap Kill/die in pcall. Build 42 void Java methods + pcall can throw
    -- "Cannot assign field callFrame because a is null" even after Kill succeeded,
    -- which spams the log and can look like the kill path failed.
    local attacker = getFakeAttacker and getFakeAttacker() or nil
    if zombie.Kill then
        zombie:Kill(attacker)
        if zombie.isDead and zombie:isDead() then return end
        if attacker ~= nil then
            zombie:Kill(nil)
            if zombie.isDead and zombie:isDead() then return end
        end
    end
    zombie:setHealth(0)
    if zombie.die and not (zombie.isDead and zombie:isDead()) then
        zombie:die()
    end
end

-- 0.1.23: hit reaction is directional (see MTD_Physics). reactInfo =
-- { mode="gun"|"blast", ox=, oy=, aoe= } for outward fling / stagger.
local function applyDamageToZombie(zombie, damage, delayMs, reactInfo)
    if not MTD.isZombieAlive(zombie) then return false end
    if getFakeAttacker and zombie.setAttackedBy then
        zombie:setAttackedBy(getFakeAttacker())
    end
    local health = zombie:getHealth()
    local zk = zombieTrackKey(zombie)
    local nowMs = MTD.nowMs()
    pruneZombieMaxHealth(nowMs)
    zombieMaxHealthSeen[zk] = nowMs
    local maxHp = zombieMaxHealth[zk]
    if not maxHp or health > maxHp then
        maxHp = health
        zombieMaxHealth[zk] = maxHp
    end
    damage = math.max(0, damage or 0)
    local newHealth = health - damage
    if newHealth <= 0 then
        local zx, zy, zz = zombie:getX(), zombie:getY(), zombie:getZ() or 0
        killZombie(zombie)
        -- Report what actually happened (read back), not what we intended.
        local after = 0
        local dead = true
        if zombie.getHealth then after = math.max(0, zombie:getHealth() or 0) end
        if zombie.isDead then dead = zombie:isDead() end
        if not dead and after > 0 then
            -- Kill did not take: force the health to 0 so the zombie is dead.
            zombie:setHealth(0)
            dead = (not zombie.isDead) or zombie:isDead()
            after = math.max(0, zombie:getHealth() or 0)
        end
        sendZombieHit(zombie, math.max(0, health - (dead and 0 or after)), dead and 0 or after, maxHp, dead, delayMs)
        if dead and reactInfo and reactInfo.mode == "blast" and MTD.reactBlastHit then
            local dist = math.sqrt(MTD.dist2(reactInfo.ox or zx, reactInfo.oy or zy, zx, zy))
            MTD.reactBlastHit(zombie, true, reactInfo.ox, reactInfo.oy, dist, reactInfo.aoe, zx, zy, zz)
        end
        return true
    end
    -- 0.1.10: apply, then read back. If the health did not drop, force it.
    if zombie.applyDamage then
        zombie:applyDamage(damage)
    else
        zombie:setHealth(newHealth)
    end
    local after = zombie:getHealth()
    if after > newHealth + 0.0001 then
        zombie:setHealth(newHealth)
        after = zombie:getHealth()
    end
    if after <= 0 then
        local zx, zy, zz = zombie:getX(), zombie:getY(), zombie:getZ() or 0
        killZombie(zombie)
        local dead = (not zombie.isDead) or zombie:isDead()
        sendZombieHit(zombie, health, 0, maxHp, dead, delayMs)
        if reactInfo and reactInfo.mode == "blast" and MTD.reactBlastHit then
            local dist = math.sqrt(MTD.dist2(reactInfo.ox or zx, reactInfo.oy or zy, zx, zy))
            MTD.reactBlastHit(zombie, true, reactInfo.ox, reactInfo.oy, dist, reactInfo.aoe, zx, zy, zz)
        end
        return true
    end
    if reactInfo and reactInfo.mode == "blast" and MTD.reactBlastHit then
        local zx, zy = zombie:getX(), zombie:getY()
        local dist = math.sqrt(MTD.dist2(reactInfo.ox or zx, reactInfo.oy or zy, zx, zy))
        MTD.reactBlastHit(zombie, false, reactInfo.ox, reactInfo.oy, dist, reactInfo.aoe, zx, zy, zombie:getZ() or 0)
    elseif reactInfo and reactInfo.mode == "gun" and MTD.reactGunHit then
        MTD.reactGunHit(zombie, reactInfo.ox, reactInfo.oy)
    elseif MTD.reactGunHit then
        -- Fallback: brief stagger without a known origin.
        MTD.reactGunHit(zombie, zombie:getX() - 0.4, zombie:getY())
    end
    sendZombieHit(zombie, math.max(0, health - after), math.max(0, after), maxHp, false, delayMs)
    return true
end

local function playWorldSound(isoOrNil, x, y, z, radius, volume)
    -- radius/volume already resolved by MTD.combatAttract* when used for combat attract.
    local r = radius or 40
    local v = volume or 50
    if r <= 0 or v <= 0 then
        return
    end
    addSound(isoOrNil, math.floor(x), math.floor(y), math.floor(z or 0), r, v)
end

local function camoSoundMult(x, y, z)
    local data = MTD.getData and MTD.getData() or nil
    if not data or not data.emplacements then return 1.0 end
    local best = 1.0
    for _, emp in pairs(data.emplacements) do
        if emp.type == "CamoNet" and (emp.health or 0) > 0 and emp.enabled ~= false then
            local def = MTD.getDef(emp.type)
            local r = (def and def.camoRadius) or 10
            if (emp.z or 0) == (z or 0) and MTD.dist2(x, y, emp.x, emp.y) <= (r * r) then
                local m = (def and def.soundMult) or 0.55
                if m < best then best = m end
            end
        end
    end
    return best
end

local function playCombatAttractSound(isoOrNil, x, y, z, def)
    local radius = MTD.combatAttractRadius((def and def.soundRadius) or 40)
    radius = radius * camoSoundMult(x, y, z)
    local volume = MTD.combatAttractVolume((def and def.soundVolume) or 50)
    playWorldSound(isoOrNil, x, y, z, radius, volume)
end

local function zombiesInRange(cx, cy, cz, range, snapshot)
    local out = {}
    local r2 = range * range
    if snapshot then
        for i = 1, #snapshot do
            local e = snapshot[i]
            if e.zed == cz and MTD.dist2(cx, cy, e.x, e.y) <= r2 then
                out[#out + 1] = e.z
            end
        end
        return out
    end
    local list = MTD.getZombieList()
    if not list then return out end
    local size = list:size()
    for i = 0, size - 1 do
        local z = list:get(i)
        if MTD.isZombieAlive(z) then
            local zx, zy, zz = z:getX(), z:getY(), z:getZ()
            if zz == cz and MTD.dist2(cx, cy, zx, zy) <= r2 then
                out[#out + 1] = z
            end
        end
    end
    return out
end

local function nearestZombie(cx, cy, cz, range, minRange, snapshot, sector)
    local best, bestD = nil, nil
    local min2 = (minRange or 0) * (minRange or 0)
    sector = sector or "ALL"
    for _, z in ipairs(zombiesInRange(cx, cy, cz, range, snapshot)) do
        local zx, zy = z:getX(), z:getY()
        if MTD.pointInSector and not MTD.pointInSector(cx, cy, zx, zy, sector) then
            -- outside assigned fire sector
        else
            local d = MTD.dist2(cx, cy, zx, zy)
            if d >= min2 and (not bestD or d < bestD) then
                best, bestD = z, d
            end
        end
    end
    return best, bestD
end

local function filterSector(list, cx, cy, sector)
    if not list or not sector or sector == "ALL" or not MTD.pointInSector then
        return list
    end
    local out = {}
    for i = 1, #list do
        local z = list[i]
        if MTD.pointInSector(cx, cy, z:getX(), z:getY(), sector) then
            out[#out + 1] = z
        end
    end
    return out
end

local function damageEmplacementsInAoe(cx, cy, cz, aoe, amount)
    local data = MTD.getData()
    local a2 = aoe * aoe
    for _, emp in pairs(data.emplacements) do
        if emp.z == cz and MTD.dist2(cx, cy, emp.x, emp.y) <= a2 then
            emp.health = math.max(0, (emp.health or 0) - amount)
            MTD.syncIsoHealth(emp)
            if MTD.broadcastHealthBar then
                MTD.broadcastHealthBar(emp)
            end
            if emp.health <= 0 then
                MTD.removeEmplacement(emp.key, false)
            end
        end
    end
end

-- Area damage around (cx, cy). snapshot may be nil: then the live zombie list is used.
-- 0.1.23: blast origin is (cx, cy) so survivors and corpses are flung outward.
local function applyAoeAt(cx, cy, cz, aoe, baseDmg, friendlyAmount, snapshot)
    for _, z in ipairs(zombiesInRange(cx, cy, cz, aoe, snapshot)) do
        local dist = math.sqrt(MTD.dist2(cx, cy, z:getX(), z:getY()))
        -- Center keeps full damage; edge keeps ~45% so a cluster still dies/cripples.
        local falloff = 1.0
        if aoe > 0.01 then
            falloff = 1.0 - math.min(1.0, dist / aoe) * 0.55
        end
        -- Damage happens at impact, so hit feedback is not delayed on the client.
        applyDamageToZombie(z, baseDmg * falloff, 0, {
            mode = "blast", ox = cx, oy = cy, aoe = aoe,
        })
    end
    if friendlyAmount and friendlyAmount > 0 then
        damageEmplacementsInAoe(cx, cy, cz, aoe, friendlyAmount)
    end
end

-- 0.1.15: mortar shells in flight. Runtime only (not saved): a shell still in
-- the air when the game is saved or quit is simply dropped, so no stale task
-- survives a load. The firing mortar is not referenced, so removing or
-- destroying it while the shell flies cannot break the impact.
MTD.MORTAR_FLIGHT_MS = 700 -- must match the client tracer flight (MTD_Tracers.lua)
MTD._mortarShells = MTD._mortarShells or {}
local MAX_PENDING_SHELLS = 64

function MTD.queueMortarShell(tx, ty, tz, aoe, baseDmg, friendlyAmount, now, flightMs)
    local list = MTD._mortarShells
    if #list >= MAX_PENDING_SHELLS then
        -- Too many shells in flight: land the oldest one now instead of losing it.
        local old = table.remove(list, 1)
        if old then applyAoeAt(old.x, old.y, old.z, old.aoe, old.dmg, old.friendly, nil) end
    end
    local flight = flightMs or MTD.MORTAR_FLIGHT_MS
    if flight < 100 then flight = 100 end
    list[#list + 1] = {
        impactAt = (now or MTD.nowMs()) + flight,
        x = tx, y = ty, z = tz or 0,
        aoe = aoe,
        dmg = baseDmg,
        friendly = friendlyAmount or 0,
    }
end

function MTD.tickMortarShells()
    local list = MTD._mortarShells
    if not list or #list == 0 then return end
    local now = MTD.nowMs()
    local i = 1
    while i <= #list do
        local sh = list[i]
        if not sh or now >= (sh.impactAt or 0) then
            table.remove(list, i)
            if sh then
                -- Look at the zombies around the landing point now, not at launch.
                -- No pcall here: the kill path must not be wrapped (see killZombie).
                applyAoeAt(sh.x, sh.y, sh.z, sh.aoe, sh.dmg, sh.friendly, nil)
                -- 0.1.21: optional impact attraction. Default off keeps 0.1.19 behavior
                -- (only the launch sound attracts; landing blast does not).
                local sb = MTD.getSandbox()
                if sb.MortarImpactAttract then
                    local def = MTD.getDef("Mortar")
                    playCombatAttractSound(nil, sh.x, sh.y, sh.z, def)
                end
            end
        else
            i = i + 1
        end
    end
end

function MTD.fireEmplacement(emp, now, snapshot)
    local def = MTD.getDef(emp.type)
    if not def or def.layer ~= "kill" then return end
    if not emp.enabled then
        -- Toggle path also notifies; keep once-guard if combat sees it first.
        notifyStopOnce(emp, "disabled", "IGUI_MTD_StopDisabled")
        return
    end
    if (emp.health or 0) <= 0 then
        notifyStopOnce(emp, "destroyed", "IGUI_MTD_StopDestroyed")
        return
    end
    if now < (emp.nextAcquireMs or 0) then return end

    local sb = MTD.getSandbox()
    local range = MTD.effectiveRange and MTD.effectiveRange(emp, def, sb) or ((def.range or 10) * (sb.TurretRangeMult or 1))
    local dmgMult = sb.TurretDamageMult or 1
    local ammoMult = sb.AmmoUseMult or 1
    local sector = MTD.effectiveSector and MTD.effectiveSector(emp) or "ALL"
    local mx = emp.x + 0.5
    local my = emp.y + 0.5
    local mz = (emp.z or 0) + MUZZLE_Z

    if def.once then
        if not emp.claymoreArmed then return end
        local zs = filterSector(zombiesInRange(emp.x, emp.y, emp.z, range, snapshot), emp.x, emp.y, sector)
        if #zs == 0 then
            emp.nextAcquireMs = now + 600
            return
        end
        if def.tripFlare then
            -- Sense/warning only: light + sound, no kill damage.
            playCombatAttractSound(nil, emp.x, emp.y, emp.z, def)
            broadcastTempLight(emp.x + 0.5, emp.y + 0.5, emp.z or 0, def.lightRadius or 18, def.lightDurationMs or 20000, 1.0, 0.7, 0.25)
            emitTracer(mx, my, mz, mx, my, mz, "destroyed", true, def.lightRadius or 18)
            MTD.notifyNear(emp.x, emp.y, emp.z, 40, getText("IGUI_MTD_TripFlareTriggered"))
            emp.claymoreArmed = false
            emp.health = 0
            MTD.removeEmplacement(emp.key, false)
            return
        end
        for _, z in ipairs(zs) do
            applyDamageToZombie(z, (def.damage or 1) * dmgMult, 0, {
                mode = "blast", ox = emp.x, oy = emp.y, aoe = range,
            })
        end
        playCombatAttractSound(nil, emp.x, emp.y, emp.z, def)
        emitTracer(mx, my, mz, mx + range, my, mz, "claymore", true, range)
        emitTracer(mx, my, mz, mx, my + range, mz, "claymore", false)
        emitTracer(mx, my, mz, mx - range, my, mz, "claymore", false)
        emitTracer(mx, my, mz, mx, my - range, mz, "claymore", false)
        emp.claymoreArmed = false
        emp.health = 0
        MTD.removeEmplacement(emp.key, false)
        return
    end

    local interval = def.fireIntervalMs or 1000
    if now - (emp.lastFireMs or 0) < interval then return end

    local ammoCost = math.max(1, math.floor((def.ammoPerShot or 1) * ammoMult + 0.0001))
    if def.ammoType then
        if (emp.ammo or 0) < ammoCost then
            notifyStopOnce(emp, "ammo", "IGUI_MTD_StopOutOfAmmo")
            emp.nextAcquireMs = now + 1500
            return
        end
    end

    local target = nearestZombie(emp.x, emp.y, emp.z, range, def.minRange, snapshot, sector)
    if not target then
        emp.nextAcquireMs = now + 600
        return
    end

    if def.aoe and def.aoe > 0 then
        local tx, ty = target:getX(), target:getY()
        if emp.type == "Mortar" or emp.type == "GrenadeNest"
            or emp.type == "HeavyMortar" or emp.type == "FireMission" then
            -- Shell is only launched here. Damage resolves on landing
            -- (see MTD.tickMortarShells). Grenade nest uses a shorter flight
            -- so the impact matches the faster tracer arc.
            local flight = MTD.MORTAR_FLIGHT_MS
            if emp.type == "GrenadeNest" then
                flight = def.flightMs or 350
            elseif emp.type == "HeavyMortar" or emp.type == "FireMission" then
                flight = def.flightMs or MTD.MORTAR_FLIGHT_MS
            end
            MTD.queueMortarShell(tx, ty, emp.z or 0, def.aoe, (def.damage or 0.5) * dmgMult,
                def.friendlyFire and (12 * dmgMult) or 0, now, flight)
        else
            applyAoeAt(tx, ty, emp.z, def.aoe, (def.damage or 0.5) * dmgMult,
                def.friendlyFire and (12 * dmgMult) or 0, snapshot)
        end
    else
        -- MG / sniper / shotgun.
        applyDamageToZombie(target, (def.damage or 0.3) * dmgMult, 0, {
            mode = "gun", ox = emp.x + 0.5, oy = emp.y + 0.5,
        })
        -- 0.1.27: shotgun nest fires a short scatter cone — extra pellets on
        -- nearby zombies, not just a renamed MG.
        if emp.type == "ShotgunNest" then
            local pellets = 0
            local spread = def.spreadRange or math.max(3, (def.range or 7) * 0.65)
            -- Optics also stretch the scatter cone slightly.
            if MTD.upgradeLevel then
                spread = spread * (1 + 0.10 * MTD.upgradeLevel(emp, "Optics"))
            end
            for _, z in ipairs(filterSector(zombiesInRange(emp.x, emp.y, emp.z, spread, snapshot), emp.x, emp.y, sector)) do
                if z ~= target and pellets < (def.extraPellets or 2) then
                    applyDamageToZombie(z, (def.damage or 0.3) * dmgMult * (def.pelletFactor or 0.45), 0, {
                        mode = "gun", ox = emp.x + 0.5, oy = emp.y + 0.5,
                    })
                    pellets = pellets + 1
                end
            end
        end
    end

    if def.ammoType then
        emp.ammo = math.max(0, (emp.ammo or 0) - ammoCost)
        -- Notify on the shot that empties the mag: after ammo hits 0,
        -- combatNeedsZombieScan skips this emp so fireEmplacement won't run again.
        if (emp.ammo or 0) < ammoCost then
            notifyStopOnce(emp, "ammo", "IGUI_MTD_StopOutOfAmmo")
        else
            clearStopReason(emp)
        end
    else
        clearStopReason(emp)
    end
    emp.lastFireMs = now
    -- Wear from firing. Do not transmit the iso object every shot.
    emp.health = math.max(0, (emp.health or 0) - 0.05)
    playCombatAttractSound(nil, emp.x, emp.y, emp.z, def)
    do
        local tx, ty, tz = target:getX(), target:getY(), target:getZ()
        local kind = "mg"
        local lifeOverride = nil
        if emp.type == "Mortar" then
            kind = "mortar"
        elseif emp.type == "GrenadeNest" then
            kind = "mortar"
            lifeOverride = def.flightMs or 350
        elseif emp.type == "SniperNest" then
            kind = "sniper"
        elseif emp.type == "ShotgunNest" then
            kind = "mg"
        end
        -- Keep world origin on this emplacement; only raise Z for screen height.
        -- playSound=true; pass aoe as visual radius so the blast matches damage radius
        emitTracer(mx, my, mz, tx, ty, (tz or 0) + 0.35, kind, true, def.aoe, lifeOverride)
    end
    if emp.health <= 0 then
        notifyStopOnce(emp, "destroyed", "IGUI_MTD_StopDestroyed")
        MTD.removeEmplacement(emp.key, false)
    end
end

function MTD.tickCombat(snapshot)
    local data = MTD.getData()
    local now = MTD.nowMs()
    local n = 0
    for _, emp in pairs(data.emplacements) do
        local def = MTD.getDef(emp.type)
        if def and def.layer == "kill" then
            MTD.fireEmplacement(emp, now, snapshot)
            n = n + 1
            if n >= 40 then
                break
            end
        end
    end
end

function MTD.reloadEmplacement(player, key, amount)
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return false, "missing" end
    local def = MTD.getDef(emp.type)
    if not def or not def.ammoType then return false, "no_ammo_type" end
    -- Sync world damage first so status matches reality.
    if MTD.pullWorldDamageIntoEmplacements then
        MTD.pullWorldDamageIntoEmplacements()
    end
    emp = data.emplacements[key]
    if not emp then return false, "missing" end

    local need = math.min(amount or 30, (emp.maxAmmo or 0) - (emp.ammo or 0))
    if need <= 0 then return false, "ammo_full" end
    local inv = player:getInventory()
    if not inv then return false, "no_ammo" end

    local ammoType = def.ammoType
    -- B42: OpenBoxOfBullets20 -> 20 loose; shotgun box -> 25; OpenCarton12 -> 12 boxes.
    -- 0.1.25/0.1.26: Firebase field crates also unpack here.
    local boxType, cartonType, fieldCrateType, fieldCrateBoxes = nil, nil, nil, 0
    local specialCrateType, specialCrateLoose = nil, 0
    local boxRounds = 20
    if ammoType == "Base.556Bullets" then
        boxType, cartonType = "Base.556Box", "Base.556Carton"
        fieldCrateType, fieldCrateBoxes = "MilitaryTowerDefense.AmmoCrate556", 3
        boxRounds = 20
    elseif ammoType == "Base.308Bullets" then
        boxType, cartonType = "Base.308Box", "Base.308Carton"
        fieldCrateType, fieldCrateBoxes = "MilitaryTowerDefense.AmmoCrate308", 2
        boxRounds = 20
    elseif ammoType == "Base.ShotgunShells" then
        boxType, cartonType = "Base.ShotgunShellsBox", "Base.ShotgunShellsCarton"
        fieldCrateType, fieldCrateBoxes = "MilitaryTowerDefense.ShotgunShellCrate", 2
        boxRounds = 25
    elseif ammoType == "MilitaryTowerDefense.MortarShell" then
        specialCrateType, specialCrateLoose = "MilitaryTowerDefense.MortarShellCrate", 6
    elseif ammoType == "MilitaryTowerDefense.Round40mm" then
        specialCrateType, specialCrateLoose = "MilitaryTowerDefense.Round40mmCrate", 6
    end

    local function countLoose()
        if inv.getItemCountRecurse then
            return inv:getItemCountRecurse(ammoType) or 0
        end
        return 0
    end

    local function addLoose(n)
        if n <= 0 then return end
        if inv.AddItems then
            inv:AddItems(ammoType, n)
        else
            for i = 1, n do
                if inv.AddItem then inv:AddItem(ammoType) end
            end
        end
    end

    local function addBoxes(n)
        if n <= 0 or not boxType then return end
        if inv.AddItems then
            inv:AddItems(boxType, n)
        else
            for i = 1, n do
                if inv.AddItem then inv:AddItem(boxType) end
            end
        end
    end

    -- Open containers into inventory until we have enough loose rounds (or run out).
    while countLoose() < need do
        local opened = false
        if boxType then
            local box = inv:getFirstTypeRecurse(boxType)
            if box then
                inv:Remove(box)
                addLoose(boxRounds)
                opened = true
            end
        end
        if not opened and cartonType then
            local carton = inv:getFirstTypeRecurse(cartonType)
            if carton then
                inv:Remove(carton)
                -- Prefer spilling to boxes so the player keeps packed ammo if we don't need all.
                addBoxes(12)
                opened = true
            end
        end
        if not opened and fieldCrateType then
            local crate = inv:getFirstTypeRecurse(fieldCrateType)
            if crate then
                inv:Remove(crate)
                addBoxes(fieldCrateBoxes or 0)
                opened = true
            end
        end
        if not opened and specialCrateType then
            local crate = inv:getFirstTypeRecurse(specialCrateType)
            if crate then
                inv:Remove(crate)
                addLoose(specialCrateLoose or 0)
                opened = true
            end
        end
        if not opened then
            break
        end
    end

    local taken = 0
    while taken < need do
        local it = inv:getFirstTypeRecurse(ammoType)
        if not it then break end
        inv:Remove(it)
        taken = taken + 1
    end

    if taken <= 0 then
        return false, "no_ammo"
    end
    emp.ammo = (emp.ammo or 0) + taken
    clearStopReason(emp)
    MTD.saveTransmit()
    return true, taken
end

function MTD.repairEmplacement(player, key)
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return false, "missing" end
    -- Zombie thumps damage IsoThumpable first; pull that into emp.health before the full check.
    if MTD.pullWorldDamageIntoEmplacements then
        MTD.pullWorldDamageIntoEmplacements()
    end
    emp = data.emplacements[key]
    if not emp then return false, "missing" end

    if (emp.health or 0) >= (emp.maxHealth or 0) then
        return false, "hp_full"
    end
    local inv = player:getInventory()
    if not inv then return false, "no_mats" end

    -- 0.1.25: Field Repair Kit first (50% heal); otherwise scrap materials (25%).
    local healFrac = 0.25
    local used = nil
    local kit = inv:getFirstTypeRecurse("MilitaryTowerDefense.FieldRepairKit")
    if kit then
        inv:Remove(kit)
        used = "MilitaryTowerDefense.FieldRepairKit"
        healFrac = 0.50
    else
        local matOrder = {
            "Base.ScrapMetal",
            "Base.SheetMetal",
            "Base.SmallSheetMetal",
            "Base.Plank",
        }
        for i = 1, #matOrder do
            local it = inv:getFirstTypeRecurse(matOrder[i])
            if it then
                inv:Remove(it)
                used = matOrder[i]
                break
            end
        end
    end
    if not used then
        return false, "no_mats"
    end
    emp.health = math.min(emp.maxHealth, (emp.health or 0) + math.floor(emp.maxHealth * healFrac))
    MTD.syncIsoHealth(emp)
    if emp._stopReason == "destroyed" then
        emp._stopReason = nil
    end
    MTD.saveTransmit()
    return true, math.floor(emp.health)
end


function MTD.useSignalFlare(player)
    if not player then return false, "no_player" end
    local inv = player:getInventory()
    if not inv then return false, "no_item" end
    local it = inv:getFirstTypeRecurse("MilitaryTowerDefense.SignalFlare")
    if not it then return false, "no_item" end
    inv:Remove(it)
    local x = player:getX()
    local y = player:getY()
    local z = player:getZ() or 0
    if addSound then
        addSound(player, x, y, z, 50, 80)
    end
    broadcastTempLight(x, y, z, 16, 12000, 1.0, 0.55, 0.2)
    local name = MTD.playerName and MTD.playerName(player) or "Player"
    MTD.notifyNear(x, y, z, 45, getText("IGUI_MTD_SignalFlareUsed", name))
    return true
end


function MTD.useFieldMedkit(player)
    if not player then return false, "no_player" end
    local inv = player:getInventory()
    if not inv then return false, "no_item" end
    local it = inv:getFirstTypeRecurse("MilitaryTowerDefense.FieldMedkit")
    if not it then return false, "no_item" end
    inv:Remove(it)

    local healed = false
    local ok, err = pcall(function()
        local bd = player.getBodyDamage and player:getBodyDamage() or nil
        if not bd then return end
        local parts = bd.getBodyParts and bd:getBodyParts() or nil
        if parts then
            for i = 0, parts:size() - 1 do
                local bp = parts:get(i)
                if bp then
                    if bp.bleeding and bp.setBleeding and bp:bleeding() then
                        bp:setBleeding(false)
                    end
                    if bp.AddHealth then
                        bp:AddHealth(20)
                        healed = true
                    elseif bp.SetHealth and bp.getHealth then
                        local h = bp:getHealth() or 0
                        bp:SetHealth(math.min(100, h + 20))
                        healed = true
                    end
                end
            end
        end
        if bd.setFoodSicknessLevel and bd.getFoodSicknessLevel then
            bd:setFoodSicknessLevel(math.max(0, (bd:getFoodSicknessLevel() or 0) - 15))
        end
    end)
    if not ok then
        print("[MilitaryTowerDefense] FieldMedkit heal pcall: " .. tostring(err))
    end
    -- Always leave some first-aid supplies so the kit is useful even if body APIs differ.
    if inv.AddItem then
        inv:AddItem("Base.AlcoholBandage")
        inv:AddItem("Base.Bandage")
    end
    return true, healed
end

print("[MilitaryTowerDefense] MTD_Combat loaded (0.1.31)")
