if isClient() then return end

-- 士兵的世界身体由另一分支实现，预期接口是 MTD.NPC。
-- 这里集中调用：创建、移除、读资料、移动、跟随、驻守、攻击、执行职务、装备、死亡。
-- 对方函数名不同时，只改这个文件。
-- 身体不存在时，军队逻辑仍用记录里的坐标跑；不调用 Living Fellows 的 Java 桥，也不 require vendor。

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.ArmyNPC = MTD.ArmyNPC or {}

local function npc()
    if MTD.NPC and type(MTD.NPC) == "table" then return MTD.NPC end
    return nil
end

function MTD.ArmyNPC.profile(soldier)
    if not soldier then return nil end
    return {
        id = soldier.id,
        name = soldier.name,
        female = soldier.female and true or false,
        profession = soldier.profession,
        traits = soldier.traits,
        stats = soldier.stats,
        role = soldier.role,
        state = soldier.state,
        weapon = soldier.weapon,
        tool = soldier.tool,
        ammo = soldier.ammo,
        x = soldier.x,
        y = soldier.y,
        z = soldier.z,
        baseId = soldier.baseId,
        squadId = soldier.squadId,
        health = soldier.health,
        injured = soldier.injured and true or false,
        infected = soldier.infected and true or false,
        stress = soldier.stress,
    }
end

local PERSONALITY = {
    coward = "cowardly",
    cowardly = "cowardly",
    brave = "brave",
    numb = "desensitized",
    desensitized = "desensitized",
    agoraphobic = "agoraphobic",
    jumpy = "jumpy",
    steady = "brave",
}

local function npcId(soldier)
    if not soldier then return nil end
    if soldier.npcId and tostring(soldier.npcId) ~= "" then return soldier.npcId end
    return nil
end

local function personalityOf(soldier)
    local traits = soldier and soldier.traits or {}
    for i = 1, #traits do
        local mapped = PERSONALITY[traits[i]]
        if mapped then return mapped end
    end
    return nil
end

local function splitName(name)
    name = tostring(name or "")
    local fore, sur = string.match(name, "^(%S+)%s+(.+)$")
    if fore then return fore, sur end
    if name ~= "" then return name, nil end
    return nil, nil
end

local function call(method, ...)
    local api = npc()
    if not api then return false, nil end
    local fn = api[method]
    if type(fn) ~= "function" then return false, nil end
    return true, fn(...)
end

function MTD.ArmyNPC.hasBody()
    return npc() ~= nil and type(npc().create) == "function"
end

function MTD.ArmyNPC.canDrive()
    local api = npc()
    return api ~= nil and type(api.useTool) == "function"
end

