-- MilitaryTowerDefense NPC public API (MTD.NPC).
-- Server authority. Clients only request profiles and draw snapshot mirrors.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt.

if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"
require "MilitaryTowerDefense/MTD_Persistence"
require "MilitaryTowerDefense/MTD_NPCConfig"
require "MilitaryTowerDefense/MTD_NPCBody"
require "MilitaryTowerDefense/MTD_NPCCombat"
require "MilitaryTowerDefense/MTD_NPCBrain"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

if MTD.NPC and MTD.NPC._booted then return end

local Body = MTD.NPCBody
local Brain = MTD.NPCBrain
local Combat = MTD.NPCCombat

MTD.NPC = MTD.NPC or {}
local NPC = MTD.NPC

local function need(id)
    local rec = Body.getRecord(id)
    if not rec or not rec.alive then return nil end
    return rec
end

local function num(v, fallback)
    if type(v) == "number" then return v end
    return fallback
end

function NPC.carrierInfo()
    return {
        class = "IsoPlayer",
        constructor = "IsoPlayer.new(cell, SurvivorDesc, x, y, z, false)",
        npc = "setNpc(true) installs AIComponent; isNpc() is true afterwards",
        playerIndex = (MTD.NPCConfig and MTD.NPCConfig.playerIndex) or 3,
        onlineIdBase = (MTD.NPCConfig and MTD.NPCConfig.onlineIdBase) or 30000,
        rejects = {
            "IsoSurvivor (BodyDamage, Moodles, XP, emitter are null in Living Fellows' 42.20.4 matrix; not used)",
            "Java bridge / ZombieBuddy / SCNativeCompanion",
            "setLocalPlayer (would occupy a local slot)",
        },
        multiplayer = "Dedicated server simulates the IsoPlayer. Remote clients do not receive stock player packets for it, so MTD_NPCClient draws a snapshot mirror. Single player uses the same body.",
        verified = "javap ProjectZomboid 42.22.2 IsoPlayer, IsoGameCharacter, IsoSurvivor, SurvivorFactory. Not verified inside a running game.",
    }
end

function NPC.create(opts)
    opts = opts or {}
    if opts.x == nil or opts.y == nil then return nil, "need_xy" end
    return Body.createRecord(opts)
end

