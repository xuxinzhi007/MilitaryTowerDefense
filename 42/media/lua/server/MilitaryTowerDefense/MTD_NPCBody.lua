-- MilitaryTowerDefense NPC body.
-- Carrier: stock IsoPlayer.new(cell, desc, x, y, z, false) + setNpc(true).
-- The boolean false is the Build 42.22.2 constructor flag that installs the
-- player action group (javap IsoPlayer).<init>(IsoCell,SurvivorDesc,int,int,int,boolean).
-- setNpc(boolean) installs AIComponent; isNpc() is on IsoGameCharacter.
-- playerIndex is forced to 3 (IsoPlayer.players has 4 slots). setLocalPlayer is never called.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt.

if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_NPCConfig"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.NPCBody = MTD.NPCBody or {}
local Body = MTD.NPCBody
local CFG = MTD.NPCConfig

Body.runtime = Body.runtime or {}

local function cfg()
    return MTD.NPCConfig or CFG
end

function Body.runtimeOf(id)
    if not id then return nil end
    local rt = Body.runtime[id]
    if not rt then
        rt = {}
        Body.runtime[id] = rt
    end
    return rt
end

function Body.store()
    if not MTD.getData then return nil end
    local data = MTD.getData()
    if not data.npcs then data.npcs = {} end
    if not data.npcNextId then data.npcNextId = 1 end
    if not data.npcNextGroup then data.npcNextGroup = 1 end
    return data
end

function Body.getRecord(id)
    local data = Body.store()
    if not data or not id then return nil end
    return data.npcs[id]
end

function Body.eachRecord(fn)
    local data = Body.store()
    if not data then return end
    for id, rec in pairs(data.npcs) do
        fn(id, rec)
    end
end

function Body.commit()
    if isServer() and MTD.saveTransmit then
        MTD.saveTransmit()
    end
end

local function setIntField(obj, fieldName, value)
    if not obj or not getNumClassFields or not getClassField then return false end
    local n = getNumClassFields(obj)
    if not n then return false end
    for i = 0, n - 1 do
        local field = getClassField(obj, i)
        if field and field.getName and field:getName() == fieldName and field.setInt then
            field:setInt(obj, value)
            return true
        end
    end
    return false
end

function Body.forcePlayerIndex(actor, value)
    if not actor then return false end
    value = value or cfg().playerIndex or 3
    pcall(function() actor.playerIndex = value end)
    if actor.getPlayerNum and actor:getPlayerNum() == value then return true end
    setIntField(actor, "playerIndex", value)
    if actor.getPlayerNum and actor:getPlayerNum() == value then return true end
    return false
end

function Body.forceServerPlayerIndex(actor)
    setIntField(actor, "serverPlayerIndex", -1)
end

local function perk(name)
    if not Perks then return nil end
    return Perks[name]
end

local function trait(name)
    if not CharacterTrait or not name then return nil end
    return CharacterTrait[name]
end

local function professionEnum(name)
    if not CharacterProfession or not name then return nil end
    return CharacterProfession[name]
end

function Body.professionDef(id)
    local profs = cfg().professions or {}
    return profs[id or "unemployed"] or profs.unemployed
end