function MTD.ArmyNPC.create(soldier)
    local api = npc()
    if not api or type(api.create) ~= "function" or not soldier then return false end
    if soldier.npcId then return true end
    local fore, sur = splitName(soldier.name)
    local gear = {}
    if soldier.weapon then gear[#gear + 1] = soldier.weapon end
    if soldier.tool and soldier.tool ~= soldier.weapon then gear[#gear + 1] = soldier.tool end
    local id, err = api.create({
        x = soldier.x, y = soldier.y, z = soldier.z or 0,
        female = soldier.female and true or false,
        forename = fore, surname = sur,
        profession = soldier.profession,
        personality = personalityOf(soldier),
        role = "survivor",
        groupId = soldier.groupId,
        relation = soldier.relation,
        equipment = (#gear > 0) and gear or nil,
        stress = soldier.stress,
        infected = soldier.infected and true or false,
        baseId = soldier.baseId,
        squadId = soldier.squadId,
    })
    if not id then
        soldier.bodyError = err
        return false
    end
    soldier.npcId = id
    soldier.bodyRef = id
    return true
end

function MTD.ArmyNPC.remove(soldier)
    local id = npcId(soldier)
    if id then call("remove", id) end
    if soldier then
        soldier.bodyRef = nil
        soldier.npcId = nil
    end
end

function MTD.ArmyNPC.read(soldier)
    local id = npcId(soldier)
    if not id then return false end
    local ok, data = call("read", id)
    if not ok or type(data) ~= "table" then return false end
    if data.x then soldier.x = data.x end
    if data.y then soldier.y = data.y end
    if data.z then soldier.z = data.z end
    if data.health then soldier.health = data.health end
    if data.stress then soldier.stress = data.stress end
    if data.infected ~= nil then soldier.infected = data.infected and true or false end
    if data.health and data.health < 80 then soldier.injured = true end
    soldier._npcOrder = data.order or data.state
    soldier._npcRole = data.role
    if data.alive == false and soldier.state ~= "dead" and soldier.state ~= "zombie" and MTD.Army and MTD.Army.onNpcDown then
        MTD.Army.onNpcDown(data, (data.state == "turned") and "turn" or "death")
    elseif data.role == "survivor" and (soldier.state == "soldier" or soldier.state == "training") and MTD.Army and MTD.Army.onNpcDeserted then
        MTD.Army.onNpcDeserted(data)
    end
    return true
end

function MTD.ArmyNPC.syncPeople(base)
    if not base or not base.army then return end
    for i = 1, #(base.army.soldiers or {}) do
        if base.army.soldiers[i].npcId then MTD.ArmyNPC.read(base.army.soldiers[i]) end
    end
    local world = MTD.Army and MTD.Army.world and MTD.Army.world() or nil
    if not world then return end
    for i = 1, #(world.survivors or {}) do
        if world.survivors[i].npcId then MTD.ArmyNPC.read(world.survivors[i]) end
    end
end

function MTD.ArmyNPC.move(soldier, x, y, z)
    local id = npcId(soldier)
    if not id then return false end
    local ok = call("moveTo", id, x, y, z)
    return ok
end

function MTD.ArmyNPC.follow(soldier, player)
    local id = npcId(soldier)
    if not id then return false end
    return call("follow", id, "player")
end

function MTD.ArmyNPC.garrison(soldier, x, y, z, sector)
    local id = npcId(soldier)
    if not id then return false end
    return call("garrison", id, x, y, z, sector)
end

function MTD.ArmyNPC.attack(soldier, zombie)
    local id = npcId(soldier)
    if not id then return false end
    return call("attack", id, zombie)
end

function MTD.ArmyNPC.duty(soldier, dutyName, target)
    local id = npcId(soldier)
    if not id then return false end
    local map = {
        support = "combat", combat = "combat", scout = "scout",
        collect = "gather", gather = "gather", medic = "medic",
        engineer = "engineer", logistics = "logistics", corpse = "corpse",
        drive = "drive",
    }
    local action = map[dutyName or ""] or dutyName
    local args = {}
    if type(target) == "table" then
        args.x = target.tx or target.x
        args.y = target.ty or target.y
        args.z = target.tz or target.z
        args.dropX = target.homeX or target.dropX
        args.dropY = target.homeY or target.dropY
        args.dropZ = target.homeZ or target.dropZ
    end
    return call("useTool", id, action, args)
end

function MTD.ArmyNPC.equip(soldier)
    local id = npcId(soldier)
    if not id then return false end
    local ok = false
    if soldier.weapon then
        local one = call("equip", id, soldier.weapon)
        ok = one or ok
    end
    if soldier.tool then
        local two = call("equip", id, soldier.tool)
        ok = two or ok
    end
    return ok
end

function MTD.ArmyNPC.drive(soldier, x, y, z)
    local id = npcId(soldier)
    if not id then return false end
    return call("useTool", id, "drive", { x = x, y = y, z = z })
end

function MTD.ArmyNPC.death(soldier, cause)
    local id = npcId(soldier)
    if not id then return false end
    local mode = (cause == "turned" or cause == "turn") and "turn" or "death"
    return call("kill", id, mode)
end

-- 另一分支发现身体死亡时调用。cause：dead / infected / grabbed。
function MTD.ArmyNPC.notifyBodyDeath(id, cause)
    if MTD.Army and MTD.Army.notifyBodyDeath then
        MTD.Army.notifyBodyDeath(id, cause or "dead")
    end
end

local function spawnZombieAt(x, y, z)
    if not addZombiesInOutfit then return nil end
    if not getCell or not getCell() then return nil end
    local sq = getCell():getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if not sq then return nil end
    -- 签名与本模组尸潮相同，来自 42.22.2 的 ISSpawnHordeUI：
    -- addZombiesInOutfit(x,y,z,count,outfit,femaleChance,crawler,isFallOnFront,isFakeDead,knockedDown,isInvulnerable,isSitting,health,...)
    local ok, list = pcall(addZombiesInOutfit, x, y, z or 0, 1, nil, 50, false, false, false, false, false, false, 1.0, false, 0, false, false, false)
    if not ok or not list or not list.size or list:size() < 1 then
        if not ok then
            print("[MilitaryTowerDefense] armed zombie spawn failed: " .. tostring(list))
        end
        return nil
    end
    return list:get(0)
end

function MTD.ArmyNPC.spawnPlainZombie(soldier)
    local z = spawnZombieAt(soldier.x or 0, soldier.y or 0, soldier.z or 0)
    if z and z.getModData then
        local md = z:getModData()
        if md then md.MTD_FromSurvivor = soldier.id end
    end
    return z ~= nil
end

function MTD.ArmyNPC.spawnArmedZombie(soldier)
    local z = spawnZombieAt(soldier.x or 0, soldier.y or 0, soldier.z or 0)
    if not z then return false end
    local fullType = soldier.weapon or "Base.HuntingRifle"
    local inv = z.getInventory and z:getInventory() or nil
    local item = nil
    if inv and inv.AddItem then
        item = inv:AddItem(fullType)
    end
    if item then
        if z.setPrimaryHandItem then z:setPrimaryHandItem(item) end
        if z.setSecondaryHandItem and item.isTwoHandWeapon and item:isTwoHandWeapon() then
            z:setSecondaryHandItem(item)
        end
        -- IsoGameCharacter.setUseHandWeapon(HandWeapon)，javap 核对过。
        if z.setUseHandWeapon and instanceof and instanceof(item, "HandWeapon") then
            z:setUseHandWeapon(item)
        end
    end
    if z.getModData then
        local md = z:getModData()
        if md then
            md.MTD_ArmedSoldier = tostring(soldier.id or "")
            md.MTD_ArmedWeapon = fullType
        end
    end
    return true
end

print("[MilitaryTowerDefense] MTD_ArmyNPCAdapter loaded")
