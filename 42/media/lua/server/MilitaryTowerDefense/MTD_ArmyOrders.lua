if isClient() then return end

-- 临时命令、驻守、职务和步行外出。
-- 阶段（出发、途中、返回、报告）参考 Living Fellows 的远征状态机，逻辑是 Firebase 自己的。
-- 许可全文：vendor/living-fellows/LICENSE（MIT，Copyright (c) 2026 Living Fellows contributors）。

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.ArmyOrders = MTD.ArmyOrders or {}

local function cfg()
    return MTD.Army.Config
end

local function dist(x1, y1, x2, y2)
    local dx = (x1 or 0) - (x2 or 0)
    local dy = (y1 or 0) - (y2 or 0)
    return math.sqrt(dx * dx + dy * dy)
end

local function members(base, squad)
    local out = {}
    local army = base.army
    if not army or not squad then return out end
    local want = {}
    for i = 1, #(squad.memberIds or {}) do
        want[squad.memberIds[i]] = true
    end
    for i = 1, #(army.soldiers or {}) do
        local s = army.soldiers[i]
        if s and want[s.id] and (s.state == "soldier" or s.state == "training") then
            out[#out + 1] = s
        end
    end
    return out
end

function MTD.ArmyOrders.stepSoldier(soldier, tx, ty, tz, tiles)
    if soldier and soldier.npcId and MTD.ArmyNPC and MTD.ArmyNPC.hasBody() then
        MTD.ArmyNPC.read(soldier)
        local d = dist(soldier.x, soldier.y, tx, ty)
        if d <= 2.5 then return true end
        local moving = soldier._npcOrder
        if moving == "duty" or moving == "drive" or moving == "move" or moving == "attack" then
            return false
        end
        MTD.ArmyNPC.move(soldier, tx, ty, tz or soldier.z or 0)
        return false
    end
    soldier.x = soldier.x or tx
    soldier.y = soldier.y or ty
    soldier.z = tz or soldier.z or 0
    local d = dist(soldier.x, soldier.y, tx, ty)
    if d <= math.max(1, tiles) then
        soldier.x, soldier.y = tx, ty
        if MTD.ArmyNPC then MTD.ArmyNPC.move(soldier, tx, ty, soldier.z) end
        return true
    end
    local scale = tiles / d
    soldier.x = soldier.x + (tx - soldier.x) * scale
    soldier.y = soldier.y + (ty - soldier.y) * scale
    if MTD.ArmyNPC then MTD.ArmyNPC.move(soldier, soldier.x, soldier.y, soldier.z) end
    return false
end

local function groupArrived(people, tx, ty, tiles)
    if #people == 0 then return true end
    local all = true
    for i = 1, #people do
        if not MTD.ArmyOrders.stepSoldier(people[i], tx, ty, people[i].z, tiles) then
            all = false
        end
    end
    return all
end

local function zombiesAround(snapshot, x, y, tiles)
    local n = 0
    local nearest = nil
    local best = nil
    local r2 = tiles * tiles
    for i = 1, #(snapshot or {}) do
        local e = snapshot[i]
        if e and MTD.dist2(x, y, e.x, e.y) <= r2 then
            n = n + 1
            local d = MTD.dist2(x, y, e.x, e.y)
            if not best or d < best then
                best = d
                nearest = e
            end
        end
    end
    return n, nearest
end

local function rollWeight(rows)
    local total = 0
    for i = 1, #rows do total = total + (rows[i].w or 1) end
    if total <= 0 then return nil end
    local roll = 1
    if ZombRand then roll = ZombRand(total) + 1 else roll = math.random(1, total) end
    local acc = 0
    for i = 1, #rows do
        acc = acc + (rows[i].w or 1)
        if roll <= acc then return rows[i] end
    end
    return rows[#rows]
end

local function chance(p)
    local n = math.floor(p * 1000)
    if n <= 0 then return false end
    if ZombRand then return ZombRand(1000) < n end
    return math.random(0, 999) < n
end

local function depositBag(base, bag)
    local left = {}
    local err = nil
    for i = 1, #bag do
        local row = bag[i]
        local got, why = MTD.ArmySupply.give(base, row.fullType, row.n or 1)
        if why and not err then err = why end
        local remain = (row.n or 1) - (got or 0)
        if remain > 0 then
            left[#left + 1] = { fullType = row.fullType, n = remain }
        end
    end
    return left, err
end

local function applyForageLoss(base, squad, people, bag)
    local f = cfg().forage
    local role = squad.role or "collect"
    local injury = f.lossInjury
    local death = f.lossDeath
    if role == "collect" or role == "logistics" then
        injury = injury * 0.7
        death = death * 0.7
    elseif role == "combat" then
        injury = injury * 1.15
    end
    local note = nil
    for i = #people, 1, -1 do
        local s = people[i]
        if chance(death) then
            note = s.name
            MTD.Army.killPerson(base, s, "dead")
        elseif chance(injury) then
            s.injured = true
            s.health = math.max(1, (s.health or 100) - 30)
            note = s.name
        end
    end
    if chance(f.lossDrop) and #bag > 0 then
        local drop = math.max(1, math.floor(#bag / 2))
        while drop > 0 and #bag > 0 do
            table.remove(bag, #bag)
            drop = drop - 1
        end
        note = note or "drop"
    end
    return note
end

local function finishOrder(squad)
    squad.sector = squad.homeSector or squad.sector or "ALL"
    squad.order = nil
end

function MTD.ArmyOrders.start(base, squad, kind, args, player)
    args = args or {}
    local army = MTD.Army.ensure(base)
    local homeX, homeY, homeZ = MTD.Army.garrisonPoint(base, squad.homeSector or squad.sector)
    local tx = tonumber(args.x)
    local ty = tonumber(args.y)
    local tz = tonumber(args.z) or base.z or 0
    if kind == "garrison" or kind == "recall" then
        tx, ty, tz = homeX, homeY, homeZ
    elseif kind == "support" then
        if not tx or not ty then
            if player and player.getX then
                tx, ty, tz = player:getX(), player:getY(), player:getZ() or 0
            end
        end
    elseif kind == "scout" or kind == "collect" then
        local sector = squad.homeSector or squad.sector or "N"
        if sector == "ALL" then sector = "N" end
        local vec = MTD.SECTOR_DIR_VEC[MTD.normalizeSector(sector)]
        local radius = MTD.Army.radiusOf(base)
        local pad = cfg().forage.outboundPad
        if not tx or not ty then
            tx = base.x + vec[1] * (radius + pad)
            ty = base.y + vec[2] * (radius + pad)
        end
    else
        tx = tx or homeX
        ty = ty or homeY
    end
    local driveNote = nil
    if args.drive and kind == "collect" then
        local people = members(base, squad)
        local drove = false
        if MTD.ArmyNPC and MTD.ArmyNPC.canDrive() then
            for i = 1, #people do
                if people[i].npcId and MTD.ArmyNPC.drive(people[i], tx, ty, tz) then
                    drove = true
                end
            end
        end
        driveNote = drove and "drive" or "walk"
    end
    squad.order = {
        kind = kind,
        phase = (kind == "recall" or kind == "garrison") and "back" or "out",
        tx = tx, ty = ty, tz = tz,
        homeX = homeX, homeY = homeY, homeZ = homeZ,
        untilH = MTD.worldAgeHours() + (tonumber(args.hours) or cfg().orderHours),
        bag = {},
        driveNote = driveNote,
        report = nil,
    }
    if kind == "garrison" then
        squad.order = nil
        squad.sector = squad.homeSector or squad.sector
    end
    local people = members(base, squad)
    for i = 1, #people do
        if MTD.ArmyNPC then
            if driveNote == "drive" then
                -- useTool("drive") already owns the trip.
            elseif kind == "garrison" or kind == "recall" then
                MTD.ArmyNPC.garrison(people[i], tx, ty, tz, squad.homeSector or squad.sector)
            else
                MTD.ArmyNPC.duty(people[i], kind, squad.order)
            end
        end
    end
    army.lastOrder = kind
    return driveNote
end

local function actOnArrival(base, squad, people, snapshot)
    local order = squad.order
    if not order then return end
    if order.kind == "scout" and order.phase == "out" then
        local n = zombiesAround(snapshot, order.tx, order.ty, 30)
        order.report = { count = n, x = order.tx, y = order.ty, hours = MTD.worldAgeHours() }
        local army = base.army
        army.reports = army.reports or {}
        table.insert(army.reports, 1, {
            squadId = squad.id,
            count = n,
            sector = squad.homeSector,
            hours = order.report.hours,
        })
        while #army.reports > 8 do table.remove(army.reports) end
        order.phase = "back"
        order.tx, order.ty, order.tz = order.homeX, order.homeY, order.homeZ
        return
    end
    if order.kind == "collect" and order.phase == "out" then
        local row = rollWeight(cfg().forage.loot)
        order.bag = {}
        if row then
            order.bag[1] = { fullType = row.fullType, n = row.n or 1 }
        end
        order.lossNote = applyForageLoss(base, squad, members(base, squad), order.bag)
        order.phase = "back"
        order.tx, order.ty, order.tz = order.homeX, order.homeY, order.homeZ
        return
    end
    if order.phase == "back" or order.kind == "recall" or order.kind == "support" then
        if order.kind == "collect" then
            local left, err = depositBag(base, order.bag or {})
            local army = MTD.Army.ensure(base)
            if #left > 0 then
                army.pendingLoot = army.pendingLoot or {}
                for i = 1, #left do army.pendingLoot[#army.pendingLoot + 1] = left[i] end
                army.shortage = err or "no_crate"
            end
        end
        finishOrder(squad)
        return
    end
    if order.kind == "medic" or order.kind == "engineer" or order.kind == "logistics" or order.kind == "corpse" then
        order.phase = "work"
    end
end

local function doMedic(base, squad)
    local army = base.army
    local patient = nil
    for i = 1, #(army.soldiers or {}) do
        local s = army.soldiers[i]
        if s.injured and (s.state == "soldier" or s.state == "training") then
            patient = s
            break
        end
    end
    if not patient then
        army.shortage = "none_injured"
        finishOrder(squad)
        return
    end
    if patient.infected and not patient.injured then
        army.shortage = "no_cure"
        finishOrder(squad)
        return
    end
    local items = cfg().medicItem
    local used = nil
    for i = 1, #items do
        if MTD.ArmySupply.countType(base, items[i]) > 0 then
            used = items[i]
            break
        end
    end
    if not used then
        army.shortage = "no_medic"
        return
    end
    MTD.ArmySupply.take(base, used, 1)
    patient.injured = false
    patient.health = math.max(patient.health or 0, 80)
    if MTD.ArmyNPC then MTD.ArmyNPC.equip(patient) end
    finishOrder(squad)
end

local function doEngineer(base, squad)
    local worst = nil
    local data = MTD.getData()
    local sid = MTD.Army.stableId(base)
    for _, emp in pairs(data.emplacements or {}) do
        local match = emp.baseId == base.id or emp.baseId == sid or tostring(emp.baseId) == tostring(sid)
        if match and (emp.health or 0) < (emp.maxHealth or 0) then
            if not worst or (emp.health / math.max(1, emp.maxHealth)) < (worst.health / math.max(1, worst.maxHealth)) then
                worst = emp
            end
        end
    end
    if not worst then
        base.army.shortage = "none_damaged"
        finishOrder(squad)
        return
    end
    local heal = nil
    if MTD.ArmySupply.countType(base, cfg().repairKit) > 0 then
        MTD.ArmySupply.take(base, cfg().repairKit, 1)
        heal = cfg().healKit
    else
        local scraps = cfg().repairScrap
        for i = 1, #scraps do
            if MTD.ArmySupply.countType(base, scraps[i]) > 0 then
                MTD.ArmySupply.take(base, scraps[i], 1)
                heal = cfg().healScrap
                break
            end
        end
    end
    if not heal then
        base.army.shortage = "no_repair"
        return
    end
    worst.health = math.min(worst.maxHealth or worst.health, (worst.health or 0) + math.floor((worst.maxHealth or 0) * heal))
    if worst._stopReason == "destroyed" then worst._stopReason = nil end
    if MTD.syncIsoHealth then MTD.syncIsoHealth(worst) end
    finishOrder(squad)
end

local function doLogistics(base, squad)
    local army = base.army
    local notes = {}
    local people = members(base, squad)
    local all = army.soldiers or {}
    for i = 1, #all do
        local s = all[i]
        if s.state == "soldier" then
            local kit = MTD.Army.kitFor(s.role)
            local ammo = kit and kit.ammo or nil
            local have = s.ammo or 0
            local need = cfg().squadAmmoTarget - have
            if ammo and need > 0 then
                local got, why = MTD.ArmySupply.take(base, ammo, need)
                s.ammo = have + (got or 0)
                if (got or 0) < need then
                    notes[#notes + 1] = { fullType = ammo, need = need, have = MTD.ArmySupply.countType(base, ammo) }
                    if why then army.shortage = why end
                end
            end
        end
    end
    local data = MTD.getData()
    local sid = MTD.Army.stableId(base)
    for _, emp in pairs(data.emplacements or {}) do
        local def = MTD.getDef(emp.type)
        local match = emp.baseId == base.id or tostring(emp.baseId) == tostring(sid)
        if match and def and def.ammoType and (emp.ammo or 0) < (emp.maxAmmo or 0) * 0.5 then
            local room = (emp.maxAmmo or 0) - (emp.ammo or 0)
            local want = math.min(room, 20)
            local got = MTD.ArmySupply.take(base, def.ammoType, want)
            emp.ammo = (emp.ammo or 0) + (got or 0)
            if (got or 0) < want then
                notes[#notes + 1] = { fullType = def.ammoType, need = want, have = MTD.ArmySupply.countType(base, def.ammoType), emp = emp.type }
            end
        end
    end
    army.shortages = notes
    if #notes == 0 then army.shortage = nil end
    if MTD.ArmyNPC then
        for i = 1, #people do MTD.ArmyNPC.duty(people[i], "logistics", nil) end
    end
    finishOrder(squad)
end

local function doCorpse(base, squad, people)
    local cell = getCell and getCell() or nil
    if not cell then return end
    local radius = MTD.Army.radiusOf(base)
    local best = nil
    local bestD = nil
    local z = math.floor(base.z or 0)
    local cx = math.floor(base.x or 0)
    local cy = math.floor(base.y or 0)
    for x = cx - radius, cx + radius, 2 do
        for y = cy - radius, cy + radius, 2 do
            local sq = cell:getGridSquare(x, y, z)
            if sq and sq.getDeadBodys then
                local bodies = sq:getDeadBodys()
                if bodies and bodies.size and bodies:size() > 0 then
                    local d = MTD.dist2(base.x, base.y, x, y)
                    if d <= radius * radius and (not bestD or d < bestD) then
                        best = bodies:get(0)
                        bestD = d
                    end
                end
            end
        end
    end
    if not best then
        base.army.shortage = "no_corpse"
        finishOrder(squad)
        return
    end
    local bx = best.getX and best:getX() or cx
    local by = best.getY and best:getY() or cy
    if not groupArrived(people, bx, by, cfg().moveTilesPerTenMin) then
        return
    end
    local container = best.getContainer and best:getContainer() or nil
    if container and container.getItems then
        local items = container:getItems()
        if items and items.size then
            for i = items:size() - 1, 0, -1 do
                local it = items:get(i)
                local ft = it and it.getFullType and it:getFullType() or nil
                if ft then
                    container:Remove(it)
                    local crates = MTD.ArmySupply.crates(base)
                    if #crates > 0 then
                        crates[1].container:AddItem(it)
                    end
                end
            end
        end
    end
    if best.removeFromWorld then best:removeFromWorld() end
    local army = base.army
    army.corpsesCleared = (army.corpsesCleared or 0) + 1
    finishOrder(squad)
end

function MTD.ArmyOrders.tickSlow(base, snapshot)
    local army = base.army
    if not army then return end
    local tiles = cfg().moveTilesPerTenMin
    local nowH = MTD.worldAgeHours()
    for i = 1, #(army.squads or {}) do
        local squad = army.squads[i]
        local people = members(base, squad)
        local order = squad.order
        if not order then
            local gx, gy, gz = MTD.Army.garrisonPoint(base, squad.homeSector or squad.sector)
            groupArrived(people, gx, gy, tiles)
            for p = 1, #people do
                if MTD.ArmyNPC then MTD.ArmyNPC.garrison(people[p], gx, gy, gz, squad.homeSector) end
            end
        else
            if order.kind == "support" and nowH >= (order.untilH or 0) and order.phase ~= "back" then
                order.phase = "back"
                order.tx, order.ty, order.tz = order.homeX, order.homeY, order.homeZ
            end
            if order.kind == "medic" then
                local mx, my = order.tx, order.ty
                if groupArrived(people, mx, my, tiles) then doMedic(base, squad) end
            elseif order.kind == "engineer" then
                if groupArrived(people, order.tx, order.ty, tiles) then doEngineer(base, squad) end
            elseif order.kind == "logistics" then
                if groupArrived(people, order.tx, order.ty, tiles) then doLogistics(base, squad) end
            elseif order.kind == "corpse" then
                doCorpse(base, squad, people)
            else
                if groupArrived(people, order.tx, order.ty, tiles) then
                    actOnArrival(base, squad, people, snapshot)
                end
            end
            local _, nearZ = zombiesAround(snapshot, (people[1] and people[1].x) or base.x, (people[1] and people[1].y) or base.y, 2)
            if nearZ and order and order.kind ~= "garrison" and people[1] and people[1].state == "soldier" and not people[1].npcId then
                if (people[1].ammo or 0) <= 0 then
                    MTD.Army.resolveGrab(base, people[1], false)
                end
            end
        end
    end
    if army.autoLogistics then
        local fake = { id = "auto", role = "logistics", memberIds = {}, homeSector = "ALL", sector = "ALL" }
        doLogistics(base, fake)
    end
end

local function shoot(soldier, entry, base)
    local zombie = entry.z
    if not zombie or not MTD.isZombieAlive(zombie) then return false end
    local c = cfg().combat
    if (soldier.ammo or 0) < c.ammoPerShot then
        soldier.shortage = (MTD.Army.kitFor(soldier.role) or {}).ammo
        return false
    end
    local kitAmmo = MTD.Army.kitFor(soldier.role)
    if kitAmmo and not kitAmmo.ammo then return false end
    soldier.ammo = (soldier.ammo or 0) - c.ammoPerShot
    if MTD.ArmyNPC then MTD.ArmyNPC.attack(soldier, zombie) end
    local health = zombie.getHealth and zombie:getHealth() or 0
    local after = health - c.damage
    if after <= 0 then
        local attacker = getFakeAttacker and getFakeAttacker() or nil
        if zombie.Kill then zombie:Kill(attacker) end
        if not zombie.isDead or not zombie:isDead() then
            if zombie.setHealth then zombie:setHealth(0) end
        end
    else
        zombie:setHealth(after)
        if MTD.reactGunHit then MTD.reactGunHit(zombie, soldier.x or base.x, soldier.y or base.y) end
    end
    return true
end

function MTD.ArmyOrders.tickCombat(base, snapshot)
    local army = base.army
    if not army or base.abandoned or MTD.Army.isGrey(base) then return end
    local shots = 0
    local cap = cfg().combat.maxShots
    local range = cfg().combat.range
    for i = 1, #(army.soldiers or {}) do
        if shots >= cap then break end
        local s = army.soldiers[i]
        if s.state == "soldier" and (s.role == "combat" or s.role == "scout") and not s.npcId then
            local squad = nil
            for q = 1, #(army.squads or {}) do
                if army.squads[q].id == s.squadId then squad = army.squads[q] break end
            end
            local orderKind = squad and squad.order and squad.order.kind or "garrison"
            local fighting = (not squad) or (not squad.order) or orderKind == "garrison" or orderKind == "support" or orderKind == "recall"
            if fighting then
                local sector = squad and (squad.homeSector or squad.sector) or "ALL"
                if squad and squad.order and squad.order.kind == "support" then sector = "ALL" end
                local _, nearest = zombiesAround(snapshot, s.x or base.x, s.y or base.y, range)
                if nearest and (sector == "ALL" or MTD.pointInSector(base.x, base.y, nearest.x, nearest.y, sector)) then
                    if shoot(s, nearest, base) then shots = shots + 1 end
                    local biteD = MTD.dist2(s.x or base.x, s.y or base.y, nearest.x, nearest.y)
                    if biteD <= 2.25 then
                        s.health = (s.health or 100) - cfg().combat.bite
                        s.injured = true
                        if (not s.infected) and chance(cfg().combat.infect) then
                            s.infected = true
                        end
                        if s.health <= 0 then
                            MTD.Army.killPerson(base, s, "dead")
                        end
                    end
                end
            end
        end
    end
end

function MTD.ArmyOrders.runLogistics(base)
    if not base or not base.army then return end
    local fake = { id = "now", role = "logistics", memberIds = {}, homeSector = "ALL", sector = "ALL" }
    doLogistics(base, fake)
end

print("[MilitaryTowerDefense] MTD_ArmyOrders loaded")
