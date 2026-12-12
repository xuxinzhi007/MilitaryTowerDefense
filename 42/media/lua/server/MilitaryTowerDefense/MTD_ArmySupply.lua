if isClient() then return end

-- 军需箱由据点分支放在据点范围内。本文件只按据点记录和箱子库存读写。
-- 认得出的箱子：
--   base.supplyCrates / base.army.supplyCrateKeys：格子键 "x_y_z" 或 {x,y,z} / {key=}
--   世界物体 ModData.MTD.supplyCrate = true（或 MTD.armySupply = true）

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.ArmySupply = MTD.ArmySupply or {}

local function itemUnits(it)
    if not it then return 0 end
    if it.getCount then
        local c = it:getCount()
        if type(c) == "number" and c > 0 then return c end
    end
    return 1
end

local function fullTypeOf(it)
    if not it or not it.getFullType then return nil end
    return it:getFullType()
end

function MTD.ArmySupply.squareKey(x, y, z)
    return tostring(math.floor(x)) .. "_" .. tostring(math.floor(y)) .. "_" .. tostring(math.floor(z or 0))
end

local function parseKey(entry)
    if type(entry) == "string" then
        local x, y, z = string.match(entry, "^(-?%d+)_(-?%d+)_(-?%d+)$")
        if x then return tonumber(x), tonumber(y), tonumber(z), entry end
        return nil
    end
    if type(entry) == "table" then
        local x = entry.x or entry[1]
        local y = entry.y or entry[2]
        local z = entry.z or entry[3] or 0
        if entry.key and (x == nil or y == nil) then
            return parseKey(entry.key)
        end
        if x and y then
            return tonumber(x), tonumber(y), tonumber(z or 0), MTD.ArmySupply.squareKey(x, y, z or 0)
        end
    end
    return nil
end

local function objectIsCrate(obj)
    if not obj or not obj.getModData then return false end
    local md = obj:getModData()
    if type(md) ~= "table" then return false end
    local mark = md.MTD
    if type(mark) == "table" and (mark.supplyCrate or mark.armySupply) then return true end
    if md.MTD_SupplyCrate then return true end
    return false
end

local function containerOf(obj)
    if obj and obj.getContainer then
        local c = obj:getContainer()
        if c then return c end
    end
    return nil
end

