if isClient() then return end

-- 幸存者随机出现、家庭和两人组合、招募对话。招募没有可调条件，对话同意就进训练。

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.ArmySurvivors = MTD.ArmySurvivors or {}

local function cfg()
    return MTD.Army.Config
end

local function roll(n)
    if n <= 1 then return 0 end
    if ZombRand then return ZombRand(n) end
    return math.random(0, n - 1)
end

local function pick(list)
    return list[roll(#list) + 1]
end

local function chance(p)
    local n = math.floor((p or 0) * 1000)
    if n <= 0 then return false end
    return roll(1000) < n
end

local function placeKind(sq)
    if not sq then return nil end
    if sq.getRoom and sq:getRoom() then return "room" end
    local function readZone(zone)
        if not zone then return nil end
        local t = zone.type
        if t == nil and zone.getType then t = zone:getType() end
        return t
    end
    local zt = readZone(sq.getZone and sq:getZone() or nil)
    if zt == "Nav" then return "road" end
    if zt == "TownZone" or zt == "TrailerPark" then return "city" end
    if not getWorld or not getWorld().getMetaGrid then return nil end
    local ok, zones = pcall(function()
        return getWorld():getMetaGrid():getZonesAt(sq:getX(), sq:getY(), sq:getZ())
    end)
    if not ok or not zones or not zones.size then return nil end
    local sawCity = false
    for i = 0, zones:size() - 1 do
        local t = readZone(zones:get(i))
        if t == "Nav" then return "road" end
        if t == "TownZone" or t == "TrailerPark" then sawCity = true end
    end
    if sawCity then return "city" end
    return nil
end

local function insideBase(x, y, z)
    local data = MTD.getData()
    for _, base in pairs(data.bases or {}) do
        if (base.z or 0) == (z or 0) then
            local r = MTD.Army.radiusOf(base)
            if MTD.dist2(x, y, base.x, base.y) <= r * r then return true end
        end
    end
    return false
end

local function makePerson(world, partial)
    local idn = world.nextId or 1
    world.nextId = idn + 1
    local person = partial
    person.id = "n" .. tostring(idn)
    person.state = "survivor"
    person.stress = person.stress or (10 + roll(25))
    person.health = 100
    person.injured = false
    person.infected = false
    person.ammo = 0
    person.graduated = false
    person.wasSoldier = false
    local stats = {
        strength = 3 + roll(6),
        fitness = 3 + roll(6),
        aiming = 1 + roll(5),
        reloading = 1 + roll(4),
        doctor = 0,
        woodwork = 0,
    }
    if person.profession == "doctor" or person.profession == "nurse" then
        stats.doctor = 5 + roll(4)
    elseif person.profession == "carpenter" then
        stats.woodwork = 5 + roll(4)
    elseif person.profession == "veteran" or person.profession == "police" then
        stats.aiming = 5 + roll(4)
        stats.reloading = 4 + roll(4)
    end
    person.stats = stats
    if person.mood == "veteran" then
        stats.aiming = math.max(stats.aiming, 6)
        person.stress = math.max(0, person.stress - 10)
    elseif person.mood == "hiding" then
        person.stress = math.min(70, person.stress + 20)
    elseif person.mood == "fleeing" then
        person.stress = math.min(85, person.stress + 35)
        person.chased = true
    end
    world.survivors[#world.survivors + 1] = person
    if MTD.ArmyNPC then MTD.ArmyNPC.create(person) end
    return person
end

local function roleFor(profession)
    if profession == "doctor" or profession == "nurse" then return "medic" end
    if profession == "carpenter" or profession == "mechanic" then return "engineer" end
    if profession == "ranger" or profession == "veteran" then return "scout" end
    if profession == "unemployed" then return "collect" end
    return "combat"
end

function MTD.ArmySurvivors.trySpawn(player)
    local world = MTD.Army.world()
    local cap = cfg().worldSurvivorCap or 0
    if cap > 0 and #(world.survivors or {}) >= cap then return end
    if not chance(cfg().spawnChance or 0) then return end
    local cell = getCell and getCell() or nil
    if not cell or not player or not player.getX then return end
    local px, py, pz = player:getX(), player:getY(), math.floor(player:getZ() or 0)
    local spot, kind = nil, nil
    local minD = cfg().spawnMinDist or 25
    local maxD = cfg().spawnMaxDist or 70
    if maxD <= minD then maxD = minD + 10 end
    for _ = 1, 12 do
        local ang = roll(360) * math.pi / 180
        local dist = minD + roll(maxD - minD)
        local x = math.floor(px + math.cos(ang) * dist)
        local y = math.floor(py + math.sin(ang) * dist)
        local sq = cell:getGridSquare(x, y, pz)
        local k = placeKind(sq)
        if k and not insideBase(x, y, pz) then
            spot = { x = x, y = y, z = pz }
            kind = k
            break
        end
    end
    if not spot then return end

    local rollGroup = roll(100)
    local relation = "solo"
    local count = 1
    local female = nil
    if rollGroup < 50 then
        relation = "solo"
        count = 1
    elseif rollGroup < 75 then
        count = 2
        if roll(2) == 0 then
            relation = "sisters"
            female = true
        else
            relation = "brothers"
            female = false
        end
    else
        relation = "family"
        count = 3 + roll(3)
    end

    local moods = { "calling", "watching", "hiding", "fleeing", "veteran", "traveling" }
    local mood = pick(moods)
    if kind == "room" and roll(2) == 0 then mood = "hiding" end
    if kind == "road" and roll(3) == 0 then mood = "traveling" end

    local gidn = world.nextGroup or 1
    world.nextGroup = gidn + 1
    local groupId = "g" .. tostring(gidn)
    local surname = pick(cfg().names.male)
    local c = cfg()
    for i = 1, count do
        local isFemale = female
        if isFemale == nil then isFemale = roll(2) == 0 end
        local given = isFemale and pick(c.names.givenF) or pick(c.names.givenM)
        local trait = pick(c.traits)
        local extra = nil
        if roll(3) == 0 then extra = pick(c.traits) end
        local traits = { trait }
        if extra and extra ~= trait then traits[2] = extra end
        local ox = ((i - 1) % 3) - 1
        local oy = math.floor((i - 1) / 3)
        makePerson(world, {
            name = given .. " " .. surname,
            female = isFemale and true or false,
            profession = pick(c.professions),
            traits = traits,
            role = nil,
            groupId = groupId,
            relation = relation,
            mood = mood,
            place = kind,
            x = spot.x + ox,
            y = spot.y + oy,
            z = spot.z,
            weapon = nil,
            tool = nil,
        })
    end
end

function MTD.ArmySurvivors.groupOf(groupId)
    local world = MTD.Army.world()
    local out = {}
    for i = 1, #(world.survivors or {}) do
        local s = world.survivors[i]
        if s.groupId == groupId and s.state == "survivor" then
            out[#out + 1] = s
        end
    end
    return out
end

function MTD.ArmySurvivors.nearby(player, dist)
    local world = MTD.Army.world()
    local groups = {}
    if not player or not player.getX then return groups end
    local px, py, pz = player:getX(), player:getY(), player:getZ() or 0
    local r2 = (dist or cfg().recruitDist) * (dist or cfg().recruitDist)
    local seen = {}
    for i = 1, #(world.survivors or {}) do
        local s = world.survivors[i]
        if s.state == "survivor" and (s.z or 0) == pz and MTD.dist2(px, py, s.x or 0, s.y or 0) <= r2 then
            local gid = s.groupId or s.id
            if not seen[gid] then
                seen[gid] = {
                    groupId = gid,
                    relation = s.relation or "solo",
                    mood = s.mood or "traveling",
                    place = s.place or "road",
                    names = {},
                    x = s.x, y = s.y,
                }
                groups[#groups + 1] = seen[gid]
            end
            local g = seen[gid]
            g.names[#g.names + 1] = s.name
        end
    end
    return groups
end

function MTD.ArmySurvivors.recruit(player, base, groupId)
    local people = MTD.ArmySurvivors.groupOf(groupId)
    if #people == 0 then return false, "no_group" end
    local px, py = player:getX(), player:getY()
    local near = false
    for i = 1, #people do
        if MTD.dist2(px, py, people[i].x or 0, people[i].y or 0) <= cfg().recruitDist * cfg().recruitDist then
            near = true
            break
        end
    end
    if not near then return false, "far" end
    local army = MTD.Army.ensure(base)
    local world = MTD.Army.world()
    local recruited = {}
    for i = 1, #people do
        local s = people[i]
        s.role = s.role or roleFor(s.profession)
        s.baseId = MTD.Army.stableId(base)
        s.state = "training"
        s.mood = nil
        s.chased = false
        local kit = MTD.Army.kitFor(s.role)
        s.weapon = s.weapon or kit.weapon
        s.tool = kit.tool
        s.ammo = 0
        army.soldiers[#army.soldiers + 1] = s
        local hours = s.wasSoldier and cfg().retrainHours or cfg().trainHours
        army.training[#army.training + 1] = {
            soldierId = s.id,
            remaining = hours,
            paused = nil,
            role = s.role,
        }
        recruited[#recruited + 1] = s.id
        if MTD.NPC and s.npcId then
            if MTD.NPC.setRole then MTD.NPC.setRole(s.npcId, "recruit") end
            if MTD.NPC.setMeta then
                MTD.NPC.setMeta(s.npcId, { baseId = s.baseId, squadId = nil, duty = s.role })
            end
            if MTD.NPC.follow then MTD.NPC.follow(s.npcId, "player") end
        end
        if MTD.ArmyNPC then
            MTD.ArmyNPC.equip(s)
            MTD.ArmyNPC.follow(s, player)
        end
    end
    local keep = {}
    for i = 1, #world.survivors do
        local s = world.survivors[i]
        local drop = false
        for r = 1, #recruited do
            if recruited[r] == s.id then drop = true break end
        end
        if not drop then keep[#keep + 1] = s end
    end
    world.survivors = keep
    return true, #recruited
end

local talkAt = {}

function MTD.ArmySurvivors.tickTalk(snapshot)
    local players = MTD.Army.players()
    local now = MTD.nowMs and MTD.nowMs() or 0
    for i = 1, #players do
        local player = players[i]
        local name = MTD.playerName(player)
        local groups = nil
        if now - (talkAt[name] or 0) >= 8000 then
            groups = MTD.ArmySurvivors.nearby(player, cfg().talkDist)
            talkAt[name] = now
        end
        if groups and groups[1] then
            local g = groups[1]
            local payload = {
                groupId = g.groupId,
                names = g.names,
                relation = g.relation,
                mood = g.mood,
                count = #g.names,
            }
            if isServer() then
                sendServerCommand(player, MTD.MOD_ID, "ArmyTalk", payload)
            elseif MTD.Client and MTD.Client.onArmyTalk then
                MTD.Client.onArmyTalk(payload)
            end
        end
    end
    local world = MTD.Army.world()
    for s = #(world.survivors or {}), 1, -1 do
        local person = world.survivors[s]
        if person.state == "survivor" and snapshot then
            for z = 1, #snapshot do
                local e = snapshot[z]
                if MTD.dist2(person.x or 0, person.y or 0, e.x, e.y) <= 2.25 and not person.npcId then
                    MTD.Army.resolveGrab(nil, person, true)
                    break
                end
            end
        end
    end
end

print("[MilitaryTowerDefense] MTD_Survivors loaded")
