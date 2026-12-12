if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.Base = MTD.Base or {}
local Base = MTD.Base

local ARMY_KEYS = {
    soldiers = true,
    squads = true,
    training = true,
    supplies = true,
    echelon = true,
    ranks = true,
    tech = true,
}

local function copyTable(src)
    local out = {}
    if type(src) ~= "table" then return out end
    for k, v in pairs(src) do
        out[k] = v
    end
    return out
end

local function copyArray(src)
    local out = {}
    if type(src) ~= "table" then return out end
    for i = 1, #src do
        out[i] = src[i]
    end
    return out
end

local function listHas(list, name)
    if type(list) ~= "table" or not name then return false end
    for i = 1, #list do
        if list[i] == name then return true end
    end
    return false
end

local function listAdd(list, name)
    list = list or {}
    if name and not listHas(list, name) then
        list[#list + 1] = name
    end
    return list
end

local function listRemove(list, name)
    local out = {}
    if type(list) ~= "table" then return out end
    for i = 1, #list do
        if list[i] ~= name then
            out[#out + 1] = list[i]
        end
    end
    return out
end

function Base.defaultArmy()
    return {
        soldiers = {},
        squads = {},
        training = {},
        supplies = {},
        echelon = "squad",
        ranks = {},
        tech = {},
    }
end

function Base.ensureArmy(base)
    if not base then return nil end
    if type(base.army) ~= "table" then
        base.army = Base.defaultArmy()
    end
    local army = base.army
    if type(army.soldiers) ~= "table" then army.soldiers = {} end
    if type(army.squads) ~= "table" then army.squads = {} end
    if type(army.training) ~= "table" then army.training = {} end
    if type(army.supplies) ~= "table" then army.supplies = {} end
    if type(army.ranks) ~= "table" then army.ranks = {} end
    if type(army.tech) ~= "table" then army.tech = {} end
    army.echelon = MTD.normalizeEchelon(army.echelon or base.echelon)
    base.echelon = army.echelon
    return army
end

function Base.get(baseId)
    if not baseId then return nil end
    local data = MTD.getData()
    return data.bases[baseId]
end

function Base.readArmy(baseId)
    local base = Base.get(baseId)
    if not base then return nil end
    return Base.ensureArmy(base)
end

-- Shallow write of the reserved army fields. Does not run soldier logic.
function Base.writeArmy(baseId, patch)
    local base = Base.get(baseId)
    if not base or type(patch) ~= "table" then return nil, "missing" end
    local army = Base.ensureArmy(base)
    for k, v in pairs(patch) do
        if ARMY_KEYS[k] then
            if k == "echelon" then
                army.echelon = MTD.normalizeEchelon(v)
                base.echelon = army.echelon
            else
                army[k] = v
            end
        end
    end
    if MTD.saveTransmit then MTD.saveTransmit() end
    return army
end

function Base.radiusOf(base)
    local echo = "squad"
    if base then
        if type(base.army) == "table" and base.army.echelon then
            echo = base.army.echelon
        elseif base.echelon then
            echo = base.echelon
        end
    end
    return MTD.baseRadiusForEchelon(echo)
end

function Base.isCommander(player, base)
    if not player or not base then return false end
    return MTD.playerName(player) == base.commander
end

function Base.isMember(player, base)
    if not player or not base then return false end
    local name = MTD.playerName(player)
    if name == base.commander then return true end
    return listHas(base.members, name)
end

-- Order, train, supply. Outsiders are not members.
function Base.canOperate(player, base)
    return Base.isMember(player, base)
end

-- Abandon, delete, invite, remove, transfer.
function Base.canAdmin(player, base)
    if Base.isCommander(player, base) then return true end
    -- Single player: a base that never recorded a commander still belongs to this player.
    if not isServer() and base and (base.commander == nil or base.commander == "") then
        return true
    end
    return false
end

-- Current rule: anyone may reload or repair. Membership does not gate these.
function Base.canReload(player, base)
    return player ~= nil
end

function Base.canRepair(player, base)
    return player ~= nil
end

function MTD.anchorEmplacement(base)
    if not base then return nil end
    local data = MTD.getData()
    if base.anchorKey then
        return data.emplacements[base.anchorKey]
    end
    if base.id then
        return data.emplacements[base.id]
    end
    return nil
end

local function allocId(data)
    local n = tonumber(data.nextBaseId) or 1
    if n < 1 then n = 1 end
    for _, base in pairs(data.bases) do
        if type(base.id) == "string" then
            local num = string.match(base.id, "^b(%d+)$")
            if num then
                local value = tonumber(num) or 0
                if value >= n then n = value + 1 end
            end
        end
    end
    data.nextBaseId = n + 1
    return "b" .. tostring(n)
end

local function blankHorde(base)
    local sb = MTD.getSandbox and MTD.getSandbox() or {}
    local intervalHours = (sb.HordeIntervalDays or 7) * 24
    local nowH = MTD.worldAgeHours and MTD.worldAgeHours() or 0
    if base.nextHordeAtHours == nil then base.nextHordeAtHours = nowH + intervalHours end
    if base.warningSent == nil then base.warningSent = false end
    if base.hordeActive == nil then base.hordeActive = false end
    if base.hordeWave == nil then base.hordeWave = 0 end
    if base.hordeSpawned == nil then base.hordeSpawned = 0 end
    if base.hordeTarget == nil then base.hordeTarget = 0 end
    if base.earlyTriggered == nil then base.earlyTriggered = false end
    if base.earlyBonus == nil then base.earlyBonus = 1.0 end
    if base.attractorOn == nil then base.attractorOn = false end
end

local function ensureIdentity(base, ownerName)
    blankHorde(base)
    if type(base.members) ~= "table" or base.members[1] == nil and next(base.members) ~= nil then
        -- Older dict form { [name]=true } becomes a list.
        local list = {}
        for k, v in pairs(base.members or {}) do
            if v == true and type(k) == "string" then
                list[#list + 1] = k
            elseif type(v) == "string" then
                list[#list + 1] = v
            end
        end
        base.members = list
    end
    if type(base.members) ~= "table" then base.members = {} end
    if type(base.invites) ~= "table" then base.invites = {} end
    if base.abandoned == nil then base.abandoned = false end
    if base.grey == nil then base.grey = false end
    if base.name == nil then base.name = "" end
    if (base.commander == nil or base.commander == "") and ownerName then
        base.commander = ownerName
    end
    Base.ensureArmy(base)
end

function Base.migrate(data)
    if not data or data.baseSchema == MTD.BASE_SCHEMA then return end
    if MTD._migratingBases then return end
    MTD._migratingBases = true
    data.bases = data.bases or {}
    data.emplacements = data.emplacements or {}

    local entries = {}
    for key, base in pairs(data.bases) do
        if type(base) == "table" then
            entries[#entries + 1] = { key = key, base = base }
        end
    end

    local oldToNew = {}
    for i = 1, #entries do
        local entry = entries[i]
        local base = entry.base
        local oldKey = tostring(entry.key)
        if not MTD.isStableBaseId(base.id) then
            if MTD.isStableBaseId(oldKey) then
                base.id = oldKey
            else
                base.id = allocId(data)
            end
        end
        if base.anchorKey == nil and string.match(oldKey, "^%-?%d+_%-?%d+_%-?%d+$") then
            base.anchorKey = oldKey
        end
        if not MTD.isStableBaseId(base.id) then
            base.id = allocId(data)
        end
        oldToNew[oldKey] = base.id
        if base.anchorKey then oldToNew[base.anchorKey] = base.id end
        local owner = nil
        local anchor = data.emplacements[base.anchorKey or oldKey]
        if anchor then owner = anchor.owner end
        ensureIdentity(base, owner)
        local live = data.emplacements[base.anchorKey or ""]
        if not live then
            base.grey = true
            base.anchorKey = nil
            base.attractorOn = false
            base.attractorBy = nil
        else
            base.grey = false
            base.anchorKey = live.key
            base.x, base.y, base.z = live.x, live.y, live.z
            live.baseId = base.id
            if (base.commander == nil or base.commander == "") and live.owner then
                base.commander = live.owner
            end
        end
    end

    local oldKeys = {}
    for key, _ in pairs(data.bases) do
        oldKeys[#oldKeys + 1] = key
    end
    for i = 1, #oldKeys do
        data.bases[oldKeys[i]] = nil
    end
    for i = 1, #entries do
        local base = entries[i].base
        data.bases[base.id] = base
    end

    for _, emp in pairs(data.emplacements) do
        if emp.baseId and not data.bases[emp.baseId] then
            local mapped = oldToNew[emp.baseId]
            if mapped and data.bases[mapped] then
                emp.baseId = mapped
            end
        end
    end

    data.baseSchema = MTD.BASE_SCHEMA
    data.nextBaseId = data.nextBaseId or 1
    MTD._migratingBases = nil
    print("[MilitaryTowerDefense] base records migrated schema=" .. tostring(MTD.BASE_SCHEMA))
end

local function createAt(emp, ownerName)
    local data = MTD.getData()
    local id = allocId(data)
    local base = {
        id = id,
        x = emp.x,
        y = emp.y,
        z = emp.z,
        anchorKey = emp.key,
        grey = false,
        abandoned = false,
        name = "",
        commander = ownerName or emp.owner or "unknown",
        members = {},
        invites = {},
    }
    blankHorde(base)
    Base.ensureArmy(base)
    data.bases[id] = base
    emp.baseId = id
    return base
end

local function findGreyInRange(x, y, z)
    local data = MTD.getData()
    local best, bestD = nil, nil
    for _, base in pairs(data.bases) do
        if base.grey and (base.z or 0) == (z or 0) then
            local radius = Base.radiusOf(base)
            local d = MTD.dist2(x, y, base.x or 0, base.y or 0)
            if d <= radius * radius and (not bestD or d < bestD) then
                best, bestD = base, d
            end
        end
    end
    return best
end

local function reactivate(base, emp, ownerName)
    base.anchorKey = emp.key
    base.x, base.y, base.z = emp.x, emp.y, emp.z
    base.grey = false
    base.attractorOn = false
    base.attractorBy = nil
    if base.commander == nil or base.commander == "" then
        base.commander = ownerName or emp.owner or "unknown"
    end
    Base.ensureArmy(base)
    emp.baseId = base.id
    return base
end

function Base.ensureForAnchor(emp, ownerName)
    local def = MTD.getDef(emp.type)
    if not def or not def.isBaseAnchor then
        return MTD.findBaseNear(emp.x, emp.y, emp.z)
    end
    local data = MTD.getData()
    if emp.baseId and data.bases[emp.baseId] and data.bases[emp.baseId].anchorKey == emp.key then
        local existing = data.bases[emp.baseId]
        existing.x, existing.y, existing.z = emp.x, emp.y, emp.z
        existing.grey = false
        return existing
    end
    if emp.type == "Terminal" then
        local base = emp.baseId and data.bases[emp.baseId] or nil
        if not base then
            for _, candidate in pairs(data.bases) do
                if candidate.anchorKey == emp.key then
                    base = candidate
                    break
                end
            end
        end
        if base then
            return reactivate(base, emp, ownerName or emp.owner)
        end
        return createAt(emp, ownerName or emp.owner)
    end
    local grey = findGreyInRange(emp.x, emp.y, emp.z)
    if grey then
        return reactivate(grey, emp, ownerName or emp.owner)
    end
    return createAt(emp, ownerName or emp.owner)
end

function MTD.ensureBaseForAnchor(emp)
    return Base.ensureForAnchor(emp, emp and emp.owner or nil)
end

function Base.onAnchorRemoved(emp)
    if not emp then return end
    local def = MTD.getDef(emp.type)
    if not def or not def.isBaseAnchor then return end
    local data = MTD.getData()
    local base = emp.baseId and data.bases[emp.baseId] or nil
    if not base then
        for _, candidate in pairs(data.bases) do
            if candidate.anchorKey == emp.key or candidate.id == emp.key then
                base = candidate
                break
            end
        end
    end
    if not base then return end
    if base.anchorKey and base.anchorKey ~= emp.key and base.id ~= emp.key then
        return
    end
    base.anchorKey = nil
    base.grey = true
    base.attractorOn = false
    base.attractorBy = nil
end

local function containerOfItem(item)
    if not item then return nil end
    if item.getItemContainer then
        local container = item:getItemContainer()
        if container then return container end
    end
    if item.getInventory then
        return item:getInventory()
    end
    return nil
end

local function moveAll(fromContainer, toContainer)
    if not fromContainer or not toContainer or not fromContainer.getItems then return end
    local items = fromContainer:getItems()
    if not items or not items.size then return end
    local held = {}
    for i = 0, items:size() - 1 do
        held[#held + 1] = items:get(i)
    end
    for i = 1, #held do
        local item = held[i]
        if item and fromContainer.Remove then fromContainer:Remove(item) end
        if item and toContainer.AddItem then toContainer:AddItem(item) end
    end
end

function Base.attachSupplyContainer(iso)
    if not iso or not iso.getSquare then return nil end
    local sq = iso:getSquare()
    if iso.setIsContainer then iso:setIsContainer(true) end
    local container = iso.getContainer and iso:getContainer() or nil
    if not container and ItemContainer and ItemContainer.new and sq then
        container = ItemContainer.new("crate", sq, iso)
        if container.setCapacity then container:setCapacity(MTD.SUPPLY_CAPACITY) end
        if iso.setContainer then iso:setContainer(container) end
    end
    if container and container.setCapacity then container:setCapacity(MTD.SUPPLY_CAPACITY) end
    if container and container.setExplored then container:setExplored(true) end
    -- Non-zero code makes the normal left-click path treat the crate as locked.
    -- Members open it from our menu after the server check.
    if iso.setLockedByCode then iso:setLockedByCode(1) end
    if iso.transmitCompleteItemToClients then iso:transmitCompleteItemToClients() end
    return container
end

function Base.takeKitContents(kit)
    local held = {}
    local src = containerOfItem(kit)
    if not src or not src.getItems then return held end
    local items = src:getItems()
    if not items or not items.size then return held end
    for i = items:size() - 1, 0, -1 do
        local item = items:get(i)
        if item then
            src:Remove(item)
            held[#held + 1] = item
        end
    end
    return held
end

function Base.fillSupplyFromHeld(iso, held)
    local container = Base.attachSupplyContainer(iso)
    if not container or not held then return end
    for i = 1, #held do
        if held[i] then container:AddItem(held[i]) end
    end
    if iso.transmitCompleteItemToClients then iso:transmitCompleteItemToClients() end
end

function Base.dropSupplyItem(emp, sq)
    if not sq or not sq.AddWorldInventoryItem then return nil end
    local iso = MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, emp.type) or nil
    local from = iso and iso.getContainer and iso:getContainer() or nil
    local dropped = sq:AddWorldInventoryItem(MTD.SUPPLY_CACHE_ITEM, 0.5, 0.5, 0)
    local dest = containerOfItem(dropped)
    if from and dest then moveAll(from, dest) end
    return dropped
end

function Base.listSupply(base)
    local out = { crates = {}, totals = {} }
    if not base then return out end
    local data = MTD.getData()
    for key, emp in pairs(data.emplacements) do
        if emp.type == "SupplyCache" and emp.baseId == base.id then
            local row = { key = key, x = emp.x, y = emp.y, z = emp.z, unloaded = false, items = {} }
            local sq = getCell and getCell() and getCell():getGridSquare(emp.x, emp.y, emp.z) or nil
            local iso = sq and MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, emp.type) or nil
            local container = iso and iso.getContainer and iso:getContainer() or nil
            if not sq or not container then
                row.unloaded = true
            elseif container.getItems then
                local items = container:getItems()
                if items and items.size then
                    for i = 0, items:size() - 1 do
                        local item = items:get(i)
                        local fullType = item and item.getFullType and item:getFullType() or "?"
                        row.items[#row.items + 1] = fullType
                        out.totals[fullType] = (out.totals[fullType] or 0) + 1
                    end
                end
            end
            out.crates[#out.crates + 1] = row
        end
    end
    return out
end

function Base.canOpenSupply(player, emp)
    if not player or not emp then return false, "missing" end
    local data = MTD.getData()
    local base = emp.baseId and data.bases[emp.baseId] or nil
    if not base then
        if emp.owner == MTD.playerName(player) or not isServer() then
            return true
        end
        return false, "not_member"
    end
    if Base.canOperate(player, base) then return true end
    return false, "not_member"
end

local function resolveBase(args)
    args = args or {}
    local data = MTD.getData()
    if args.baseId and data.bases[args.baseId] then
        return data.bases[args.baseId]
    end
    if args.key then
        local emp = data.emplacements[args.key]
        if emp and emp.baseId and data.bases[emp.baseId] then
            return data.bases[emp.baseId]
        end
    end
    return nil
end

local function fail(player, key)
    if MTD.notifyPlayer then
        MTD.notifyPlayer(player, getText(key))
    end
end

local function publish()
    if MTD.saveTransmit then MTD.saveTransmit() end
    if MTD.pushStatusToClients then MTD.pushStatusToClients() end
end

local function findOnline(name)
    if not getOnlinePlayers or not name or name == "" then return nil end
    local players = getOnlinePlayers()
    if not players or not players.size then return nil end
    for i = 0, players:size() - 1 do
        local player = players:get(i)
        if player and MTD.playerName(player) == name then
            return player
        end
    end
    return nil
end

function Base.claimPortable(player)
    if not player or not player.getModData or not player.getInventory then
        return false, "no_player"
    end
    local md = player:getModData()
    if md.MTD_PortableTerminalGranted then
        return true, "already"
    end
    if not MTD.playerHasPortableTerminal(player) then
        local inv = player:getInventory()
        if not inv or not inv.AddItem then return false, "no_inventory" end
        inv:AddItem(MTD.PORTABLE_TERMINAL)
    end
    md.MTD_PortableTerminalGranted = true
    if isServer() and player.transmitModData then
        player:transmitModData()
    end
    return true, "ok"
end

function Base.fillStatus(entry, base)
    if not entry or not base then return end
    local army = Base.ensureArmy(base)
    entry.name = base.name or ""
    entry.grey = base.grey and true or false
    entry.abandoned = base.abandoned and true or false
    entry.anchorKey = base.anchorKey
    entry.commander = base.commander
    entry.members = copyArray(base.members)
    entry.invites = copyArray(base.invites)
    entry.radius = Base.radiusOf(base)
    entry.echelon = army.echelon
    entry.army = {
        soldiers = copyTable(army.soldiers),
        squads = copyTable(army.squads),
        training = copyTable(army.training),
        supplies = copyTable(army.supplies),
        echelon = army.echelon,
        ranks = copyTable(army.ranks),
        tech = copyTable(army.tech),
    }
end

local function openSupply(player, args)
    local data = MTD.getData()
    local emp = args.key and data.emplacements[args.key] or nil
    if not emp or emp.type ~= "SupplyCache" then
        fail(player, "IGUI_MTD_SupplyMissing")
        return true
    end
    local ok = Base.canOpenSupply(player, emp)
    if not ok then
        fail(player, "IGUI_MTD_SupplyDenied")
        return true
    end
    local sq = getCell and getCell() and getCell():getGridSquare(emp.x, emp.y, emp.z) or nil
    local iso = sq and MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, emp.type) or nil
    if iso then Base.attachSupplyContainer(iso) end
    if isServer() and sendServerCommand then
        sendServerCommand(player, MTD.MOD_ID, "SupplyOpen", {
            key = emp.key, x = emp.x, y = emp.y, z = emp.z,
        })
    elseif MTD.Client and MTD.Client.openSupplyAt then
        MTD.Client.openSupplyAt(emp.x, emp.y, emp.z)
    end
    return true
end

function Base.handleCommand(command, player, args)
    args = args or {}
    if command == "ClaimPortableTerminal" then
        Base.claimPortable(player)
        return true
    end
    if command == "OpenSupply" then
        return openSupply(player, args)
    end

    local adminCommands = {
        AbandonBase = true,
        ReenableBase = true,
        DeleteBase = true,
        InviteMember = true,
        RemoveMember = true,
        TransferCommander = true,
        SetBaseName = true,
    }
    local memberCommands = {
        AcceptInvite = true,
        DeclineInvite = true,
    }
    if not adminCommands[command] and not memberCommands[command] then
        return false
    end

    local base = resolveBase(args)
    if not base then
        fail(player, "IGUI_MTD_BaseMissing")
        return true
    end

    if command == "AcceptInvite" or command == "DeclineInvite" then
        local name = MTD.playerName(player)
        if not listHas(base.invites, name) then
            fail(player, "IGUI_MTD_BaseNotInvited")
            return true
        end
        base.invites = listRemove(base.invites, name)
        if command == "AcceptInvite" then
            if name ~= base.commander then
                base.members = listAdd(base.members, name)
            end
            if MTD.notifyPlayer then
                MTD.notifyPlayer(player, getText("IGUI_MTD_BaseJoined", base.name ~= "" and base.name or base.id))
            end
        end
        publish()
        return true
    end

    if not Base.canAdmin(player, base) then
        fail(player, "IGUI_MTD_BaseNotCommander")
        return true
    end

    if command == "AbandonBase" then
        base.abandoned = true
        publish()
        if MTD.Army and MTD.Army.onBaseAbandoned then
            MTD.Army.onBaseAbandoned(base)
        end
        if MTD.notifyPlayer then
            MTD.notifyPlayer(player, getText("IGUI_MTD_BaseAbandoned", base.name ~= "" and base.name or base.id))
        end
        return true
    end

    if command == "ReenableBase" then
        base.abandoned = false
        publish()
        if MTD.notifyPlayer then
            MTD.notifyPlayer(player, getText("IGUI_MTD_BaseReenabled", base.name ~= "" and base.name or base.id))
        end
        return true
    end

    if command == "DeleteBase" then
        if args.confirm ~= true then
            fail(player, "IGUI_MTD_BaseNeedConfirm")
            return true
        end
        local data = MTD.getData()
        for _, emp in pairs(data.emplacements) do
            if emp.baseId == base.id then
                if emp.type == "SupplyCache" and getCell then
                    local cell = getCell()
                    local sq = cell and cell:getGridSquare(emp.x, emp.y, emp.z) or nil
                    local iso = sq and MTD.findIsoOnSquare and MTD.findIsoOnSquare(sq, emp.type) or nil
                    if iso and iso.setLockedByCode then iso:setLockedByCode(0) end
                end
                emp.baseId = nil
            end
        end
        if MTD._hordeZombies then MTD._hordeZombies[base.id] = nil end
        if base.army and base.army.soldiers and MTD.ArmyNPC and MTD.ArmyNPC.remove then
            for i = 1, #base.army.soldiers do
                MTD.ArmyNPC.remove(base.army.soldiers[i])
            end
        end
        data.bases[base.id] = nil
        publish()
        if MTD.notifyPlayer then
            MTD.notifyPlayer(player, getText("IGUI_MTD_BaseDeleted"))
        end
        return true
    end

    if command == "SetBaseName" then
        local name = tostring(args.name or "")
        if #name == 0 or #name > 48 then
            fail(player, "IGUI_MTD_BaseBadName")
            return true
        end
        base.name = name
        publish()
        return true
    end

    if not isServer() then
        fail(player, "IGUI_MTD_BaseSinglePlayer")
        return true
    end

    if command == "InviteMember" then
        local targetName = tostring(args.name or "")
        if targetName == "" or targetName == base.commander or listHas(base.members, targetName) then
            fail(player, "IGUI_MTD_BaseAlreadyMember")
            return true
        end
        local target = findOnline(targetName)
        if not target then
            fail(player, "IGUI_MTD_BaseNotOnline")
            return true
        end
        base.invites = listAdd(base.invites, targetName)
        publish()
        if MTD.notifyPlayer then
            MTD.notifyPlayer(target, getText("IGUI_MTD_BaseInvited", MTD.playerName(player)))
            MTD.notifyPlayer(player, getText("IGUI_MTD_BaseInviteSent", targetName))
        end
        return true
    end

    if command == "RemoveMember" then
        local targetName = tostring(args.name or "")
        if targetName == base.commander then
            fail(player, "IGUI_MTD_BaseIsCommander")
            return true
        end
        if not listHas(base.members, targetName) then
            fail(player, "IGUI_MTD_BaseMissing")
            return true
        end
        base.members = listRemove(base.members, targetName)
        publish()
        return true
    end

    if command == "TransferCommander" then
        local targetName = tostring(args.name or "")
        if not listHas(base.members, targetName) then
            fail(player, "IGUI_MTD_BaseMissing")
            return true
        end
        local previous = base.commander
        base.commander = targetName
        base.members = listRemove(base.members, targetName)
        if previous and previous ~= "" then
            base.members = listAdd(base.members, previous)
        end
        publish()
        return true
    end

    return false
end

print("[MilitaryTowerDefense] MTD_Base loaded")