function Body.randomPersonality()
    local order = cfg().personalityOrder
    local i = ZombRand(#order) + 1
    return order[i]
end

function Body.randomProfession()
    local order = cfg().professionOrder
    local i = ZombRand(#order) + 1
    return order[i]
end

function Body.makeDesc(female, forename, surname, professionId, personalityId)
    local desc = nil
    if SurvivorFactory and SurvivorFactory.CreateSurvivor then
        if SurvivorFactory.SurvivorType and SurvivorFactory.SurvivorType.Neutral then
            desc = SurvivorFactory.CreateSurvivor(SurvivorFactory.SurvivorType.Neutral, female and true or false)
        end
        if not desc then
            desc = SurvivorFactory.CreateSurvivor()
        end
    end
    if not desc and SurvivorDesc and SurvivorDesc.new then
        desc = SurvivorDesc.new()
    end
    if not desc then return nil end
    if desc.setFemale then desc:setFemale(female and true or false) end
    if (not forename or forename == "") and SurvivorFactory and SurvivorFactory.getRandomForename then
        forename = SurvivorFactory.getRandomForename(female and true or false)
    end
    if (not surname or surname == "") and SurvivorFactory and SurvivorFactory.getRandomSurname then
        surname = SurvivorFactory.getRandomSurname()
    end
    forename = forename or "Alex"
    surname = surname or "Miller"
    if desc.setForename then desc:setForename(forename) end
    if desc.setSurname then desc:setSurname(surname) end
    if desc.setVoicePrefix then
        desc:setVoicePrefix(female and "VoiceFemale" or "VoiceMale")
    end
    local pdef = Body.professionDef(professionId)
    local penum = pdef and professionEnum(pdef.enum) or nil
    if penum and desc.setCharacterProfession then
        desc:setCharacterProfession(penum)
    end
    if penum and CharacterProfessionDefinition and CharacterProfessionDefinition.getCharacterProfessionDefinition and desc.setProfessionSkills then
        local pskills = CharacterProfessionDefinition.getCharacterProfessionDefinition(penum)
        if pskills then desc:setProfessionSkills(pskills) end
    end
    return desc, forename, surname, personalityId
end

function Body.applySkills(actor, skills)
    if not actor or not actor.setPerkLevelDebug or not skills then return end
    for name, level in pairs(skills) do
        local p = perk(name)
        if p then
            actor:setPerkLevelDebug(p, level)
        end
    end
end

function Body.applyPersonality(actor, personalityId)
    if not actor or not actor.getCharacterTraits then return end
    local traitName = (cfg().traits or {})[personalityId]
    local tr = trait(traitName)
    if not tr then return end
    local traits = actor:getCharacterTraits()
    if traits and traits.add then
        traits:add(tr)
    end
end

function Body.giveItem(actor, fullType)
    if not actor or not fullType or not actor.getInventory then return nil end
    local inv = actor:getInventory()
    if not inv or not inv.AddItem then return nil end
    local item = inv:AddItem(fullType)
    return item
end

function Body.equipItem(actor, item)
    if not actor or not item then return false end
    local two = item.isTwoHandWeapon and item:isTwoHandWeapon()
    local ranged = item.isRanged and item:isRanged()
    if item.setCurrentAmmoCount and item.getMaxAmmo and ranged then
        item:setCurrentAmmoCount(item:getMaxAmmo())
    end
    if actor.setPrimaryHandItem then actor:setPrimaryHandItem(item) end
    if actor.setSecondaryHandItem then
        if two or not ranged then
            actor:setSecondaryHandItem(item)
        else
            actor:setSecondaryHandItem(nil)
        end
    end
    return true
end

function Body.equipType(actor, fullType)
    local item = Body.giveItem(actor, fullType)
    if not item then return false end
    local isWeapon = item.isRanged or item.getMaxDamage or (instanceof and instanceof(item, "HandWeapon"))
    if isWeapon then
        Body.equipItem(actor, item)
    end
    return true
end

function Body.listEquipment(actor)
    local out = {}
    if not actor or not actor.getInventory then return out end
    local inv = actor:getInventory()
    if not inv or not inv.getItems then return out end
    local items = inv:getItems()
    if not items or not items.size then return out end
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it and it.getFullType then
            out[#out + 1] = it:getFullType()
        end
    end
    return out
end

function Body.primaryType(actor)
    if not actor or not actor.getPrimaryHandItem then return nil end
    local it = actor:getPrimaryHandItem()
    if it and it.getFullType then return it:getFullType() end
    return nil
end

local function placeOnSquare(actor, x, y, z)
    if not actor then return end
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return end
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq then return end
    if actor.setCurrentSquare then
        actor:setCurrentSquare(sq)
    elseif actor.setCurrent then
        actor:setCurrent(sq)
    end
end

function Body.spawnActor(rec)
    local cell = getCell and getCell() or nil
    if not cell or not IsoPlayer or not IsoPlayer.new then
        return nil, "no_cell"
    end
    local female = rec.female and true or false
    local desc = Body.makeDesc(female, rec.forename, rec.surname, rec.profession, rec.personality)
    if not desc then return nil, "no_desc" end
    local x = math.floor(rec.x or 0)
    local y = math.floor(rec.y or 0)
    local z = math.floor(rec.z or 0)
    local actor = IsoPlayer.new(cell, desc, x, y, z, false)
    if not actor then return nil, "spawn_failed" end
    if actor.setNpc then actor:setNpc(true) end
    local indexed = Body.forcePlayerIndex(actor, cfg().playerIndex or 3)
    Body.forceServerPlayerIndex(actor)
    local oid = (cfg().onlineIdBase or 30000) + (tonumber(string.sub(rec.id or "n1", 2)) or 1)
    if oid > 32700 then oid = 30000 + (oid % 2000) end
    if actor.setOnlineID then actor:setOnlineID(oid) end
    local uname = "MTDnpc_" .. tostring(rec.id)
    if actor.setUsername then actor:setUsername(uname) end
    local full = (rec.forename or "") .. " " .. (rec.surname or "")
    if actor.setDisplayName then actor:setDisplayName(full) end
    if desc.setInstance then desc:setInstance(actor) end
    if actor.isLocalPlayer and actor:isLocalPlayer() then
        rec.carrierFault = "became_local_player"
    end
    if not indexed then
        rec.carrierFault = rec.carrierFault or "player_index"
    end
    Body.applyPersonality(actor, rec.personality)
    local pdef = Body.professionDef(rec.profession)
    local skills = rec.skills or (pdef and pdef.skills) or nil
    Body.applySkills(actor, skills)
    local outfit = rec.outfit or (pdef and pdef.outfit) or nil
    if outfit and actor.dressInNamedOutfit then
        actor:dressInNamedOutfit(outfit)
    end
    local items = rec.equipment
    if not items or #items == 0 then
        items = pdef and pdef.items or nil
    end
    if items then
        for i = 1, #items do
            Body.equipType(actor, items[i])
        end
    end
    if rec.infected and actor.getBodyDamage then
        local bd = actor:getBodyDamage()
        if bd and bd.setInfected then bd:setInfected(true) end
    end
    if actor.getModData then
        local md = actor:getModData()
        md.MTD_NPC = rec.id
    end
    placeOnSquare(actor, x, y, z)
    local rt = Body.runtimeOf(rec.id)
    rt.actor = actor
    rt.onlineId = oid
    rec.alive = true
    return actor
end

function Body.actor(id)
    local rt = Body.runtime[id]
    if rt and rt.actor then
        local actor = rt.actor
        if actor.isDead and actor:isDead() then
            return nil
        end
        return actor
    end
    return nil
end

function Body.forgetActor(id)
    local rt = Body.runtime[id]
    if not rt then return end
    rt.actor = nil
    rt.target = nil
    rt.vehicle = nil
end

function Body.removeActor(id)
    local actor = Body.actor(id)
    if not actor then
        Body.forgetActor(id)
        return
    end
    if actor.getVehicle and actor:getVehicle() and actor:getVehicle().exit then
        actor:getVehicle():exit(actor)
    end
    if actor.removeFromWorld then
        actor:removeFromWorld()
    end
    Body.forgetActor(id)
end

function Body.healthOf(actor)
    if not actor or not actor.getBodyDamage then return 100 end
    local bd = actor:getBodyDamage()
    if bd and bd.getOverallBodyHealth then
        return bd:getOverallBodyHealth() or 100
    end
    if actor.getHealth then return (actor:getHealth() or 1) * 100 end
    return 100
end

function Body.infectedOf(actor, rec)
    if rec and rec.infected then return true end
    if not actor or not actor.getBodyDamage then return false end
    local bd = actor:getBodyDamage()
    if bd and bd.IsInfected and bd:IsInfected() then return true end
    return false
end

function Body.syncPos(id)
    local rec = Body.getRecord(id)
    local actor = Body.actor(id)
    if not rec or not actor then return end
    if actor.getX then rec.x = actor:getX() end
    if actor.getY then rec.y = actor:getY() end
    if actor.getZ then rec.z = actor:getZ() or 0 end
    rec.health = Body.healthOf(actor)
    rec.infected = Body.infectedOf(actor, rec)
    rec.equipment = Body.listEquipment(actor)
    rec.weapon = Body.primaryType(actor)
end

function Body.stressLevel(value)
    local levels = (cfg().stress and cfg().stress.levels) or { 25, 50, 75 }
    value = value or 0
    if value >= (levels[3] or 75) then return "breakdown" end
    if value >= (levels[2] or 50) then return "high" end
    if value >= (levels[1] or 25) then return "mid" end
    return "low"
end

function Body.profile(id)
    local rec = Body.getRecord(id)
    if not rec then return nil end
    Body.syncPos(id)
    local labels = cfg().labels or {}
    local function lab(group, key)
        local g = labels[group]
        local row = g and g[key]
        if not row then return key end
        return row
    end
    return {
        id = rec.id,
        forename = rec.forename,
        surname = rec.surname,
        fullName = (rec.forename or "") .. " " .. (rec.surname or ""),
        female = rec.female and true or false,
        profession = rec.profession,
        professionLabel = lab("profession", rec.profession),
        personality = rec.personality,
        personalityLabel = lab("personality", rec.personality),
        role = rec.role,
        roleLabel = lab("role", rec.role),
        state = rec.state,
        stateLabel = lab("state", rec.state),
        duty = rec.duty,
        dutyLabel = rec.duty and lab("duty", rec.duty) or nil,
        order = rec.order,
        stress = rec.stress or 0,
        stressLevel = Body.stressLevel(rec.stress or 0),
        stressLabel = lab("stress", Body.stressLevel(rec.stress or 0)),
        health = rec.health or 100,
        infected = rec.infected and true or false,
        skills = rec.skills or {},
        equipment = rec.equipment or {},
        weapon = rec.weapon,
        groupId = rec.groupId,
        relation = rec.relation,
        baseId = rec.baseId,
        squadId = rec.squadId,
        sector = rec.sector,
        x = rec.x, y = rec.y, z = rec.z,
        alive = rec.alive and true or false,
        deserted = (rec.desertCount or 0) > 0,
        desertCount = rec.desertCount or 0,
        deadReason = rec.deadReason,
        carrier = "IsoPlayer",
        carrierFault = rec.carrierFault,
        said = rec.said,
        lastScout = rec.lastScout,
    }
end

function Body.allProfiles()
    local out = {}
    Body.eachRecord(function(id)
        local p = Body.profile(id)
        if p then out[#out + 1] = p end
    end)
    return out
end

function Body.allocId()
    local data = Body.store()
    if not data then return nil end
    local n = data.npcNextId or 1
    data.npcNextId = n + 1
    return "n" .. tostring(n)
end

function Body.allocGroup()
    local data = Body.store()
    if not data then return nil end
    local n = data.npcNextGroup or 1
    data.npcNextGroup = n + 1
    return "g" .. tostring(n)
end

function Body.createRecord(opts)
    opts = opts or {}
    local data = Body.store()
    if not data then return nil, "no_data" end
    local id = Body.allocId()
    if not id then return nil, "no_id" end
    local female = opts.female
    if female == nil then female = ZombRand(2) == 0 end
    local profession = opts.profession or Body.randomProfession()
    if not Body.professionDef(profession) then profession = "unemployed" end
    local personality = opts.personality or Body.randomPersonality()
    local forename = opts.forename
    local surname = opts.surname
    if (not forename or forename == "") and SurvivorFactory and SurvivorFactory.getRandomForename then
        forename = SurvivorFactory.getRandomForename(female and true or false)
    end
    if (not surname or surname == "") and SurvivorFactory and SurvivorFactory.getRandomSurname then
        surname = SurvivorFactory.getRandomSurname()
    end
    local pdef = Body.professionDef(profession)
    local skills = {}
    local src = opts.skills or (pdef and pdef.skills) or {}
    for k, v in pairs(src) do skills[k] = v end
    local equipment = {}
    local elist = opts.equipment or (pdef and pdef.items) or {}
    for i = 1, #elist do equipment[i] = elist[i] end
    local rec = {
        id = id,
        x = opts.x or 0,
        y = opts.y or 0,
        z = opts.z or 0,
        female = female and true or false,
        forename = forename or "Alex",
        surname = surname or "Miller",
        profession = profession,
        personality = personality,
        role = opts.role or "survivor",
        state = opts.state or "survive",
        order = opts.order,
        duty = opts.duty,
        stress = opts.stress or 0,
        health = opts.health or 100,
        infected = opts.infected and true or false,
        skills = skills,
        equipment = equipment,
        outfit = opts.outfit or (pdef and pdef.outfit) or nil,
        groupId = opts.groupId,
        relation = opts.relation,
        baseId = opts.baseId,
        squadId = opts.squadId,
        sector = opts.sector,
        alive = true,
        desertCount = 0,
    }
    data.npcs[id] = rec
    local actor, err = Body.spawnActor(rec)
    if not actor then
        data.npcs[id] = nil
        return nil, err or "spawn_failed"
    end
    Body.commit()
    return id
end

function Body.dropHands(actor)
    if not actor or not actor.getCurrentSquare then return end
    local sq = actor:getCurrentSquare()
    if not sq or not sq.AddWorldInventoryItem then return end
    local primary = actor.getPrimaryHandItem and actor:getPrimaryHandItem() or nil
    if primary then
        if actor.setPrimaryHandItem then actor:setPrimaryHandItem(nil) end
        if actor.setSecondaryHandItem then actor:setSecondaryHandItem(nil) end
        sq:AddWorldInventoryItem(primary, 0.4, 0.4, 0)
    end
end

function Body.realPlayers()
    local out = {}
    if getOnlinePlayers then
        local players = getOnlinePlayers()
        if players and players.size then
            for i = 0, players:size() - 1 do
                local p = players:get(i)
                if p then out[#out + 1] = p end
            end
        end
    end
    if #out == 0 and getSpecificPlayer then
        local p = getSpecificPlayer(0)
        if p then out[1] = p end
    end
    local filtered = {}
    for i = 1, #out do
        local p = out[i]
        local npc = false
        if p.getModData then
            local md = p:getModData()
            if md and md.MTD_NPC then npc = true end
        end
        if not npc then filtered[#filtered + 1] = p end
    end
    return filtered
end

function Body.nearestPlayer(x, y, z)
    local best, bestD = nil, nil
    local players = Body.realPlayers()
    for i = 1, #players do
        local p = players[i]
        if not z or (p:getZ() or 0) == z then
            local dx = p:getX() - x
            local dy = p:getY() - y
            local d = dx * dx + dy * dy
            if not bestD or d < bestD then
                best, bestD = p, d
            end
        end
    end
    return best, bestD
end

function Body.restoreAll()
    local data = Body.store()
    if not data then return 0 end
    local n = 0
    for id, rec in pairs(data.npcs) do
        if rec.alive and not Body.actor(id) then
            local actor = Body.spawnActor(rec)
            if actor then n = n + 1 end
        end
    end
    return n
end

print("[MilitaryTowerDefense] MTD_NPCBody loaded")
