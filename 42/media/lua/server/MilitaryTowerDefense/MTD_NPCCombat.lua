-- MilitaryTowerDefense NPC combat, injury, death, and infected-soldier zombies.
-- Hits use IsoZombie.Hit / Kill, the same public methods MTD_Combat already calls.
-- Zombie attention uses IsoZombie.spotted(IsoMovingObject, boolean), not a custom path.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt.

if isClient() then return end

require "MilitaryTowerDefense/MTD_NPCBody"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
local Body = MTD.NPCBody

MTD.NPCCombat = MTD.NPCCombat or {}
local Combat = MTD.NPCCombat

local armedCooldown = {}

local function cfg()
    return MTD.NPCConfig or {}
end

local function dist2(ax, ay, bx, by)
    local dx = ax - bx
    local dy = ay - by
    return dx * dx + dy * dy
end

function Combat.zombiesOnSquare(sq, out)
    if not sq or not sq.getMovingObjects then return out end
    local mos = sq:getMovingObjects()
    if not mos or not mos.size then return out end
    for i = 0, mos:size() - 1 do
        local o = mos:get(i)
        if MTD.isZombieAlive and MTD.isZombieAlive(o) then
            out[#out + 1] = o
        elseif o and instanceof(o, "IsoZombie") and not (o.isDead and o:isDead()) then
            out[#out + 1] = o
        end
    end
    return out
end

function Combat.adjacentZombies(actor)
    local out = {}
    if not actor or not actor.getCurrentSquare then return out end
    local sq = actor:getCurrentSquare()
    if not sq or not getCell then return out end
    local cell = getCell()
    if not cell or not cell.getGridSquare then return out end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    for dx = -1, 1 do
        for dy = -1, 1 do
            Combat.zombiesOnSquare(cell:getGridSquare(x + dx, y + dy, z), out)
        end
    end
    return out
end

function Combat.zombiesNear(x, y, z, radius, limit)
    local out = {}
    local list = MTD.getZombieList and MTD.getZombieList() or nil
    if not list or not list.size then return out end
    local r2 = (radius or 12) * (radius or 12)
    local size = list:size()
    local step = 1
    if size > 700 then step = math.floor(size / 700) end
    if step < 1 then step = 1 end
    z = z or 0
    limit = limit or 10
    for i = 0, size - 1, step do
        local zed = list:get(i)
        local alive = false
        if MTD.isZombieAlive then
            alive = MTD.isZombieAlive(zed)
        elseif zed and instanceof(zed, "IsoZombie") and not (zed.isDead and zed:isDead()) then
            alive = true
        end
        if alive and (zed:getZ() or 0) == z then
            if dist2(zed:getX(), zed:getY(), x, y) <= r2 then
                out[#out + 1] = zed
                if #out >= limit then break end
            end
        end
    end
    return out
end

function Combat.notice(zombie, actor)
    if not zombie or not actor or not zombie.spotted then return end
    local target = zombie.getTarget and zombie:getTarget() or nil
    if target and target ~= actor then return end
    zombie:spotted(actor, true)
end

local function weaponDamage(weapon, actor)
    local minD, maxD = 0.15, 0.35
    if weapon and weapon.getMinDamage then minD = weapon:getMinDamage() or minD end
    if weapon and weapon.getMaxDamage then maxD = weapon:getMaxDamage() or maxD end
    if maxD < minD then maxD = minD end
    local dmg = minD + (maxD - minD) * (ZombRand(100) / 100)
    if actor and actor.getPerkLevel and Perks and Perks.Aiming then
        local aim = actor:getPerkLevel(Perks.Aiming) or 0
        dmg = dmg * (1 + aim * 0.05)
    end
    return math.max(0.05, dmg)
end

function Combat.hurtCharacter(target, amount)
    if not target or amount <= 0 then return end
    if instanceof(target, "IsoZombie") then return end
    if target.getBodyDamage then
        local bd = target:getBodyDamage()
        if bd and bd.ReduceGeneralHealth then
            bd:ReduceGeneralHealth(amount)
            return
        end
    end
    if target.getHealth and target.setHealth then
        target:setHealth(math.max(0, (target:getHealth() or 1) - amount / 100))
    end
end

local function applyZombieDamage(zombie, actor, weapon, dmg)
    if not zombie then return false end
    local before = zombie.getHealth and zombie:getHealth() or 1
    if weapon and instanceof(weapon, "HandWeapon") and zombie.Hit then
        zombie:Hit(weapon, actor, dmg, false, 1)
    end
    local after = zombie.getHealth and zombie:getHealth() or before
    if after > before - 0.001 then
        local nextHp = before - dmg
        if nextHp <= 0 then
            if zombie.Kill then
                zombie:Kill(actor)
            end
            if zombie.isDead and not zombie:isDead() and zombie.setHealth then
                zombie:setHealth(0)
            end
            if zombie.die and zombie.isDead and not zombie:isDead() then
                zombie:die()
            end
        elseif zombie.setHealth then
            zombie:setHealth(nextHp)
        end
    end
    if zombie.isDead and zombie:isDead() then return true end
    if zombie.getHealth and zombie:getHealth() <= 0 then return true end
    return false
end

function Combat.tryAttack(actor, zombie)
    if not actor or not zombie then return false end
    if zombie.isDead and zombie:isDead() then return false end
    local dx = zombie:getX() - actor:getX()
    local dy = zombie:getY() - actor:getY()
    local dist = math.sqrt(dx * dx + dy * dy)
    local weapon = actor.getPrimaryHandItem and actor:getPrimaryHandItem() or nil
    local ranged = weapon and weapon.isRanged and weapon:isRanged()
    local c = cfg().combat or {}
    local range = ranged and (c.fireRange or 16) or (c.meleeRange or 1.45)
    if weapon and weapon.getMaxRange and ranged then
        local wr = weapon:getMaxRange()
        if wr and wr > 1 then range = math.min(range, wr) end
    end
    if dist > range then return false end
    local rt = nil
    if actor.getModData then
        local md = actor:getModData()
        if md and md.MTD_NPC then
            rt = Body.runtimeOf(md.MTD_NPC)
        end
    end
    local now = MTD.nowMs and MTD.nowMs() or 0
    if rt and rt.nextSwing and now < rt.nextSwing then return false end
    if rt then rt.nextSwing = now + (c.cooldownMs or 850) end
    if actor.faceThisObject then actor:faceThisObject(zombie) end
    if ranged and weapon and weapon.getCurrentAmmoCount and weapon:getCurrentAmmoCount() <= 0 then
        local inv = actor.getInventory and actor:getInventory() or nil
        local ammoType = weapon.getAmmoType and weapon:getAmmoType() or nil
        local box = nil
        if inv and ammoType and inv.getFirstTypeRecurse then
            box = inv:getFirstTypeRecurse(ammoType)
        end
        if box and inv.Remove then
            inv:Remove(box)
            if weapon.setCurrentAmmoCount and weapon.getMaxAmmo then
                weapon:setCurrentAmmoCount(weapon:getMaxAmmo())
            end
        else
            return false
        end
    end
    local dmg = weaponDamage(weapon, actor)
    local killed = applyZombieDamage(zombie, actor, weapon, dmg)
    if MTD.emitEffect then
        MTD.emitEffect(ranged and "gun" or "melee", actor:getX(), actor:getY(), actor:getZ() or 0, ranged and 18 or 4)
    end
    return true, killed
end

function Combat.injure(id, amount, infect)
    local actor = Body.actor(id)
    local rec = Body.getRecord(id)
    if not actor or not rec then return false end
    amount = amount or 0
    if amount > 0 and actor.getBodyDamage then
        local bd = actor:getBodyDamage()
        if bd and bd.ReduceGeneralHealth then
            bd:ReduceGeneralHealth(amount)
        elseif actor.setHealth and actor.getHealth then
            actor:setHealth(math.max(0, (actor:getHealth() or 1) - amount / 100))
        end
    end
    if infect and actor.getBodyDamage then
        local bd = actor:getBodyDamage()
        if bd and bd.setInfected then bd:setInfected(true) end
        rec.infected = true
        if bd and bd.getBodyPart and BodyPartType and BodyPartType.Hand_L then
            local part = bd:getBodyPart(BodyPartType.Hand_L)
            if part and part.SetBitten then part:SetBitten(true) end
        end
    end
    rec.health = Body.healthOf(actor)
    rec.infected = Body.infectedOf(actor, rec)
    return true
end

local function outfitFor(rec)
    if rec and rec.outfit then return rec.outfit end
    if rec and rec.female then return nil end
    return "ArmyCamoGreen"
end

function Combat.spawnTurned(rec, armed)
    if not addZombiesInOutfit then return nil end
    local x = math.floor(rec.x or 0)
    local y = math.floor(rec.y or 0)
    local z = math.floor(rec.z or 0)
    local femaleChance = rec.female and 100 or 0
    local outfit = outfitFor(rec)
    local okList = addZombiesInOutfit(x, y, z, 1, outfit, femaleChance, false, false, false, false, false, false, 1.0, false, 0, false, false, false)
    if not okList or not okList.size or okList:size() < 1 then return nil end
    local zed = okList:get(0)
    if not zed then return nil end
    if zed.getModData then
        local md = zed:getModData()
        md.MTD_FromNpc = rec.id
        if armed then
            md.MTD_Armed = true
            md.MTD_ArmedId = rec.id
            md.MTD_Weapon = rec.weapon
            md.MTD_Ammo = (cfg().combat and cfg().combat.gunAmmo) or 15
        end
    end
    if armed and rec.weapon and zed.getInventory then
        local inv = zed:getInventory()
        if inv and inv.AddItem then
            local item = inv:AddItem(rec.weapon)
            if item then
                if zed.setPrimaryHandItem then zed:setPrimaryHandItem(item) end
                local ranged = item.isRanged and item:isRanged()
                if zed.setSecondaryHandItem and not ranged then
                    zed:setSecondaryHandItem(item)
                end
                if zed.addItemToSpawnAtDeath then zed:addItemToSpawnAtDeath(item) end
                if item.setCurrentAmmoCount and item.getMaxAmmo and ranged then
                    item:setCurrentAmmoCount(item:getMaxAmmo())
                end
            end
        end
    end
    return zed
end

function Combat.finish(id, mode, attacker)
    local rec = Body.getRecord(id)
    if not rec or not rec.alive then return false end
    local actor = Body.actor(id)
    Body.syncPos(id)
    rec.weapon = Body.primaryType(actor) or rec.weapon
    local infectedSoldier = (rec.role == "soldier" or rec.wasSoldier) and rec.infected
    if mode == "turn" then
        Body.removeActor(id)
        Combat.spawnTurned(rec, infectedSoldier and true or false)
        rec.alive = false
        rec.state = "turned"
        rec.deadReason = infectedSoldier and "armed_zombie" or "zombie"
        rec.order = nil
    else
        if actor and actor.Kill then
            actor:Kill(attacker)
        end
        if actor and actor.isDead and not actor:isDead() and actor.die then
            actor:die()
        end
        Body.forgetActor(id)
        rec.alive = false
        rec.state = "dead"
        rec.deadReason = "dead"
        rec.order = nil
    end
    Combat.onCompanionDown(id, mode == "turn" and "grabbed" or "dead")
    Body.commit()
    if MTD.Army and MTD.Army.onNpcDown then
        MTD.Army.onNpcDown(rec, mode)
    end
    return true
end

function Combat.onCompanionDown(id, kind)
    local rec = Body.getRecord(id)
    if not rec or not rec.groupId then return end
    local bump = (cfg().stress and cfg().stress.companionDown) or 16
    Body.eachRecord(function(otherId, other)
        if otherId ~= id and other.alive and other.groupId == rec.groupId then
            other.stress = math.min(100, (other.stress or 0) + bump)
            other.lastCompanionEvent = kind
        end
    end)
end

function Combat.bite(id, zombie)
    local rec = Body.getRecord(id)
    if not rec or not rec.alive then return end
    local grab = cfg().grab or {}
    Combat.injure(id, grab.biteDamage or 6, true)
    rec.state = "fight"
    rec.grabbed = true
    if zombie then Combat.notice(zombie, Body.actor(id)) end
    local actor = Body.actor(id)
    if actor then Combat.tryAttack(actor, zombie) end
    if (rec.health or 100) <= 1 then
        local turn = ZombRand(100) < (grab.turnChance or 55)
        Combat.finish(id, turn and "turn" or "death", zombie)
    end
end

local function rememberArmed(zed)
    if not zed or not zed.getModData then return end
    local md = zed:getModData()
    if not md or not md.MTD_Armed then return end
    Combat._armed = Combat._armed or {}
    Combat._armed[md.MTD_ArmedId or tostring(zed)] = zed
end

function Combat.refreshArmed()
    Combat._armed = {}
    local list = MTD.getZombieList and MTD.getZombieList() or nil
    if not list or not list.size then return end
    local size = list:size()
    for i = 0, size - 1 do
        local zed = list:get(i)
        if zed and not (zed.isDead and zed:isDead()) and zed.hasModData and zed:hasModData() then
            rememberArmed(zed)
        end
    end
end

function Combat.tickArmed()
    local now = MTD.nowMs and MTD.nowMs() or 0
    if not Combat._armedAt or now - Combat._armedAt > 2000 then
        Combat.refreshArmed()
        Combat._armedAt = now
    end
    local c = cfg().combat or {}
    local armed = Combat._armed or {}
    for id, zed in pairs(armed) do
        if not zed or (zed.isDead and zed:isDead()) then
            armed[id] = nil
        else
            local md = zed.getModData and zed:getModData() or nil
            if not md or not md.MTD_Armed then
                armed[id] = nil
            elseif not armedCooldown[id] or now >= armedCooldown[id] then
                local weapon = zed.getPrimaryHandItem and zed:getPrimaryHandItem() or nil
                local ranged = weapon and weapon.isRanged and weapon:isRanged()
                local ammo = md.MTD_Ammo or 0
                local range = (ranged and ammo > 0) and (c.fireRange or 16) or (c.meleeRange or 1.45)
                local r2 = range * range
                local zx, zy, zz = zed:getX(), zed:getY(), zed:getZ() or 0
                local best, bestD = nil, nil
                local function consider(obj)
                    if obj and (obj:getZ() or 0) == zz and not (obj.isDead and obj:isDead()) then
                        local d = dist2(obj:getX(), obj:getY(), zx, zy)
                        if d <= r2 and (not bestD or d < bestD) then
                            best, bestD = obj, d
                        end
                    end
                end
                local players = Body.realPlayers()
                for p = 1, #players do consider(players[p]) end
                Body.eachRecord(function(_, rec)
                    if rec.alive then consider(Body.actor(rec.id)) end
                end)
                if best then
                    Combat.notice(zed, best)
                    if zed.faceThisObject then zed:faceThisObject(best) end
                    local dmg = weaponDamage(weapon, zed)
                    if ranged and ammo <= 0 then dmg = dmg * 0.35 end
                    Combat.hurtCharacter(best, math.max(1, dmg * 10))
                    if ranged and ammo > 0 then md.MTD_Ammo = ammo - 1 end
                    armedCooldown[id] = now + (c.cooldownMs or 850)
                else
                    local look = Body.nearestPlayer(zx, zy, zz)
                    if look and dist2(look:getX(), look:getY(), zx, zy) < 22 * 22 then
                        Combat.notice(zed, look)
                    end
                end
            end
        end
    end
end

print("[MilitaryTowerDefense] MTD_NPCCombat loaded")
