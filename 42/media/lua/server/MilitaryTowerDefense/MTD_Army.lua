if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"

-- 据点上的军队记录、命令入口、训练、压力、逃兵、阵亡。
-- 不改据点格子键。稳定编号优先读 base.stableId，否则用现有 base.id。
-- 结构参考 Living Fellows（MIT，Copyright (c) 2026 Living Fellows contributors）。
-- 许可全文：vendor/living-fellows/LICENSE。本文件是 Firebase 自己的实现。

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.Army = MTD.Army or {}
MTD.Army._selected = MTD.Army._selected or {}

local function T(key, ...)
    if not getText then return key end
    if select("#", ...) > 0 then return getText(key, ...) end
    return getText(key)
end

local function roll(n)
    if n <= 1 then return 0 end
    if ZombRand then return ZombRand(n) end
    return math.random(0, n - 1)
end

local function chance(p)
    local n = math.floor((p or 0) * 1000)
    if n <= 0 then return false end
    return roll(1000) < n
end

function MTD.Army.players()
    local out = {}
    local seen = {}
    if getOnlinePlayers then
        local players = getOnlinePlayers()
        if players and players.size then
            for i = 0, players:size() - 1 do
                local p = players:get(i)
                if p and not seen[p] then
                    seen[p] = true
                    out[#out + 1] = p
                end
            end
        end
    end
    if getNumActivePlayers and getSpecificPlayer then
        for i = 0, getNumActivePlayers() - 1 do
            local p = getSpecificPlayer(i)
            if p and not seen[p] then
                seen[p] = true
                out[#out + 1] = p
            end
        end
    end
    return out
end

function MTD.Army.world()
    local data = MTD.getData()
    if type(data.armyWorld) ~= "table" then
        data.armyWorld = { version = 1, nextId = 1, nextGroup = 1, survivors = {} }
    end
    data.armyWorld.survivors = data.armyWorld.survivors or {}
    data.armyWorld.nextId = data.armyWorld.nextId or 1
    data.armyWorld.nextGroup = data.armyWorld.nextGroup or 1
    return data.armyWorld
end

function MTD.Army.stableId(base, key)
    if not base then return tostring(key or "") end
    if base.stableId and tostring(base.stableId) ~= "" then return tostring(base.stableId) end
    if base.id and tostring(base.id) ~= "" then return tostring(base.id) end
    return tostring(key or "")
end

function MTD.Army.findBase(id)
    if id == nil or tostring(id) == "" then return nil, nil end
    local want = tostring(id)
    local data = MTD.getData()
    for key, base in pairs(data.bases or {}) do
        if tostring(key) == want or tostring(base.id) == want or tostring(base.stableId or "") == want then
            return base, key
        end
    end
    return nil, nil
end

function MTD.Army.isGrey(base)
    if not base then return false end
    if base.grey or base.greyed or base.grayed or base.anchorMissing then return true end
    if base.active == false or base.inactive == true then return true end
    return false
end

function MTD.Army.radiusOf(base)
    if MTD.Base and type(MTD.Base.radiusOf) == "function" then
        return MTD.Base.radiusOf(base)
    end
    if type(base.radius) == "number" and base.radius > 0 then return base.radius end
    local army = base.army
    local id = army and army.echelon or "squad"
    if MTD.baseRadiusForEchelon then return MTD.baseRadiusForEchelon(id) end
    local map = MTD.Army.Config and MTD.Army.Config.radius or {}
    return map[id] or map.squad or 40
end

function MTD.Army.garrisonPoint(base, sector)
    local radius = MTD.Army.radiusOf(base)
    sector = MTD.normalizeSector(sector or "N")
    if sector == "ALL" or not MTD.SECTOR_DIR_VEC[sector] then
        return base.x or 0, base.y or 0, base.z or 0
    end
    local vec = MTD.SECTOR_DIR_VEC[sector]
    local dist = radius * 0.55
    return (base.x or 0) + vec[1] * dist, (base.y or 0) + vec[2] * dist, base.z or 0
end

function MTD.Army.ensure(base)
    if type(base.army) ~= "table" then base.army = {} end
    local a = base.army
    a.version = 1
    if a.merit == nil then a.merit = 0 end
    a.rank = a.rank or "sfc"
    a.echelon = a.echelon or "squad"
    a.tech = a.tech or "field"
    if a.enforceCap == nil then a.enforceCap = false end
    if a.autoLogistics == nil then a.autoLogistics = false end
    a.soldiers = a.soldiers or {}
    a.squads = a.squads or {}
    a.training = a.training or {}
    a.losses = a.losses or {}
    a.reports = a.reports or {}
    a.pendingLoot = a.pendingLoot or {}
    a.pendingZombies = a.pendingZombies or {}
    a.shortages = a.shortages or {}
    a.unlocked = a.unlocked or { squad = true }
    a.unlocked.squad = true
    a.nextSquad = a.nextSquad or 1
    if type(a.name) ~= "string" then a.name = "" end
    MTD.Army.refreshUnlocks(a)
    return a
end

function MTD.Army.refreshUnlocks(army)
    if not army then return end
    army.unlocked = army.unlocked or { squad = true }
    army.unlocked.squad = true
    local ei = MTD.Army.echelonIndex(army.echelon)
    local ti = MTD.Army.techIndex(army.tech)
    if ei >= MTD.Army.echelonIndex("company") and ti >= MTD.Army.techIndex("fire_support") then
        army.unlocked.company = true
    end
    if ei >= MTD.Army.echelonIndex("battalion") and ti >= MTD.Army.techIndex("battalion_support") then
        army.unlocked.battalion = true
    end
end

function MTD.Army.squadCap(army)
    local map = MTD.Army.Config.squadCap
    return map[army.echelon] or 1
end

function MTD.Army.capState(base)
    local army = base.army or {}
    local cap = MTD.Army.squadCap(army)
    local n = #(army.squads or {})
    return n > cap, n, cap
end

local function hasTrait(person, id)
    for i = 1, #(person.traits or {}) do
        if person.traits[i] == id then return true end
    end
    return false
end

function MTD.Army.stressBand(person)
    local stress = person.stress or 0
    if hasTrait(person, "numb") then
        stress = math.min(MTD.Army.Config.stress.numbCap, stress)
    end
    person.stress = math.max(0, math.min(100, stress))
    local s = person.stress
    local c = MTD.Army.Config.stress
    if s >= c.high then return "panic" end
    if s >= c.mid then return "high" end
    if s >= c.low then return "mid" end
    return "low"
end

function MTD.Army.isMember(base, name)
    if not name or name == "" then return false end
    local commander = base.commander or base.owner
    if type(commander) == "table" then commander = commander.name or commander.username end
    if commander and tostring(commander) == name then return true end
    local list = base.members or base.memberNames
    if type(list) ~= "table" then return false end
    if list[name] == true then return true end
    for k, v in pairs(list) do
        if v == name or k == name then return true end
        if type(v) == "table" and (v.name == name or v.username == name) then return true end
    end
    return false
end

function MTD.Army.allow(player, base, action)
    if MTD.Base then
        local admin = action == "manage" or action == "reactivate"
        if admin then
            if MTD.Base.canAdmin and MTD.Base.canAdmin(player, base) then return true, nil end
            return false, "not_commander"
        end
        if MTD.Base.canOperate and MTD.Base.canOperate(player, base) then return true, nil end
        return false, "not_member"
    end
    if not isServer() then return true, nil end
    local name = MTD.playerName(player)
    local commander = base.commander or base.owner
    if type(commander) == "table" then commander = commander.name or commander.username end
    local managed = commander and tostring(commander) ~= ""
    local member = (not managed) or tostring(commander) == name or MTD.Army.isMember(base, name)
    local lead = (not managed) or tostring(commander) == name
    if action == "order" or action == "train" or action == "supply" then
        if member then return true, nil end
        return false, "not_member"
    end
    if lead then return true, nil end
    return false, "not_commander"
end

function MTD.Army.findSoldier(base, id)
    local army = base and base.army
    if not army then return nil, nil end
    for i = 1, #(army.soldiers or {}) do
        if army.soldiers[i].id == id then return army.soldiers[i], i end
    end
    return nil, nil
end

function MTD.Army.findSquad(base, id)
    local army = base and base.army
    if not army then return nil, nil end
    for i = 1, #(army.squads or {}) do
        if army.squads[i].id == id then return army.squads[i], i end
    end
    return nil, nil
end

function MTD.Army.findByNpc(npcId)
    if npcId == nil or tostring(npcId) == "" then return nil, nil end
    local want = tostring(npcId)
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        local army = base.army
        if army then
            for i = 1, #(army.soldiers or {}) do
                local s = army.soldiers[i]
                if s and tostring(s.npcId or "") == want then
                    return s, base
                end
            end
        end
    end
    local world = MTD.Army.world()
    for i = 1, #(world.survivors or {}) do
        local s = world.survivors[i]
        if s and tostring(s.npcId or "") == want then
            return s, nil
        end
    end
    return nil, nil
end

function MTD.Army.onNpcDeserted(rec)
    if not rec or not rec.id then return end
    local soldier, base = MTD.Army.findByNpc(rec.id)
    if not soldier or not base then return end
    if soldier.state ~= "soldier" and soldier.state ~= "training" then return end
    soldier.wasSoldier = true
    soldier.state = "survivor"
    soldier.mood = "fleeing"
    soldier.chased = true
    soldier.baseId = nil
    soldier.squadId = nil
    soldier.stress = rec.stress or soldier.stress or 0
    if rec.x then soldier.x = rec.x end
    if rec.y then soldier.y = rec.y end
    if rec.z then soldier.z = rec.z end
    if rec.keptGear == false then
        soldier.weapon = nil
        soldier.ammo = 0
    end
    if MTD.Army._rememberLoss then
        MTD.Army._rememberLoss(base, soldier, rec.keptGear and "desert_gear" or "desert")
    end
    if MTD.Army._detach then MTD.Army._detach(base, soldier) end
    local world = MTD.Army.world()
    world.survivors[#world.survivors + 1] = soldier
    if MTD.NPC and MTD.NPC.setMeta then
        MTD.NPC.setMeta(rec.id, { baseId = nil, squadId = nil, duty = nil, sector = nil })
    end
end

function MTD.Army.onNpcDown(rec, mode)
    if not rec or not rec.id then return end
    local soldier, base = MTD.Army.findByNpc(rec.id)
    if not soldier then return end
    if soldier.state == "dead" or soldier.state == "zombie" then return end
    if rec.x then soldier.x = rec.x end
    if rec.y then soldier.y = rec.y end
    if rec.z then soldier.z = rec.z end
    if rec.infected ~= nil then soldier.infected = rec.infected and true or false end
    soldier._fromNpc = true
    MTD.Army.killPerson(base, soldier, mode == "turn" and "turned" or "dead")
    soldier._fromNpc = nil
end

function MTD.Army.onBaseAbandoned(base)
    if not base then return end
    base.abandoned = true
    local army = base.army
    if not army then return end
    for i = 1, #(army.squads or {}) do
        local q = army.squads[i]
        local hx, hy, hz = MTD.Army.garrisonPoint(base, q.homeSector or q.sector)
        q.order = {
            kind = "recall", phase = "back",
            tx = hx, ty = hy, tz = hz,
            homeX = hx, homeY = hy, homeZ = hz,
            untilH = MTD.worldAgeHours(),
        }
        local people = {}
        for m = 1, #(q.memberIds or {}) do
            local s = MTD.Army.findSoldier(base, q.memberIds[m])
            if s then people[#people + 1] = s end
        end
        for p = 1, #people do
            if MTD.ArmyNPC then MTD.ArmyNPC.garrison(people[p], hx, hy, hz, q.homeSector or q.sector) end
        end
    end
end

function MTD.Army.recruitNpc(npcId)
    local soldier = MTD.Army.findByNpc(npcId)
    if not soldier or soldier.state ~= "survivor" then return false end
    local player = nil
    if MTD.NPCBody and MTD.NPCBody.nearestPlayer then
        player = MTD.NPCBody.nearestPlayer(soldier.x or 0, soldier.y or 0, soldier.z or 0)
    end
    if not player then
        local players = MTD.Army.players()
        player = players[1]
    end
    if not player then return false end
    local px, py = player:getX(), player:getY()
    local best, bestD = nil, nil
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        if not MTD.Army.isGrey(base) and MTD.Army.allow(player, base, "train") then
            local d = MTD.dist2(px, py, base.x or 0, base.y or 0)
            if not bestD or d < bestD then
                best, bestD = base, d
            end
        end
    end
    if not best or not MTD.ArmySurvivors or not MTD.ArmySurvivors.recruit then return false end
    local ok = MTD.ArmySurvivors.recruit(player, best, soldier.groupId or soldier.id)
    return ok and true or false
end

local function detach(base, soldier)
    local army = base and base.army
    if not army or not soldier then return end
    local squad = MTD.Army.findSquad(base, soldier.squadId)
    if squad and squad.memberIds then
        local keep = {}
        for i = 1, #squad.memberIds do
            if squad.memberIds[i] ~= soldier.id then keep[#keep + 1] = squad.memberIds[i] end
        end
        squad.memberIds = keep
        if soldier.state == "dead" or soldier.state == "zombie" then
            squad.casualties = (squad.casualties or 0) + 1
        end
    end
    soldier.squadId = nil
    local keep = {}
    for i = 1, #army.soldiers do
        if army.soldiers[i].id ~= soldier.id then keep[#keep + 1] = army.soldiers[i] end
    end
    army.soldiers = keep
    local train = {}
    for i = 1, #army.training do
        if army.training[i].soldierId ~= soldier.id then train[#train + 1] = army.training[i] end
    end
    army.training = train
end

local function rememberLoss(base, soldier, cause)
    if not base or not base.army then return end
    local army = base.army
    table.insert(army.losses, 1, {
        name = soldier.name,
        cause = cause,
        infected = soldier.infected and true or false,
        weapon = soldier.weapon,
        hours = MTD.worldAgeHours(),
    })
    while #army.losses > 12 do table.remove(army.losses) end
end
MTD.Army._detach = detach
MTD.Army._rememberLoss = rememberLoss

function MTD.Army.stressAllies(base, soldier, amount)
    amount = amount or MTD.Army.Config.stress.gain.allyDown
    local function bump(other)
        if other and other.id ~= soldier.id and other.state ~= "dead" and other.state ~= "zombie" then
            local related = (soldier.squadId and other.squadId == soldier.squadId) or (soldier.groupId and other.groupId == soldier.groupId)
            if related then
                other.stress = (other.stress or 0) + amount
                MTD.Army.stressBand(other)
            end
        end
    end
    if base and base.army then
        for i = 1, #base.army.soldiers do bump(base.army.soldiers[i]) end
    end
    local world = MTD.Army.world()
    for i = 1, #world.survivors do bump(world.survivors[i]) end
end

function MTD.Army.queueZombie(base, soldier, armed)
    local row = {
        x = soldier.x, y = soldier.y, z = soldier.z or 0,
        weapon = soldier.weapon, id = soldier.id, armed = armed and true or false,
    }
    if base then
        local army = MTD.Army.ensure(base)
        army.pendingZombies[#army.pendingZombies + 1] = row
        return
    end
    local world = MTD.Army.world()
    world.pendingZombies = world.pendingZombies or {}
    world.pendingZombies[#world.pendingZombies + 1] = row
end

function MTD.Army.killPerson(base, soldier, cause)
    if not soldier or soldier.state == "dead" or soldier.state == "zombie" then return end
    local graduated = soldier.graduated or soldier.state == "soldier"
    if cause == "turned" and graduated then soldier.infected = true end
    -- A living NPC body owns the turn or the corpse. Do not spawn a second zombie here.
    if soldier.npcId and not soldier._fromNpc and MTD.NPC and type(MTD.NPC.kill) == "function" then
        MTD.NPC.kill(soldier.npcId, cause == "turned" and "turn" or "death")
        return
    end
    if soldier._fromNpc then
        soldier.state = (cause == "turned") and "zombie" or "dead"
        rememberLoss(base, soldier, cause)
        if base then detach(base, soldier) end
        local world = MTD.Army.world()
        local keep = {}
        for i = 1, #world.survivors do
            if world.survivors[i].id ~= soldier.id then keep[#keep + 1] = world.survivors[i] end
        end
        world.survivors = keep
        return
    end
    if MTD.ArmyNPC then
        MTD.ArmyNPC.death(soldier, cause)
        MTD.ArmyNPC.remove(soldier)
    end
    local armed = graduated and soldier.infected
    local makeZombie = cause == "turned" or armed
    if makeZombie then
        local spawned = false
        if armed then
            spawned = MTD.ArmyNPC and MTD.ArmyNPC.spawnArmedZombie(soldier)
        else
            spawned = MTD.ArmyNPC and MTD.ArmyNPC.spawnPlainZombie(soldier)
        end
        if not spawned then MTD.Army.queueZombie(base, soldier, armed) end
        soldier.state = "zombie"
    else
        if graduated and soldier.weapon and base and not soldier.infected then
            MTD.ArmySupply.give(base, soldier.weapon, 1)
        end
        soldier.state = "dead"
    end
    rememberLoss(base, soldier, cause)
    MTD.Army.stressAllies(base, soldier)
    if base then detach(base, soldier) end
    local world = MTD.Army.world()
    local keep = {}
    for i = 1, #world.survivors do
        if world.survivors[i].id ~= soldier.id then keep[#keep + 1] = world.survivors[i] end
    end
    world.survivors = keep
end

function MTD.Army.resolveGrab(base, soldier, fromWorld)
    if not soldier or soldier.state == "dead" or soldier.state == "zombie" then return end
    -- Grabbed people with a body fight, turn, or die inside MTD.NPCCombat.
    if soldier.npcId and MTD.NPC then return end
    if MTD.ArmyNPC then MTD.ArmyNPC.attack(soldier, nil) end
    local turn = chance(0.5)
    if fromWorld and not base then
        local data = MTD.getData()
        for _, b in pairs(data.bases or {}) do
            if MTD.dist2(soldier.x or 0, soldier.y or 0, b.x or 0, b.y or 0) <= MTD.Army.radiusOf(b) * MTD.Army.radiusOf(b) then
                base = b
                break
            end
        end
    end
    MTD.Army.killPerson(base, soldier, turn and "turned" or "dead")
end

function MTD.Army.notifyBodyDeath(id, cause)
    if not id then return end
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        local soldier = MTD.Army.findSoldier(base, id)
        if soldier then
            if cause == "infected" then soldier.infected = true end
            MTD.Army.killPerson(base, soldier, cause == "infected" and "dead" or (cause or "dead"))
            return
        end
    end
    local world = MTD.Army.world()
    for i = 1, #world.survivors do
        if world.survivors[i].id == id then
            MTD.Army.killPerson(nil, world.survivors[i], cause == "turned" and "turned" or "dead")
            return
        end
    end
end

function MTD.Army.flushPendingLoot(base)
    local army = base and base.army
    if not army or not army.pendingLoot or #army.pendingLoot == 0 then return end
    local left = {}
    for i = 1, #army.pendingLoot do
        local row = army.pendingLoot[i]
        local got, why = MTD.ArmySupply.give(base, row.fullType, row.n or 1)
        local remain = (row.n or 1) - (got or 0)
        if remain > 0 then
            left[#left + 1] = { fullType = row.fullType, n = remain }
            if why then army.shortage = why end
        end
    end
    army.pendingLoot = left
end

function MTD.Army.flushPendingZombies()
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        local army = base.army
        if army and army.pendingZombies and #army.pendingZombies > 0 then
            local left = {}
            for i = 1, #army.pendingZombies do
                local row = army.pendingZombies[i]
                local fake = { id = row.id, x = row.x, y = row.y, z = row.z, weapon = row.weapon }
                local ok = false
                if row.armed then ok = MTD.ArmyNPC.spawnArmedZombie(fake) else ok = MTD.ArmyNPC.spawnPlainZombie(fake) end
                if not ok then left[#left + 1] = row end
            end
            army.pendingZombies = left
        end
    end
    local world = MTD.Army.world()
    if world.pendingZombies and #world.pendingZombies > 0 then
        local left = {}
        for i = 1, #world.pendingZombies do
            local row = world.pendingZombies[i]
            local fake = { id = row.id, x = row.x, y = row.y, z = row.z, weapon = row.weapon }
            local ok = false
            if row.armed then ok = MTD.ArmyNPC.spawnArmedZombie(fake) else ok = MTD.ArmyNPC.spawnPlainZombie(fake) end
            if not ok then left[#left + 1] = row end
        end
        world.pendingZombies = left
    end
end

local function placeInSquad(base, soldier)
    local army = MTD.Army.ensure(base)
    local size = MTD.Army.Config.squadSize
    local squad = nil
    for i = 1, #army.squads do
        local q = army.squads[i]
        if q.role == soldier.role and #(q.memberIds or {}) < size then
            squad = q
            break
        end
    end
    if squad then
        squad.memberIds[#squad.memberIds + 1] = soldier.id
        soldier.squadId = squad.id
        soldier.homeSector = squad.homeSector
        return true, nil
    end
    local over, n, cap = MTD.Army.capState(base)
    if over or (n + 1 > cap) then
        if army.enforceCap then
            return false, "cap_block"
        end
        army.lastWarning = T("IGUI_MTD_Army_Warn_OverCap", T("IGUI_MTD_Army_Name_" .. army.echelon), tostring(cap), tostring(n + 1))
    end
    local idn = army.nextSquad or 1
    army.nextSquad = idn + 1
    local sector = "N"
    local sectors = { "N", "E", "S", "W", "NE", "SE", "SW", "NW" }
    sector = sectors[((idn - 1) % #sectors) + 1]
    squad = {
        id = "q" .. tostring(idn),
        name = T("IGUI_MTD_Army_SquadName", tostring(idn)),
        role = soldier.role,
        sector = sector,
        homeSector = sector,
        memberIds = { soldier.id },
        casualties = 0,
        order = nil,
    }
    army.squads[#army.squads + 1] = squad
    soldier.squadId = squad.id
    return true, army.lastWarning
end

function MTD.Army.tickTraining(base)
    local army = base.army
    if not army then return end
    local step = 10 / 60
    local left = {}
    for i = 1, #army.training do
        local entry = army.training[i]
        local soldier = MTD.Army.findSoldier(base, entry.soldierId)
        if not soldier or soldier.state ~= "training" then
            -- drop
        else
            local gearOk, weapon, guns, bands = MTD.ArmySupply.hasTrainGear(base, soldier.role)
            if not gearOk then
                entry.paused = "gear"
                entry.weapon = weapon
                entry.guns = guns
                entry.bands = bands
                left[#left + 1] = entry
            else
                entry.paused = nil
                entry.remaining = (entry.remaining or 0) - step
                if entry.remaining > 0 then
                    left[#left + 1] = entry
                else
                    local needNew = true
                    local size = MTD.Army.Config.squadSize
                    for q = 1, #army.squads do
                        local sq = army.squads[q]
                        if sq.role == soldier.role and #(sq.memberIds or {}) < size then
                            needNew = false
                            break
                        end
                    end
                    if needNew and army.enforceCap then
                        local _, n, cap = MTD.Army.capState(base)
                        if n + 1 > cap then
                            entry.paused = "cap"
                            entry.remaining = 0
                            left[#left + 1] = entry
                        end
                    end
                    if entry.paused ~= "cap" then
                        local consumed, usedWeapon = MTD.ArmySupply.consumeTrainGear(base, soldier.role)
                        if not consumed then
                            entry.paused = "gear"
                            entry.remaining = 0
                            left[#left + 1] = entry
                        else
                            soldier.state = "soldier"
                            soldier.graduated = true
                            soldier.wasSoldier = true
                            soldier.weapon = usedWeapon
                            soldier.tool = MTD.Army.kitFor(soldier.role).tool
                            local kit = MTD.Army.kitFor(soldier.role)
                            local got = 0
                            if kit.ammo then
                                got = MTD.ArmySupply.take(base, kit.ammo, 15) or 0
                            end
                            soldier.ammo = got
                            soldier.x = base.x
                            soldier.y = base.y
                            soldier.z = base.z or 0
                            placeInSquad(base, soldier)
                            local squad = MTD.Army.findSquad(base, soldier.squadId)
                            local sector = squad and (squad.homeSector or squad.sector) or "N"
                            if MTD.NPC and soldier.npcId then
                                if MTD.NPC.setRole then MTD.NPC.setRole(soldier.npcId, "soldier") end
                                if MTD.NPC.setMeta then
                                    MTD.NPC.setMeta(soldier.npcId, {
                                        baseId = MTD.Army.stableId(base),
                                        squadId = soldier.squadId,
                                        duty = soldier.role,
                                        sector = sector,
                                    })
                                end
                            end
                            if MTD.ArmyNPC then
                                MTD.ArmyNPC.equip(soldier)
                                local gx, gy, gz = MTD.Army.garrisonPoint(base, sector)
                                MTD.ArmyNPC.garrison(soldier, gx, gy, gz, sector)
                            end
                        end
                    end
                end
            end
        end
    end
    army.training = left
end

local function zombieCount(snapshot, x, y, tiles, z)
    local n = 0
    local r2 = tiles * tiles
    for i = 1, #(snapshot or {}) do
        local e = snapshot[i]
        if e and MTD.dist2(x or 0, y or 0, e.x, e.y) <= r2 then
            n = n + 1
        end
    end
    return n
end

local function applyStress(person, snapshot, base, safePlace)
    local c = MTD.Army.Config.stress
    local multGain = 1
    local multLoss = 1
    if hasTrait(person, "coward") then
        multGain = c.traits.coward.gain
        multLoss = c.traits.coward.loss
    elseif hasTrait(person, "brave") then
        multGain = c.traits.brave.gain
    end
    local gain = 0
    local near = zombieCount(snapshot, person.x, person.y, c.nearTiles)
    local close = zombieCount(snapshot, person.x, person.y, c.closeTiles)
    if close > 0 then gain = gain + c.gain.zombieClose + math.min(3, close - 1)
    elseif near > 0 then gain = gain + c.gain.zombieNear + math.min(4, near - 1) end
    if person.chased or person.mood == "fleeing" or zombieCount(snapshot, person.x, person.y, c.chaseTiles) > 0 then
        gain = gain + c.gain.chased
    end
    if person.injured then gain = gain + c.gain.injured end
    local outdoor = false
    local cell = getCell and getCell() or nil
    if cell and person.x then
        local sq = cell:getGridSquare(math.floor(person.x), math.floor(person.y), math.floor(person.z or 0))
        if sq and sq.getRoom and not sq:getRoom() then outdoor = true end
    end
    if outdoor and hasTrait(person, "agoraphobic") then
        gain = gain + (c.traits.agoraphobic.outdoor or c.gain.outdoor)
    end
    local loss = 0
    local companion = false
    local pool = {}
    if base and base.army then
        for i = 1, #base.army.soldiers do pool[#pool + 1] = base.army.soldiers[i] end
    end
    local world = MTD.Army.world()
    for i = 1, #world.survivors do pool[#pool + 1] = world.survivors[i] end
    for i = 1, #pool do
        local other = pool[i]
        if other.id ~= person.id then
            local related = (person.groupId and other.groupId == person.groupId) or (person.squadId and other.squadId == person.squadId)
            if related and MTD.dist2(person.x or 0, person.y or 0, other.x or 0, other.y or 0) <= c.companionTiles * c.companionTiles then
                companion = true
                break
            end
        end
    end
    if safePlace and near == 0 then loss = loss + c.loss.safe end
    if person.mood == "hiding" or (safePlace and near == 0 and not person.orderBusy) then
        loss = loss + c.loss.rest
    end
    if companion then loss = loss + c.loss.companion end
    person.stress = (person.stress or 0) + gain * multGain - loss * multLoss
    MTD.Army.stressBand(person)
end

function MTD.Army.tickStress(base, snapshot)
    local army = base.army
    if not army then return end
    local radius = MTD.Army.radiusOf(base)
    for i = 1, #army.soldiers do
        local s = army.soldiers[i]
        if (s.state == "soldier" or s.state == "training") and not s.npcId then
            local inside = MTD.dist2(s.x or base.x, s.y or base.y, base.x, base.y) <= radius * radius
            local squad = MTD.Army.findSquad(base, s.squadId)
            s.orderBusy = squad and squad.order and squad.order.kind ~= "garrison"
            applyStress(s, snapshot, base, inside)
        end
    end
end

function MTD.Army.tickWorldStress(snapshot)
    local world = MTD.Army.world()
    for i = 1, #world.survivors do
        local s = world.survivors[i]
        if s.state == "survivor" and not s.npcId then
            local safe = false
            local data = MTD.getData()
            for _, base in pairs(data.bases or {}) do
                if not base.abandoned and not MTD.Army.isGrey(base) then
                    local r = MTD.Army.radiusOf(base)
                    if MTD.dist2(s.x or 0, s.y or 0, base.x or 0, base.y or 0) <= r * r then
                        safe = true
                        break
                    end
                end
            end
            applyStress(s, snapshot, nil, safe)
        end
    end
end

function MTD.Army.tickDesertion(base, snapshot)
    local army = base.army
    if not army then return end
    local c = MTD.Army.Config.stress
    for i = #army.soldiers, 1, -1 do
        local s = army.soldiers[i]
        if (s.state == "soldier" or s.state == "training") and not s.npcId then
            local band = MTD.Army.stressBand(s)
            local p = 0
            if band == "panic" then p = c.desertPanic elseif band == "high" then p = c.desertHigh end
            if p > 0 and chance(p) then
                MTD.Army.desert(base, s, snapshot)
            end
        end
    end
end

function MTD.Army.desert(base, soldier, snapshot)
    local take = chance(MTD.Army.Config.stress.takeGear)
    if not take and soldier.weapon then
        MTD.ArmySupply.give(base, soldier.weapon, 1)
        soldier.weapon = nil
        soldier.ammo = 0
    end
    soldier.wasSoldier = soldier.graduated or soldier.state == "soldier" or soldier.wasSoldier
    soldier.state = "survivor"
    soldier.mood = "fleeing"
    soldier.chased = true
    soldier.baseId = nil
    local ang = roll(360) * math.pi / 180
    soldier.x = (soldier.x or base.x) + math.cos(ang) * 18
    soldier.y = (soldier.y or base.y) + math.sin(ang) * 18
    rememberLoss(base, soldier, take and "desert_gear" or "desert")
    MTD.Army.stressAllies(base, soldier, 8)
    detach(base, soldier)
    local close = zombieCount(snapshot, soldier.x, soldier.y, 3)
    if close > 0 then
        MTD.Army.resolveGrab(base, soldier, true)
        return
    end
    local world = MTD.Army.world()
    world.survivors[#world.survivors + 1] = soldier
    if MTD.ArmyNPC then MTD.ArmyNPC.create(soldier) end
end

function MTD.Army.interestPoints(tiles)
    local points = {}
    local r2 = tiles * tiles
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        points[#points + 1] = { x = base.x or 0, y = base.y or 0, z = base.z or 0, r2 = r2 }
        local army = base.army
        if army then
            for i = 1, #(army.soldiers or {}) do
                local s = army.soldiers[i]
                points[#points + 1] = { x = s.x or base.x, y = s.y or base.y, z = s.z or base.z or 0, r2 = r2 }
            end
        end
    end
    local world = data.armyWorld
    if world and world.survivors then
        for i = 1, #world.survivors do
            local s = world.survivors[i]
            points[#points + 1] = { x = s.x or 0, y = s.y or 0, z = s.z or 0, r2 = r2 }
        end
    end
    return points
end

function MTD.Army.snapshot(points)
    local list = MTD.getZombieList and MTD.getZombieList() or nil
    if not list or not points or #points == 0 then return {} end
    local out = {}
    local size = list.size and list:size() or 0
    for i = 0, size - 1 do
        local z = list:get(i)
        if MTD.isZombieAlive(z) then
            local zx, zy, zz = z:getX(), z:getY(), z:getZ() or 0
            for p = 1, #points do
                local pt = points[p]
                if zz == (pt.z or zz) and MTD.dist2(zx, zy, pt.x, pt.y) <= pt.r2 then
                    out[#out + 1] = { z = z, x = zx, y = zy }
                    break
                end
            end
            if #out >= 400 then break end
        end
    end
    return out
end

local function memberNames(base)
    local list = base.members or base.memberNames
    local out = {}
    if type(list) ~= "table" then return out end
    for k, v in pairs(list) do
        if type(v) == "string" then out[#out + 1] = v
        elseif v == true and type(k) == "string" then out[#out + 1] = k
        elseif type(v) == "table" and (v.name or v.username) then out[#out + 1] = v.name or v.username end
    end
    table.sort(out)
    return out
end

local function copySoldier(s)
    return {
        id = s.id, name = s.name, role = s.role, profession = s.profession,
        traits = s.traits, stress = math.floor(s.stress or 0),
        band = MTD.Army.stressBand(s), state = s.state, squadId = s.squadId,
        injured = s.injured and true or false, infected = s.infected and true or false,
        health = math.floor(s.health or 0), weapon = s.weapon, tool = s.tool,
        ammo = s.ammo or 0, stats = s.stats, relation = s.relation, mood = s.mood,
    }
end

function MTD.Army.buildStatus(player)
    local data = MTD.getData()
    local name = MTD.playerName(player)
    local selected = MTD.Army._selected[name]
    local px, py = 0, 0
    if player and player.getX then px, py = player:getX(), player:getY() end
    local bases = {}
    local bestId, bestD = nil, nil
    local nowH = MTD.worldAgeHours()
    for key, base in pairs(data.bases or {}) do
        local army = MTD.Army.ensure(base)
        local sid = MTD.Army.stableId(base, key)
        local d = MTD.dist2(px, py, base.x or 0, base.y or 0)
        if not bestD or d < bestD then bestD, bestId = d, sid end
        local over, n, cap = MTD.Army.capState(base)
        local canOrder = MTD.Army.allow(player, base, "order")
        local canManage = MTD.Army.allow(player, base, "manage")
        local supply, crates, unloaded = {}, 0, false
        if MTD.ArmySupply and MTD.ArmySupply.summary then
            supply, crates, unloaded = MTD.ArmySupply.summary(base)
        end
        local squads = {}
        for i = 1, #army.squads do
            local q = army.squads[i]
            local count = 0
            for m = 1, #(q.memberIds or {}) do
                local s = MTD.Army.findSoldier(base, q.memberIds[m])
                if s and (s.state == "soldier" or s.state == "training") then count = count + 1 end
            end
            squads[#squads + 1] = {
                id = q.id, name = q.name, role = q.role,
                sector = q.sector, homeSector = q.homeSector,
                count = count, casualties = q.casualties or 0,
                orderKind = q.order and q.order.kind or nil,
                orderPhase = q.order and q.order.phase or nil,
                driveNote = q.order and q.order.driveNote or nil,
            }
        end
        local soldiers = {}
        for i = 1, #army.soldiers do soldiers[#soldiers + 1] = copySoldier(army.soldiers[i]) end
        local training = {}
        for i = 1, #army.training do
            local e = army.training[i]
            training[#training + 1] = {
                soldierId = e.soldierId, remaining = e.remaining, paused = e.paused, role = e.role,
                guns = e.guns, bands = e.bands,
            }
        end
        local emp = base.anchorKey and data.emplacements[base.anchorKey] or nil
        if base.grey then emp = nil end
        local commander = base.commander or base.owner
        if type(commander) == "table" then commander = commander.name or commander.username end
        local armament = {}
        for i = 1, #MTD.Army.Config.armament do
            local tier = MTD.Army.Config.armament[i]
            armament[#armament + 1] = {
                id = tier.id,
                unlocked = army.unlocked[tier.id] and true or false,
                tech = tier.tech,
                echelon = tier.echelon,
                types = tier.types,
            }
        end
        local function nextCost(list, idx)
            if idx >= #list then return nil, nil end
            return list[idx + 1].id, list[idx + 1].merit
        end
        local nr, nrc = nextCost(MTD.Army.Config.ranks, MTD.Army.rankIndex(army.rank))
        local ne, nec = nextCost(MTD.Army.Config.echelons, MTD.Army.echelonIndex(army.echelon))
        local nt, ntc = nextCost(MTD.Army.Config.techs, MTD.Army.techIndex(army.tech))
        bases[#bases + 1] = {
            id = sid,
            anchorKey = tostring(key),
            name = (base.name and base.name ~= "" and base.name) or (army.name ~= "" and army.name) or sid,
            x = base.x, y = base.y, z = base.z or 0,
            greyed = MTD.Army.isGrey(base),
            abandoned = base.abandoned and true or false,
            anchor = emp ~= nil,
            hordeActive = base.hordeActive and true or false,
            hordeWave = base.hordeWave or 0,
            hoursToHorde = (base.nextHordeAtHours or nowH) - nowH,
            hordeSpawned = base.hordeSpawned or 0,
            hordeTarget = base.hordeTarget or 0,
            attractorOn = base.attractorOn and true or false,
            rank = army.rank, echelon = army.echelon, tech = army.tech,
            merit = army.merit or 0,
            radius = MTD.Army.radiusOf(base),
            radiusFromRecord = type(base.radius) == "number",
            squadCap = cap, squadCount = n, overCap = over and true or false,
            enforceCap = army.enforceCap and true or false,
            canOrder = canOrder and true or false,
            canManage = canManage and true or false,
            commander = commander and tostring(commander) or "",
            members = memberNames(base),
            shortage = army.shortage,
            shortages = army.shortages,
            supply = supply,
            supplyCrates = crates,
            supplyUnloaded = unloaded and true or false,
            pendingLoot = #army.pendingLoot,
            autoLogistics = army.autoLogistics and true or false,
            corpsesCleared = army.corpsesCleared or 0,
            reports = army.reports,
            losses = army.losses,
            training = training,
            squads = squads,
            soldiers = soldiers,
            armament = armament,
            warning = army.lastWarning,
            nextRank = nr, rankCost = nrc,
            nextEchelon = ne, echelonCost = nec,
            nextTech = nt, techCost = ntc,
        }
    end
    table.sort(bases, function(a, b) return tostring(a.name) < tostring(b.name) end)
    if not selected or not MTD.Army.findBase(selected) then selected = bestId end
    local nearby = {}
    if MTD.ArmySurvivors and player then
        nearby = MTD.ArmySurvivors.nearby(player, 30) or {}
    end
    return {
        ok = true,
        reason = "",
        multiplayer = isServer() and true or false,
        selectedId = selected,
        playerName = name,
        nearby = nearby,
        bases = bases,
        canDrive = MTD.ArmyNPC and MTD.ArmyNPC.canDrive() or false,
    }
end

function MTD.Army.reply(player, reason, okFlag, silent)
    local payload = MTD.Army.buildStatus(player)
    payload.ok = okFlag ~= false
    payload.reason = reason or ""
    if isServer() then
        sendServerCommand(player, MTD.MOD_ID, "ArmyStatus", payload)
    elseif MTD.Client and MTD.Client.onArmyStatus then
        MTD.Client.onArmyStatus(payload)
    end
    if not silent and reason and reason ~= "" and MTD.notifyPlayer then
        MTD.notifyPlayer(player, reason)
    end
end

local function reasonOf(code, ...)
    if code == "no_base" then return T("IGUI_MTD_Army_Err_NoBase") end
    if code == "grey" then return T("IGUI_MTD_Army_Err_Grey") end
    if code == "abandoned" then return T("IGUI_MTD_Army_Err_Abandoned") end
    if code == "not_member" then return T("IGUI_MTD_Army_Err_NotMember") end
    if code == "not_commander" then return T("IGUI_MTD_Army_Err_NotCommander") end
    if code == "no_squad" then return T("IGUI_MTD_Army_Err_NoSquad") end
    if code == "no_crate" then return T("IGUI_MTD_Army_Err_NoCrate") end
    if code == "crate_unloaded" then return T("IGUI_MTD_Army_Err_CrateUnloaded") end
    if code == "no_item" then return T("IGUI_MTD_Army_Err_NoItem") end
    if code == "no_group" then return T("IGUI_MTD_Army_Err_NoGroup") end
    if code == "far" then return T("IGUI_MTD_Army_Err_Far") end
    if code == "cap_block" then return T("IGUI_MTD_Army_Err_CapBlock") end
    if code == "no_merit" then return T("IGUI_MTD_Army_Err_NoMerit") end
    if code == "max_rank" then return T("IGUI_MTD_Army_Err_Max") end
    if code == "locked" then return T("IGUI_MTD_Army_Err_Locked") end
    if code == "confirm" then return T("IGUI_MTD_Army_Err_ConfirmDelete") end
    if code == "no_medic" then return T("IGUI_MTD_Army_Err_NoMedic") end
    if code == "no_repair" then return T("IGUI_MTD_Army_Err_NoRepair") end
    if code == "no_cure" then return T("IGUI_MTD_Army_Err_NoCure") end
    return T("IGUI_MTD_Army_Err_Generic", tostring(code or ""))
end

local function needBase(player, args, action, allowGrey)
    local id = args.baseId or MTD.Army._selected[MTD.playerName(player)]
    local base, key = MTD.Army.findBase(id)
    if not base and player and player.getX then
        local px, py = player:getX(), player:getY()
        local bestD = nil
        for k, b in pairs(MTD.getData().bases or {}) do
            local d = MTD.dist2(px, py, b.x or 0, b.y or 0)
            if not bestD or d < bestD then
                bestD = d
                base = b
                key = k
            end
        end
    end
    if not base then return nil, nil, "no_base" end
    MTD.Army._selected[MTD.playerName(player)] = MTD.Army.stableId(base, key)
    if MTD.Army.isGrey(base) and not allowGrey then return nil, nil, "grey" end
    if base.abandoned and (action == "order" or action == "train") then
        return nil, nil, "abandoned"
    end
    local ok, why = MTD.Army.allow(player, base, action)
    if not ok then return nil, nil, why end
    MTD.Army.ensure(base)
    return base, key, nil
end

local function cmdRequest(player, args)
    if args.baseId then MTD.Army._selected[MTD.playerName(player)] = tostring(args.baseId) end
    MTD.Army.reply(player, "", true, true)
end

local function cmdOrder(player, args)
    local base, _, err = needBase(player, args, "order", false)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local squad = MTD.Army.findSquad(base, args.squadId)
    if not squad then MTD.Army.reply(player, reasonOf("no_squad"), false) return end
    local kind = tostring(args.kind or "")
    local known = { garrison = true, support = true, recall = true, scout = true, collect = true, medic = true, engineer = true, logistics = true, corpse = true }
    if not known[kind] then MTD.Army.reply(player, reasonOf("generic"), false) return end
    local driveNote = MTD.ArmyOrders.start(base, squad, kind, args, player)
    local msg = T("IGUI_MTD_Army_Ok_Order", T("IGUI_MTD_Army_Ord_" .. kind))
    if driveNote == "walk" then msg = msg .. " " .. T("IGUI_MTD_Army_WalkForage") end
    if base.army.lastWarning then msg = msg .. " " .. base.army.lastWarning end
    MTD.saveTransmit()
    MTD.Army.reply(player, msg, true)
end

local function cmdSector(player, args)
    local base, _, err = needBase(player, args, "order", false)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local squad = MTD.Army.findSquad(base, args.squadId)
    if not squad then MTD.Army.reply(player, reasonOf("no_squad"), false) return end
    local sector = MTD.normalizeSector(args.sector)
    squad.homeSector = sector
    squad.sector = sector
    if squad.order and (squad.order.kind == "garrison" or not squad.order) then
        squad.order = nil
    end
    MTD.saveTransmit()
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Sector", MTD.sectorDisplayName(sector)), true)
end

local function cmdRole(player, args)
    local base, _, err = needBase(player, args, "order", false)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local soldier = MTD.Army.findSoldier(base, args.soldierId)
    if not soldier then MTD.Army.reply(player, reasonOf("no_squad"), false) return end
    local role = tostring(args.role or "combat")
    local okRole = false
    for i = 1, #MTD.Army.Config.roles do
        if MTD.Army.Config.roles[i] == role then okRole = true end
    end
    if not okRole then role = "combat" end
    if soldier.squadId then
        local old = MTD.Army.findSquad(base, soldier.squadId)
        if old and old.memberIds then
            local keep = {}
            for i = 1, #old.memberIds do
                if old.memberIds[i] ~= soldier.id then keep[#keep + 1] = old.memberIds[i] end
            end
            old.memberIds = keep
        end
        soldier.squadId = nil
    end
    soldier.role = role
    if soldier.state == "soldier" then
        local placed, why = placeInSquad(base, soldier)
        if not placed then
            MTD.Army.reply(player, reasonOf(why), false)
            return
        end
    end
    local kit = MTD.Army.kitFor(role)
    soldier.weapon = kit.weapon
    soldier.tool = kit.tool
    if MTD.ArmyNPC then MTD.ArmyNPC.equip(soldier) end
    MTD.saveTransmit()
    local msg = T("IGUI_MTD_Army_Ok_Role", T("IGUI_MTD_Army_Role_" .. role))
    if base.army.lastWarning then msg = msg .. " " .. base.army.lastWarning end
    MTD.Army.reply(player, msg, true)
end

local function cmdCancel(player, args)
    local base, _, err = needBase(player, args, "train", false)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local soldier, idx = MTD.Army.findSoldier(base, args.soldierId)
    if not soldier then MTD.Army.reply(player, reasonOf("no_squad"), false) return end
    soldier.state = "survivor"
    soldier.mood = "watching"
    soldier.baseId = nil
    detach(base, soldier)
    local world = MTD.Army.world()
    world.survivors[#world.survivors + 1] = soldier
    MTD.saveTransmit()
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Cancel"), true)
end

local function cmdSupply(player, args)
    local base, _, err = needBase(player, args, "supply", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local mode = tostring(args.mode or "")
    if mode == "auto" then
        base.army.autoLogistics = not base.army.autoLogistics
        MTD.saveTransmit()
        local key = base.army.autoLogistics and "IGUI_MTD_Army_AutoOn" or "IGUI_MTD_Army_AutoOff"
        MTD.Army.reply(player, T(key), true)
        return
    end
    if mode == "run" then
        local army = base.army
        if MTD.ArmyOrders and MTD.ArmyOrders.runLogistics then
            MTD.Army.flushPendingLoot(base)
            MTD.ArmyOrders.runLogistics(base)
        end
        local msg = T("IGUI_MTD_Army_Ok_Logistics")
        if army.shortages and #army.shortages > 0 then
            local row = army.shortages[1]
            msg = T("IGUI_MTD_Army_Err_Short", row.fullType or "?", tostring(row.need or 0), tostring(row.have or 0))
        elseif army.shortage == "no_crate" or army.shortage == "crate_unloaded" then
            msg = reasonOf(army.shortage)
        end
        MTD.saveTransmit()
        MTD.Army.reply(player, msg, true)
        return
    end
    local fullType = tostring(args.fullType or "")
    local count = tonumber(args.count) or 20
    if count < 1 then count = 1 end
    if count > 200 then count = 200 end
    if fullType == "" then MTD.Army.reply(player, reasonOf("no_item"), false) return end
    local moved, why
    if mode == "withdraw" then
        moved, why = MTD.ArmySupply.moveCrateToPlayer(player, base, fullType, count)
    else
        moved, why = MTD.ArmySupply.movePlayerToCrate(player, base, fullType, count)
    end
    if not moved or moved <= 0 then
        MTD.Army.reply(player, reasonOf(why or "no_item"), false)
        return
    end
    MTD.saveTransmit()
    local key = mode == "withdraw" and "IGUI_MTD_Army_Ok_Withdraw" or "IGUI_MTD_Army_Ok_Deposit"
    MTD.Army.reply(player, T(key, fullType, tostring(moved)), true)
end

local function promote(army, list, field)
    local idx = 1
    for i = 1, #list do
        if list[i].id == army[field] then idx = i end
    end
    if idx >= #list then return false, "max_rank" end
    local cost = list[idx + 1].merit or 0
    if (army.merit or 0) < cost then return false, "no_merit" end
    army.merit = army.merit - cost
    army[field] = list[idx + 1].id
    MTD.Army.refreshUnlocks(army)
    return true, list[idx + 1].id
end

local function cmdPromote(player, args)
    local base, _, err = needBase(player, args, "manage", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local track = tostring(args.track or "rank")
    local army = base.army
    local ok, extra
    if track == "echelon" then ok, extra = promote(army, MTD.Army.Config.echelons, "echelon")
    elseif track == "tech" then ok, extra = promote(army, MTD.Army.Config.techs, "tech")
    else ok, extra = promote(army, MTD.Army.Config.ranks, "rank") end
    if not ok then MTD.Army.reply(player, reasonOf(extra), false) return end
    if track == "echelon" then
        base.echelon = MTD.normalizeEchelon and MTD.normalizeEchelon(army.echelon) or army.echelon
    end
    MTD.saveTransmit()
    if MTD.pushStatusToClients then MTD.pushStatusToClients() end
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Promote", T("IGUI_MTD_Army_Name_" .. tostring(extra))), true)
end

local function cmdCap(player, args)
    local base, _, err = needBase(player, args, "manage", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    base.army.enforceCap = not base.army.enforceCap
    MTD.saveTransmit()
    local key = base.army.enforceCap and "IGUI_MTD_Army_CapOn" or "IGUI_MTD_Army_CapOff"
    MTD.Army.reply(player, T(key), true)
end

local function cmdAbandon(player, args)
    local base, _, err = needBase(player, args, "manage", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    if MTD.Base and MTD.Base.handleCommand then
        MTD.Base.handleCommand("AbandonBase", player, { baseId = base.id, key = base.id })
    else
        MTD.Army.onBaseAbandoned(base)
        MTD.saveTransmit()
    end
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Abandon"), true)
end

local function cmdReactivate(player, args)
    local base, _, err = needBase(player, args, "reactivate", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    if MTD.Base and MTD.Base.handleCommand then
        MTD.Base.handleCommand("ReenableBase", player, { baseId = base.id, key = base.id })
    else
        base.abandoned = false
        MTD.saveTransmit()
    end
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Reactivate"), true)
end

local function cmdRename(player, args)
    local base, _, err = needBase(player, args, "manage", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local name = tostring(args.name or "")
    name = string.gsub(name, "^%s+", "")
    name = string.gsub(name, "%s+$", "")
    if #name > 24 then name = string.sub(name, 1, 24) end
    base.army.name = name
    base.name = name
    MTD.saveTransmit()
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Rename", name ~= "" and name or MTD.Army.stableId(base)), true)
end

local function cmdDelete(player, args)
    local base, key, err = needBase(player, args, "manage", true)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    if args.confirm ~= true and args.confirm ~= "true" then
        local army = base.army
        MTD.Army.reply(player, T("IGUI_MTD_Army_Err_ConfirmDelete", tostring(#army.soldiers), tostring(#army.training), tostring(#(army.pendingLoot or {}))), false)
        return
    end
    local army = base.army
    for i = 1, #(army.soldiers or {}) do
        if MTD.ArmyNPC then MTD.ArmyNPC.remove(army.soldiers[i]) end
    end
    local handled = false
    if MTD.Base and MTD.Base.handleCommand then
        handled = MTD.Base.handleCommand("DeleteBase", player, { baseId = base.id, key = base.id, confirm = true }) and true or false
    end
    if not handled then
        local data = MTD.getData()
        local sid = MTD.Army.stableId(base, key)
        for _, emp in pairs(data.emplacements or {}) do
            if emp.baseId == base.id or emp.baseId == key or tostring(emp.baseId) == sid then
                emp.baseId = nil
            end
        end
        data.bases[base.id or key] = nil
    end
    MTD.Army._selected[MTD.playerName(player)] = nil
    MTD.saveTransmit()
    MTD.Army.reply(player, T("IGUI_MTD_Army_Ok_Delete"), true)
end

local function cmdRecruit(player, args)
    local base, _, err = needBase(player, args, "train", false)
    if not base then MTD.Army.reply(player, reasonOf(err), false) return end
    local ok, extra = MTD.ArmySurvivors.recruit(player, base, args.groupId)
    if not ok then MTD.Army.reply(player, reasonOf(extra), false) return end
    MTD.saveTransmit()
    local msg = T("IGUI_MTD_Army_Ok_Recruit", tostring(extra))
    if base.army.lastWarning then msg = msg .. " " .. base.army.lastWarning end
    MTD.Army.reply(player, msg, true)
end

local handlers = {
    RequestArmy = cmdRequest,
    ArmyOrder = cmdOrder,
    ArmySetSector = cmdSector,
    ArmySetRole = cmdRole,
    ArmyCancelTrain = cmdCancel,
    ArmySupply = cmdSupply,
    ArmyPromote = cmdPromote,
    ArmyCap = cmdCap,
    ArmyAbandon = cmdAbandon,
    ArmyReactivate = cmdReactivate,
    ArmyRename = cmdRename,
    ArmyDelete = cmdDelete,
    ArmyRecruit = cmdRecruit,
}

function MTD.Army.handleCommand(command, player, args)
    local fn = handlers[command]
    if not fn then return false end
    fn(player, args or {})
    return true
end

function MTD.Army.noteHordeReward(base, reward)
    if not base then return end
    local army = MTD.Army.ensure(base)
    local size = 0
    local mult = 1
    if type(reward) == "table" then
        size = reward.size or 0
        mult = reward.mult or 1
    elseif MTD.hordeRewardSize then
        size = MTD.hordeRewardSize(base)
    end
    army.merit = (army.merit or 0) + math.floor((size or 0) * (mult or 1))
end

function MTD.Army.deployAllowed(player, typeKey, x, y, z)
    local tier = MTD.Army.armamentByType(typeKey)
    if not tier then return true end
    local base = MTD.findBaseNear and MTD.findBaseNear(x, y, z, 80) or nil
    if not base then
        if tier.id == "squad" then return true end
        return false, T("IGUI_MTD_Army_Err_Locked")
    end
    local army = MTD.Army.ensure(base)
    if army.unlocked[tier.id] then return true end
    return false, T("IGUI_MTD_Army_Err_Locked")
end

function MTD.Army.installHooks()
    if MTD._armyHooks then return end
    if not MTD.tickHordeBase or not MTD.deployFromPlayer or not MTD.grantHordeRewards then return end
    MTD._armyHooks = true
    local horde = MTD.tickHordeBase
    MTD.tickHordeBase = function(base)
        if base and base.abandoned then return end
        return horde(base)
    end
    local deploy = MTD.deployFromPlayer
    MTD.deployFromPlayer = function(player, typeKey, x, y, z, north)
        local ok, err = MTD.Army.deployAllowed(player, typeKey, x, y, z)
        if not ok then return false, err end
        return deploy(player, typeKey, x, y, z, north)
    end
    local grant = MTD.grantHordeRewards
    MTD.grantHordeRewards = function(base)
        local reward = grant(base)
        MTD.Army.noteHordeReward(base, reward)
        return reward
    end
end

local lastFast = 0

local function onFast()
    if not MTD.getData then return end
    MTD.Army.installHooks()
    local now = MTD.nowMs()
    local wait = (MTD.Army.Config and MTD.Army.Config.combat and MTD.Army.Config.combat.tickMs) or 2000
    if now - lastFast < wait then return end
    lastFast = now
    local points = MTD.Army.interestPoints(24)
    if #points == 0 then return end
    local snap = MTD.Army.snapshot(points)
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        if base.army and MTD.ArmyOrders and MTD.ArmyOrders.tickCombat then
            MTD.ArmyOrders.tickCombat(base, snap)
        end
    end
    if MTD.ArmySurvivors and MTD.ArmySurvivors.tickTalk then
        MTD.ArmySurvivors.tickTalk(snap)
    end
    MTD.Army.flushPendingZombies()
end

local function onTen()
    if not MTD.getData or not MTD.Army.Config then return end
    local points = MTD.Army.interestPoints(30)
    local snap = MTD.Army.snapshot(points)
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        MTD.Army.ensure(base)
        if MTD.ArmyNPC and MTD.ArmyNPC.syncPeople then
            MTD.ArmyNPC.syncPeople(base)
        end
        MTD.Army.tickTraining(base)
        MTD.Army.tickStress(base, snap)
        MTD.Army.tickDesertion(base, snap)
        if MTD.ArmyOrders and MTD.ArmyOrders.tickSlow then
            MTD.ArmyOrders.tickSlow(base, snap)
        end
        MTD.Army.flushPendingLoot(base)
    end
    MTD.Army.tickWorldStress(snap)
    if MTD.ArmySurvivors and MTD.ArmySurvivors.trySpawn then
        local players = MTD.Army.players()
        for i = 1, #players do
            MTD.ArmySurvivors.trySpawn(players[i])
        end
    end
    MTD.Army.pushAll()
end

function MTD.Army.pushAll()
    local players = MTD.Army.players()
    for i = 1, #players do
        MTD.Army.reply(players[i], "", true, true)
    end
end

Events.OnTick.Add(onFast)
Events.EveryTenMinutes.Add(onTen)

print("[MilitaryTowerDefense] MTD_Army loaded")
