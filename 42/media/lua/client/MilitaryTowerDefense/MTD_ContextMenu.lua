if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"
require "BuildingObjects/MTD_PlaceEmplacement"
require "MilitaryTowerDefense/MTD_StatusOverlay"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function empFromWorldObjects(worldobjects)
    if not worldobjects then return nil, nil end
    for _, obj in ipairs(worldobjects) do
        if obj and instanceof(obj, "IsoThumpable") then
            local md = obj:getModData()
            if md and md.MTD and md.MTD.type then
                local sq = obj:getSquare()
                if sq then
                    local key = MTD.makeKey(sq:getX(), sq:getY(), sq:getZ())
                    return key, md.MTD.type, sq, obj
                end
            end
        end
    end
    return nil
end

local function squareFrom(worldobjects, player)
    if worldobjects then
        for _, obj in ipairs(worldobjects) do
            if obj and obj.getSquare then
                local sq = obj:getSquare()
                if sq then return sq end
            end
        end
    end
    if player then return player:getCurrentSquare() end
    return nil
end

local function addDeployOptions(player, context, sq)
    if not player then return end
    local inv = player:getInventory()
    local sub
    for fullType, typeKey in pairs(MTD.KitToType) do
        local kit = inv:getFirstTypeRecurse(fullType)
        if kit and typeKey ~= "Terminal" then
            if not sub then
                local opt = context:addOption(getText("ContextMenu_MTD_DeployMenu"), nil, nil)
                sub = ISContextMenu:getNew(context)
                context:addSubMenu(opt, sub)
            end
            local def = MTD.getDef(typeKey)
            local label = getText(def and def.displayKey or typeKey)
            sub:addOption(label, player, function()
                if MTD_PlaceEmplacement and MTD_PlaceEmplacement.startPlacement then
                    MTD_PlaceEmplacement.startPlacement(player, typeKey)
                else
                    print("[MilitaryTowerDefense] placement cursor unavailable")
                end
            end)
        end
    end
end