function NPC.createGroup(opts)
    opts = opts or {}
    if opts.x == nil or opts.y == nil then return nil, "need_xy" end
    local kind = opts.kind or "solo"
    local count = 1
    local female = opts.female
    if kind == "pair" or kind == "sisters" or kind == "brothers" then count = 2 end
    if kind == "family" then
        count = ZombRand(3, 6)
        if count < 3 then count = 3 end
        if count > 5 then count = 5 end
    end
    if kind == "sisters" then female = true end
    if kind == "brothers" then female = false end
    local groupId = Body.allocGroup()
    local surname = opts.surname
    if not surname and SurvivorFactory and SurvivorFactory.getRandomSurname then
        surname = SurvivorFactory.getRandomSurname()
    end
    local ids = {}
    local femaleFirst = nil
    for i = 1, count do
        local thisFemale = female
        if kind == "family" or kind == "pair" then
            if thisFemale == nil then thisFemale = ZombRand(2) == 0 end
            if kind == "family" and i == 2 then thisFemale = not femaleFirst end
        end
        if i == 1 then femaleFirst = thisFemale end
        local relation = "solo"
        if kind == "sisters" then relation = "sister" end
        if kind == "brothers" then relation = "brother" end
        if kind == "pair" then relation = "pair" end
        if kind == "family" then
            if i <= 2 then relation = "parent" else relation = "child" end
        end
        local id, err = Body.createRecord({
            x = (opts.x or 0) + (i - 1),
            y = opts.y,
            z = opts.z or 0,
            female = thisFemale,
            surname = surname,
            groupId = groupId,
            relation = relation,
            role = "survivor",
            profession = opts.profession,
            personality = opts.personality,
        })
        if not id then
            return { ids = ids, groupId = groupId, error = err }
        end
        ids[#ids + 1] = id
    end
    return { ids = ids, groupId = groupId }
end

function NPC.remove(id)
    local rec = Body.getRecord(id)
    if not rec then return false end
    Body.removeActor(id)
    local data = Body.store()
    if data and data.npcs then data.npcs[id] = nil end
    Body.runtime[id] = nil
    Body.commit()
    return true
end

function NPC.read(id)
    return Body.profile(id)
end

function NPC.readAll()
    return Body.allProfiles()
end

function NPC.setMeta(id, meta)
    local rec = need(id)
    if not rec or type(meta) ~= "table" then return false end
    if meta.baseId ~= nil then rec.baseId = meta.baseId end
    if meta.squadId ~= nil then rec.squadId = meta.squadId end
    if meta.duty ~= nil then rec.duty = meta.duty end
    if meta.rank ~= nil then rec.rank = meta.rank end
    if meta.sector ~= nil then rec.sector = meta.sector end
    Body.commit()
    return true
end

function NPC.setRole(id, role)
    local rec = need(id)
    if not rec then return false end
    if role ~= "survivor" and role ~= "recruit" and role ~= "soldier" then return false end
    rec.role = role
    if role == "soldier" then rec.wasSoldier = true end
    if role == "soldier" and not rec.outfit then rec.outfit = "ArmyCamoGreen" end
    local actor = Body.actor(id)
    if role == "soldier" and actor and actor.dressInNamedOutfit then
        actor:dressInNamedOutfit(rec.outfit or "ArmyCamoGreen")
        rec.outfit = rec.outfit or "ArmyCamoGreen"
    end
    Body.commit()
    return true
end

function NPC.moveTo(id, x, y, z)
    local rec = need(id)
    if not rec then return false end
    rec.order = "move"
    rec.destX, rec.destY, rec.destZ = num(x, rec.x), num(y, rec.y), num(z, rec.z or 0)
    rec.state = "move"
    return true
end

function NPC.follow(id, targetId)
    local rec = need(id)
    if not rec then return false end
    rec.order = "follow"
    rec.followId = targetId or "player"
    rec.state = "follow"
    return true
end

function NPC.garrison(id, x, y, z, sector)
    local rec = need(id)
    if not rec then return false end
    rec.order = "garrison"
    rec.homeX, rec.homeY, rec.homeZ = num(x, rec.x), num(y, rec.y), num(z, rec.z or 0)
    rec.sector = MTD.normalizeSector and MTD.normalizeSector(sector or "ALL") or (sector or "ALL")
    rec.state = "garrison"
    if rec.role == "survivor" then rec.role = "soldier" end
    return true
end

function NPC.attack(id, target)
    local rec = need(id)
    if not rec then return false end
    rec.resumeOrder = rec.order
    rec.order = "attack"
    rec.state = "fight"
    local rt = Body.runtimeOf(id)
    rt.target = nil
    if target and target.getX and instanceof(target, "IsoZombie") then
        rt.target = target
        rec.destX, rec.destY, rec.destZ = target:getX(), target:getY(), target:getZ() or 0
    elseif type(target) == "table" then
        rec.destX = num(target.x, rec.x)
        rec.destY = num(target.y, rec.y)
        rec.destZ = num(target.z, rec.z or 0)
    end
    return true
end

local DUTIES = {
    combat = true, scout = true, gather = true, medic = true,
    engineer = true, logistics = true, corpse = true, drive = true,
}

function NPC.useTool(id, action, args)
    local rec = need(id)
    if not rec then return false end
    args = args or {}
    action = action or args.action or "combat"
    if action == "equip" then
        return NPC.equip(id, args.fullType or args.item, args.slot)
    end
    if action == "bandage" then action = "medic" end
    if action == "repair" then action = "engineer" end
    if action == "haul" then action = "logistics" end
    if not DUTIES[action] then return false end
    rec.resumeOrder = rec.order
    rec.duty = action
    rec.dutyArg = {
        x = args.x, y = args.y, z = args.z,
        dropX = args.dropX, dropY = args.dropY, dropZ = args.dropZ,
        key = args.key, targetId = args.targetId,
        limit = args.limit, radius = args.radius,
    }
    rec.dutyPhase = nil
    rec.dutyResult = nil
    rec.drive = nil
    if action == "drive" then
        rec.order = "drive"
        rec.drive = { phase = "seek", x = args.x, y = args.y, z = args.z }
    else
        rec.order = "duty"
    end
    rec.state = "duty"
    return true
end

function NPC.equip(id, fullType)
    local rec = need(id)
    local actor = Body.actor(id)
    if not rec or not actor or not fullType then return false end
    local ok = Body.equipType(actor, fullType)
    if ok then
        rec.equipment = Body.listEquipment(actor)
        rec.weapon = Body.primaryType(actor)
    end
    return ok
end

function NPC.injure(id, amount, infected)
    local ok = Combat.injure(id, amount or 0, infected and true or false)
    return ok
end

function NPC.kill(id, cause)
    local rec = need(id)
    if not rec then return false end
    if cause == "turn" then
        rec.infected = true
        if rec.role ~= "soldier" then
            return Combat.finish(id, "turn", nil)
        end
        return Combat.finish(id, "turn", nil)
    end
    return Combat.finish(id, "death", nil)
end

function NPC.talk(id)
    local rec = Body.getRecord(id)
    if not rec or not rec.alive then return nil end
    local actor = Body.actor(id)
    local line
    if rec.role == "soldier" then
        line = "Already with the unit."
    elseif rec.role == "recruit" then
        line = "I'm with you."
    elseif MTD.Army and MTD.Army.recruitNpc then
        local ok = MTD.Army.recruitNpc(id)
        if ok then
            line = "Alright. I'll come."
        else
            line = "I don't see a firebase."
        end
    else
        line = "Alright. I'll come."
        rec.role = "recruit"
        rec.order = "follow"
        rec.followId = "player"
        rec.state = "follow"
        Body.commit()
    end
    rec.said = line
    if actor and actor.Say then actor:Say(line) end
    local profile = Body.profile(id)
    if profile then profile.said = line end
    return profile
end

function NPC.rest(id)
    local rec = need(id)
    if not rec then return false end
    rec.order = "rest"
    rec.state = "rest"
    return true
end

local lastTick = 0
local lastCommit = 0

local function onTick()
    local now = MTD.nowMs and MTD.nowMs() or 0
    if lastTick == 0 then lastTick = now end
    local dt = now - lastTick
    if dt < 100 then return end
    lastTick = now
    Brain.tick(dt)
    if isServer() and now - lastCommit > 60000 then
        lastCommit = now
        Body.eachRecord(function(id, rec)
            if rec.alive then Body.syncPos(id) end
        end)
        Body.commit()
    end
    if isServer() then
        NPC._snapAcc = (NPC._snapAcc or 0) + dt
        if NPC._snapAcc >= 500 then
            NPC._snapAcc = 0
            NPC.pushSnapshots()
        end
    end
end

function NPC.pushSnapshots()
    if not isServer() or not sendServerCommand then return end
    local list = {}
    Body.eachRecord(function(id, rec)
        if rec.alive then Body.syncPos(id) end
        list[#list + 1] = {
            id = rec.id,
            x = rec.x, y = rec.y, z = rec.z or 0,
            female = rec.female and true or false,
            forename = rec.forename,
            surname = rec.surname,
            outfit = rec.outfit,
            alive = rec.alive and true or false,
            state = rec.state,
            said = rec.said,
        }
    end)
    local players = getOnlinePlayers and getOnlinePlayers() or nil
    if not players or not players.size then return end
    for i = 0, players:size() - 1 do
        sendServerCommand(players:get(i), MTD.MOD_ID, "NpcSnapshot", { list = list })
    end
end

local function onClientCommand(module, command, player, args)
    if module ~= MTD.MOD_ID then return end
    if command ~= "NpcInspect" and command ~= "NpcTalk" then return end
    args = args or {}
    local profile = nil
    if command == "NpcTalk" then
        profile = NPC.talk(args.id)
    else
        profile = NPC.read(args.id)
    end
    if isServer() and player and sendServerCommand then
        sendServerCommand(player, MTD.MOD_ID, "NpcProfile", profile or { missing = true, id = args.id })
    end
end

Events.OnTick.Add(onTick)
Events.OnClientCommand.Add(onClientCommand)
Events.OnInitGlobalModData.Add(function()
    Body.store()
end)
Events.OnGameStart.Add(function()
    Body.restoreAll()
end)
Events.OnSave.Add(function()
    Body.eachRecord(function(id, rec)
        if rec.alive then Body.syncPos(id) end
    end)
end)

NPC._booted = true
print("[MilitaryTowerDefense] MTD_NPCApi loaded")