function MTD.ArmySupply.crates(base)
    local found = {}
    local missing = false
    local cell = getCell and getCell() or nil
    if not cell or not base then return found, true end

    if MTD.Base and type(MTD.Base.listSupply) == "function" then
        local listed = MTD.Base.listSupply(base)
        local rows = listed and listed.crates or {}
        for i = 1, #rows do
            local row = rows[i]
            if row.unloaded then
                missing = true
            else
                local sq = cell:getGridSquare(row.x, row.y, row.z or 0)
                local iso = sq and MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, "SupplyCache") or nil
                local container = iso and iso.getContainer and iso:getContainer() or nil
                if not sq or not container then
                    missing = true
                else
                    found[#found + 1] = { container = container, x = row.x, y = row.y, z = row.z or 0 }
                end
            end
        end
        return found, missing
    end

    local keys = {}
    if type(base.supplyCrates) == "table" then
        for i = 1, #base.supplyCrates do keys[#keys + 1] = base.supplyCrates[i] end
    end
    local army = base.army
    if army and type(army.supplyCrateKeys) == "table" then
        for i = 1, #army.supplyCrateKeys do keys[#keys + 1] = army.supplyCrateKeys[i] end
    end

    local function addObj(obj, x, y, z)
        if not objectIsCrate(obj) then return end
        local container = containerOf(obj)
        if not container then return end
        found[#found + 1] = { container = container, x = x, y = y, z = z }
    end

    if #keys > 0 then
        for i = 1, #keys do
            local x, y, z = parseKey(keys[i])
            if x then
                local sq = cell:getGridSquare(x, y, z)
                if not sq then
                    missing = true
                elseif sq.getObjects then
                    local objs = sq:getObjects()
                    if objs then
                        for j = 0, objs:size() - 1 do
                            addObj(objs:get(j), x, y, z)
                        end
                    end
                end
            end
        end
        return found, missing
    end

    local radius = 40
    if MTD.Army and MTD.Army.radiusOf then
        radius = MTD.Army.radiusOf(base)
    elseif type(base.radius) == "number" then
        radius = base.radius
    end
    local cx = math.floor(base.x or 0)
    local cy = math.floor(base.y or 0)
    local z = math.floor(base.z or 0)
    local step = 1
    if radius > 40 then step = 2 end
    for x = cx - radius, cx + radius, step do
        for y = cy - radius, cy + radius, step do
            local dx = x - cx
            local dy = y - cy
            if dx * dx + dy * dy <= radius * radius then
                local sq = cell:getGridSquare(x, y, z)
                if sq and sq.getObjects then
                    local objs = sq:getObjects()
                    if objs then
                        for j = 0, objs:size() - 1 do
                            addObj(objs:get(j), x, y, z)
                        end
                    end
                end
            end
        end
    end
    return found, false
end

function MTD.ArmySupply.countType(base, fullType)
    local crates = MTD.ArmySupply.crates(base)
    local n = 0
    for i = 1, #crates do
        local inv = crates[i].container
        local items = inv.getItems and inv:getItems() or nil
        if items and items.size then
            for j = 0, items:size() - 1 do
                local it = items:get(j)
                if fullTypeOf(it) == fullType then
                    n = n + itemUnits(it)
                end
            end
        end
    end
    return n, #crates
end

function MTD.ArmySupply.summary(base)
    local crates, unloaded = MTD.ArmySupply.crates(base)
    local totals = {}
    local order = {}
    for i = 1, #crates do
        local items = crates[i].container:getItems()
        if items and items.size then
            for j = 0, items:size() - 1 do
                local it = items:get(j)
                local ft = fullTypeOf(it)
                if ft then
                    if not totals[ft] then
                        totals[ft] = 0
                        order[#order + 1] = ft
                    end
                    totals[ft] = totals[ft] + itemUnits(it)
                end
            end
        end
    end
    local list = {}
    for i = 1, #order do
        local ft = order[i]
        list[#list + 1] = { fullType = ft, count = totals[ft] }
    end
    table.sort(list, function(a, b) return a.fullType < b.fullType end)
    return list, #crates, unloaded
end

local function takeFrom(container, fullType, n)
    local taken = 0
    if not container or n <= 0 then return 0 end
    while taken < n do
        local it = container.getFirstTypeRecurse and container:getFirstTypeRecurse(fullType) or nil
        if not it and container.getFirstType then
            it = container:getFirstType(fullType)
        end
        if not it then break end
        local c = itemUnits(it)
        local need = n - taken
        if c > need and it.setCount then
            it:setCount(c - need)
            taken = n
        else
            container:Remove(it)
            taken = taken + c
        end
    end
    return taken
end

function MTD.ArmySupply.take(base, fullType, n)
    local crates, unloaded = MTD.ArmySupply.crates(base)
    if #crates == 0 then
        return 0, unloaded and "crate_unloaded" or "no_crate"
    end
    local left = n
    for i = 1, #crates do
        if left <= 0 then break end
        local got = takeFrom(crates[i].container, fullType, left)
        left = left - got
    end
    return n - left, nil
end

function MTD.ArmySupply.give(base, fullType, n)
    local crates, unloaded = MTD.ArmySupply.crates(base)
    if #crates == 0 then
        return 0, unloaded and "crate_unloaded" or "no_crate"
    end
    local dest = crates[1].container
    local made = 0
    for _ = 1, n do
        local it = dest:AddItem(fullType)
        if not it then break end
        made = made + itemUnits(it)
    end
    return made, nil
end

function MTD.ArmySupply.movePlayerToCrate(player, base, fullType, n)
    local crates, unloaded = MTD.ArmySupply.crates(base)
    if #crates == 0 then
        return 0, unloaded and "crate_unloaded" or "no_crate"
    end
    local inv = player and player.getInventory and player:getInventory() or nil
    if not inv then return 0, "no_item" end
    local dest = crates[1].container
    local moved = 0
    while moved < n do
        local it = inv.getFirstTypeRecurse and inv:getFirstTypeRecurse(fullType) or nil
        if not it then break end
        local c = itemUnits(it)
        local need = n - moved
        if c > need and it.setCount then
            it:setCount(c - need)
            local neu = dest:AddItem(fullType)
            if neu and neu.setCount then neu:setCount(need) end
            moved = n
        else
            inv:Remove(it)
            dest:AddItem(it)
            moved = moved + c
        end
    end
    if moved <= 0 then return 0, "no_item" end
    return moved, nil
end

function MTD.ArmySupply.moveCrateToPlayer(player, base, fullType, n)
    local crates, unloaded = MTD.ArmySupply.crates(base)
    if #crates == 0 then
        return 0, unloaded and "crate_unloaded" or "no_crate"
    end
    local inv = player and player.getInventory and player:getInventory() or nil
    if not inv then return 0, "no_item" end
    local moved = 0
    for i = 1, #crates do
        if moved >= n then break end
        local src = crates[i].container
        while moved < n do
            local it = src.getFirstTypeRecurse and src:getFirstTypeRecurse(fullType) or nil
            if not it and src.getFirstType then it = src:getFirstType(fullType) end
            if not it then break end
            local c = itemUnits(it)
            local need = n - moved
            if c > need and it.setCount then
                it:setCount(c - need)
                local neu = inv:AddItem(fullType)
                if neu and neu.setCount then neu:setCount(need) end
                moved = n
            else
                src:Remove(it)
                inv:AddItem(it)
                moved = moved + c
            end
        end
    end
    if moved <= 0 then return 0, "no_item" end
    return moved, nil
end

function MTD.ArmySupply.weaponFullType(role)
    local kit = MTD.Army and MTD.Army.kitFor and MTD.Army.kitFor(role) or nil
    return kit and kit.weapon or "Base.HuntingRifle"
end

function MTD.ArmySupply.hasTrainGear(base, role)
    local weapon = MTD.ArmySupply.weaponFullType(role)
    local guns = MTD.ArmySupply.countType(base, weapon)
    if guns < 1 then
        local fallback = { "Base.AssaultRifle", "Base.HuntingRifle", "Base.Pistol" }
        for i = 1, #fallback do
            if MTD.ArmySupply.countType(base, fallback[i]) >= 1 then
                weapon = fallback[i]
                guns = 1
                break
            end
        end
    end
    local bands = MTD.ArmySupply.countType(base, "Base.Bandage")
    return guns >= 1 and bands >= 1, weapon, guns, bands
end

function MTD.ArmySupply.consumeTrainGear(base, role)
    local ok, weapon, guns, bands = MTD.ArmySupply.hasTrainGear(base, role)
    if not ok then
        return false, weapon, guns, bands
    end
    MTD.ArmySupply.take(base, weapon, 1)
    MTD.ArmySupply.take(base, "Base.Bandage", 1)
    return true, weapon, guns, bands
end

print("[MilitaryTowerDefense] MTD_ArmySupply loaded")