local function onFillWorldObjectContextMenu(playerNum, context, worldobjects, test)
    if test then return end
    local player = getSpecificPlayer(playerNum)
    if not player then return end
    local sq = squareFrom(worldobjects, player)
    addDeployOptions(player, context, sq)

    local key, typeKey, esq, obj = empFromWorldObjects(worldobjects)
    if not key then return end
    local def = MTD.getDef(typeKey)
    local root = context:addOption(getText("ContextMenu_MTD_Emplacement", getText(def and def.displayKey or typeKey)), nil, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(root, sub)

    -- 0.1.6: show the emplacement status directly in the submenu.
    local st = nil
    if MTD.Client and MTD.Client.statusForObject then
        st = MTD.Client.statusForObject(obj)
    end
    if st then
        local lines = MTD.statusLines(st, true)
        for i = 1, #lines do
            local text = lines[i]
            if st.unknownAmmo and MTD.statusUsesAmmo(st.t) and text == getText("IGUI_MTD_Status_Ammo", "0", tostring(math.floor(st.ma or 0))) then
                text = getText("IGUI_MTD_Status_AmmoUnknown")
            end
            local info = sub:addOption(text, nil, nil)
            if info then info.notAvailable = true end
        end
    end

    if def and def.layer == "kill" and def.ammoType then
        -- 0.1.7: name the ammo this emplacement needs in the menu entry.
        local ammoName = MTD.requiredAmmoName and MTD.requiredAmmoName(typeKey) or nil
        local reloadLabel = ammoName and getText("ContextMenu_MTD_ReloadAmmo", ammoName) or getText("ContextMenu_MTD_Reload")
        sub:addOption(reloadLabel, player, function()
            MTD.Client.send("Reload", { key = key, amount = 30 })
        end)
        sub:addOption(getText("ContextMenu_MTD_Toggle"), player, function()
            MTD.Client.send("ToggleEnabled", { key = key })
        end)
    end

    -- 0.1.31: upgrades (server-authoritative)
    if MTD.upgradesEnabled and MTD.upgradesEnabled() and MTD.UPGRADE_ORDER then
        local upOpt = sub:addOption(getText("ContextMenu_MTD_UpgradeMenu"), nil, nil)
        local upSub = ISContextMenu:getNew(context)
        sub:addSubMenu(upOpt, upSub)
        local maxLv = MTD.maxUpgradeLevel and MTD.maxUpgradeLevel() or 3
        for i = 1, #MTD.UPGRADE_ORDER do
            local trackId = MTD.UPGRADE_ORDER[i]
            local track = MTD.UPGRADE_TRACKS[trackId]
            if track and track.applies(def) then
                local lv = 0
                if st then
                    if trackId == "Reinforced" then lv = tonumber(st.ur) or 0
                    elseif trackId == "AmmoRack" then lv = tonumber(st.ua) or 0
                    elseif trackId == "Optics" then lv = tonumber(st.uo) or 0
                    end
                end
                local label = getText(track.menuKey, tostring(lv), tostring(maxLv))
                local opt = upSub:addOption(label, player, function()
                    MTD.Client.send("Upgrade", { key = key, track = trackId })
                end)
                if lv >= maxLv and opt then
                    opt.notAvailable = true
                end
            end
        end
    end

    -- 0.1.31: firing sector for kill-layer
    if def and MTD.canUseSector and MTD.canUseSector(def) and MTD.sectorsEnabled and MTD.sectorsEnabled() then
        local cur = (st and st.sc) or "ALL"
        local secOpt = sub:addOption(getText("ContextMenu_MTD_SectorMenu", MTD.sectorDisplayName and MTD.sectorDisplayName(cur) or tostring(cur)), nil, nil)
        local secSub = ISContextMenu:getNew(context)
        sub:addSubMenu(secOpt, secSub)
        for i = 1, #MTD.SECTOR_ORDER do
            local sk = MTD.SECTOR_ORDER[i]
            local label = MTD.sectorDisplayName(sk)
            if sk == cur then
                label = getText("ContextMenu_MTD_SectorCurrent", label)
            end
            secSub:addOption(label, player, function()
                MTD.Client.send("SetSector", { key = key, sector = sk })
            end)
        end
    end

    sub:addOption(getText("ContextMenu_MTD_Repair"), player, function()
        MTD.Client.send("Repair", { key = key })
    end)

    if typeKey == "RadioAttractor" then
        sub:addOption(getText("ContextMenu_MTD_AttractorOn"), player, function()
            MTD.Client.send("AttractorOn", { key = key })
        end)
        sub:addOption(getText("ContextMenu_MTD_AttractorOff"), player, function()
            MTD.Client.send("AttractorOff", { key = key })
        end)
    end

    if typeKey == "SupplyCache" then
        sub:addOption(getText("ContextMenu_MTD_OpenSupply"), player, function()
            MTD.Client.send("OpenSupply", { key = key })
        end)
    end

    if typeKey == "Terminal" or typeKey == "RadioAttractor" then
        sub:addOption(getText("ContextMenu_MTD_AbandonBase"), player, function()
            MTD.Client.send("AbandonBase", { key = key })
        end)
        sub:addOption(getText("ContextMenu_MTD_ReenableBase"), player, function()
            MTD.Client.send("ReenableBase", { key = key })
        end)
        sub:addOption(getText("ContextMenu_MTD_DeleteBase"), player, function()
            local width, height = 360, 160
            local x = (getCore():getScreenWidth() - width) / 2
            local y = (getCore():getScreenHeight() - height) / 2
            pcall(require, "ISUI/ISModalDialog")
            if not ISModalDialog then return end
            local modal = ISModalDialog:new(x, y, width, height, getText("IGUI_MTD_BaseDeleteConfirm"), true, nil, function(_, button)
                if button and button.internal == "YES" then
                    MTD.Client.send("DeleteBase", { key = key, confirm = true })
                end
            end)
            modal:initialise()
            modal:addToUIManager()
        end)
        if isClient() then
            local players = getOnlinePlayers and getOnlinePlayers() or nil
            if players and players.size and players:size() > 0 then
                local invOpt = sub:addOption(getText("ContextMenu_MTD_InviteMember"), nil, nil)
                local invSub = ISContextMenu:getNew(context)
                sub:addSubMenu(invOpt, invSub)
                for i = 0, players:size() - 1 do
                    local other = players:get(i)
                    local name = other and MTD.playerName(other) or nil
                    if name and name ~= MTD.playerName(player) then
                        invSub:addOption(name, player, function()
                            MTD.Client.send("InviteMember", { key = key, name = name })
                        end)
                    end
                end
            end
            local status = MTD.Client.status
            local baseRow = nil
            if status and status.bases and status.emplacements then
                local baseId = nil
                for i = 1, #status.emplacements do
                    if status.emplacements[i].key == key then
                        baseId = status.emplacements[i].baseId
                    end
                end
                if baseId then
                    for i = 1, #status.bases do
                        if status.bases[i].id == baseId then
                            baseRow = status.bases[i]
                        end
                    end
                end
            end
            local myName = MTD.playerName(player)
            if baseRow and baseRow.invites then
                for i = 1, #baseRow.invites do
                    if baseRow.invites[i] == myName then
                        sub:addOption(getText("ContextMenu_MTD_AcceptInvite"), player, function()
                            MTD.Client.send("AcceptInvite", { key = key })
                        end)
                        sub:addOption(getText("ContextMenu_MTD_DeclineInvite"), player, function()
                            MTD.Client.send("DeclineInvite", { key = key })
                        end)
                    end
                end
            end
            if baseRow and baseRow.commander == myName and baseRow.members and #baseRow.members > 0 then
                local rmOpt = sub:addOption(getText("ContextMenu_MTD_RemoveMember"), nil, nil)
                local rmSub = ISContextMenu:getNew(context)
                sub:addSubMenu(rmOpt, rmSub)
                local trOpt = sub:addOption(getText("ContextMenu_MTD_TransferCommander"), nil, nil)
                local trSub = ISContextMenu:getNew(context)
                sub:addSubMenu(trOpt, trSub)
                for i = 1, #baseRow.members do
                    local memberName = baseRow.members[i]
                    rmSub:addOption(memberName, player, function()
                        MTD.Client.send("RemoveMember", { key = key, name = memberName })
                    end)
                    trSub:addOption(memberName, player, function()
                        MTD.Client.send("TransferCommander", { key = key, name = memberName })
                    end)
                end
            end
        end
    end

    -- 0.1.8: only the command terminal opens the command terminal panel.
    if typeKey == "Terminal" then
        sub:addOption(getText("ContextMenu_MTD_OpenTerminal"), player, function()
            if MTD.Client.tryOpenPortableTerminal then
                MTD.Client.tryOpenPortableTerminal()
            elseif MTD.Client.openTerminal then
                MTD.Client.openTerminal()
            end
        end)
    end

    sub:addOption(getText("ContextMenu_MTD_Pickup"), player, function()
        MTD.Client.send("Pickup", { key = key })
    end)
end

Events.OnFillWorldObjectContextMenu.Add(onFillWorldObjectContextMenu)

-- Inventory: enter placement cursor (not feet drop).
local function onFillInventoryObjectContextMenu(playerNum, context, items)
    local player = getSpecificPlayer(playerNum)
    if not player then return end
    local item = nil
    if items and items[1] then
        if type(items[1]) == "table" and items[1].items then
            item = items[1].items[1]
        else
            item = items[1]
        end
    end
    if not item or not item.getFullType then return end
    local fullType = item:getFullType()
    if fullType == "MilitaryTowerDefense.SignalFlare" then
        context:addOption(getText("ContextMenu_MTD_UseSignalFlare"), player, function()
            MTD.Client.send("UseSignalFlare", {})
        end)
        return
    end
    if fullType == "MilitaryTowerDefense.FieldMedkit" then
        context:addOption(getText("ContextMenu_MTD_UseFieldMedkit"), player, function()
            MTD.Client.send("UseFieldMedkit", {})
        end)
        return
    end
    if fullType == MTD.PORTABLE_TERMINAL then
        context:addOption(getText("ContextMenu_MTD_OpenTerminal"), player, function()
            if MTD.Client.tryOpenPortableTerminal then
                MTD.Client.tryOpenPortableTerminal()
            elseif MTD.Client.openTerminal then
                MTD.Client.openTerminal()
            end
        end)
        return
    end
    local typeKey = MTD.KitToType[fullType]
    if not typeKey or typeKey == "Terminal" then return end
    local def = MTD.getDef(typeKey)
    context:addOption(getText("ContextMenu_MTD_DeployHere", getText(def and def.displayKey or typeKey)), player, function()
        if MTD_PlaceEmplacement and MTD_PlaceEmplacement.startPlacement then
            MTD_PlaceEmplacement.startPlacement(player, typeKey)
        else
            print("[MilitaryTowerDefense] placement cursor unavailable")
        end
    end)
end

Events.OnFillInventoryObjectContextMenu.Add(onFillInventoryObjectContextMenu)

print("[MilitaryTowerDefense] MTD_ContextMenu loaded (0.1.31)")
