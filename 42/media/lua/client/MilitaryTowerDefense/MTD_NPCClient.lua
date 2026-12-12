-- MilitaryTowerDefense NPC inspect window and multiplayer appearance mirror.
-- Remote clients never see the server IsoPlayer through stock player packets.
-- The mirror is another setNpc IsoPlayer moved by NpcSnapshot. It does not run AI.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt.

if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

if MTD.NPCClient and MTD.NPCClient._booted then return end

MTD.NPCClient = MTD.NPCClient or {}
local Client = MTD.NPCClient
Client.mirrors = Client.mirrors or {}

local function useCN()
    if not Translator or not Translator.getLanguage then return true end
    local ok, lang = pcall(function() return Translator.getLanguage() end)
    if not ok or not lang then return true end
    local name = ""
    if lang.name then
        local nok, n = pcall(function() return lang:name() end)
        if nok and n then name = tostring(n) end
    end
    if name == "" then name = tostring(lang) end
    if name == "EN" or string.find(name, "EN", 1, true) then return false end
    return true
end

local function label(row)
    if type(row) == "string" then return row end
    if type(row) ~= "table" then return "" end
    if useCN() then return row.cn or row.en or "" end
    return row.en or row.cn or ""
end

local function linesOf(profile)
    local lines = {}
    if not profile or profile.missing then
        lines[1] = useCN() and "没有这个人。" or "Nobody by that id."
        return lines
    end
    local cn = useCN()
    lines[#lines + 1] = profile.fullName or ""
    lines[#lines + 1] = (cn and "身份 " or "Role ") .. label(profile.roleLabel)
    lines[#lines + 1] = (cn and "职业 " or "Profession ") .. label(profile.professionLabel)
    lines[#lines + 1] = (cn and "性格 " or "Personality ") .. label(profile.personalityLabel)
    lines[#lines + 1] = (cn and "状态 " or "State ") .. label(profile.stateLabel)
    if profile.dutyLabel then
        lines[#lines + 1] = (cn and "职务 " or "Duty ") .. label(profile.dutyLabel)
    end
    lines[#lines + 1] = (cn and "压力 " or "Stress ") .. tostring(math.floor(profile.stress or 0)) .. " " .. label(profile.stressLabel)
    lines[#lines + 1] = (cn and "健康 " or "Health ") .. tostring(math.floor(profile.health or 0))
    lines[#lines + 1] = (cn and "感染 " or "Infected ") .. ((profile.infected and (cn and "是" or "yes")) or (cn and "否" or "no"))
    if profile.groupId then
        lines[#lines + 1] = (cn and "同行 " or "Group ") .. tostring(profile.groupId) .. " " .. tostring(profile.relation or "")
    end
    if profile.sector then
        lines[#lines + 1] = (cn and "扇区 " or "Sector ") .. tostring(profile.sector)
    end
    local skillLine = cn and "技能" or "Skills"
    if profile.skills then
        for name, level in pairs(profile.skills) do
            skillLine = skillLine .. "  " .. tostring(name) .. " " .. tostring(level)
        end
    end
    lines[#lines + 1] = skillLine
    local gear = cn and "装备" or "Gear"
    local eq = profile.equipment or {}
    for i = 1, #eq do
        gear = gear .. "  " .. tostring(eq[i])
    end
    lines[#lines + 1] = gear
    if profile.said then
        lines[#lines + 1] = (cn and "说：" or "Says: ") .. tostring(profile.said)
    end
    if profile.carrierFault then
        lines[#lines + 1] = "carrier " .. tostring(profile.carrierFault)
    end
    return lines
end

local function ensureWindow()
    if Client.window then return Client.window end
    if not ISCollapsableWindow then
        pcall(require, "ISUI/ISCollapsableWindow")
    end
    if not ISCollapsableWindow then return nil end
    local win = ISCollapsableWindow:new(80, 80, 340, 420)
    win:initialise()
    if win.instantiate then win:instantiate() end
    win:setTitle(useCN() and "人员资料" or "Person")
    win:setResizable(false)
    local baseRender = win.render
    function win:render()
        local ok = pcall(function()
            if baseRender then baseRender(self) end
            local y = 28
            local list = self._lines or {}
            for i = 1, #list do
                self:drawText(list[i], 12, y, 1, 1, 1, 1, UIFont.Small)
                y = y + 18
            end
        end)
        if not ok then return end
    end
    win:addToUIManager()
    win:setVisible(false)
    Client.window = win
    return win
end

function Client.showProfile(profile)
    local win = ensureWindow()
    if not win then
        if profile and profile.fullName and getPlayer then
            local p = getPlayer()
            if p and p.Say then p:Say(profile.fullName) end
        end
        return
    end
    win._lines = linesOf(profile)
    win:setVisible(true)
    win:bringToTop()
end

local function request(command, id, playerNum)
    local player = getSpecificPlayer(playerNum or 0)
    if isClient() and player and sendClientCommand then
        sendClientCommand(player, MTD.MOD_ID, command, { id = id })
        return
    end
    if MTD.NPC and command == "NpcTalk" and MTD.NPC.talk then
        Client.showProfile(MTD.NPC.talk(id))
        return
    end
    if MTD.NPC and MTD.NPC.read then
        Client.showProfile(MTD.NPC.read(id))
    end
end

local function npcOnSquare(sq)
    if not sq or not sq.getMovingObjects then return nil end
    local mos = sq:getMovingObjects()
    if not mos or not mos.size then return nil end
    for i = 0, mos:size() - 1 do
        local o = mos:get(i)
        if o and o.getModData then
            local md = o:getModData()
            if md and md.MTD_NPC then return md.MTD_NPC end
        end
    end
    return nil
end

local function onFill(playerNum, context, worldobjects, test)
    if test or not context then return end
    local sq = nil
    if worldobjects then
        for _, obj in ipairs(worldobjects) do
            if obj and obj.getSquare then
                sq = obj:getSquare()
                if sq then break end
            end
        end
    end
    if not sq then
        local player = getSpecificPlayer(playerNum)
        if player and player.getCurrentSquare then sq = player:getCurrentSquare() end
    end
    if not sq then return end
    local id = npcOnSquare(sq)
    if not id and getCell then
        local cell = getCell()
        local x, y, z = sq:getX(), sq:getY(), sq:getZ()
        for dx = -1, 1 do
            for dy = -1, 1 do
                local near = cell:getGridSquare(x + dx, y + dy, z)
                id = npcOnSquare(near)
                if id then break end
            end
            if id then break end
        end
    end
    if not id then return end
    local cn = useCN()
    context:addOption(cn and "查看属性" or "View person", playerNum, function(pnum)
        request("NpcInspect", id, pnum)
    end)
    context:addOption(cn and "对话" or "Talk", playerNum, function(pnum)
        request("NpcTalk", id, pnum)
    end)
end

local function setIndex(actor, value)
    pcall(function() actor.playerIndex = value end)
    if actor.getPlayerNum and actor:getPlayerNum() == value then return end
    if not getNumClassFields or not getClassField then return end
    local n = getNumClassFields(actor)
    if not n then return end
    for i = 0, n - 1 do
        local field = getClassField(actor, i)
        if field and field.getName and field:getName() == "playerIndex" and field.setInt then
            field:setInt(actor, value)
            return
        end
    end
end

local function placeMirror(actor, x, y, z)
    if actor.setX then actor:setX(x) end
    if actor.setY then actor:setY(y) end
    if actor.setZ then actor:setZ(z or 0) end
    local cell = getCell and getCell() or nil
    if not cell or not cell.getGridSquare then return end
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), math.floor(z or 0))
    if sq and actor.setCurrentSquare then actor:setCurrentSquare(sq) end
end

local function spawnMirror(row)
    if not IsoPlayer or not IsoPlayer.new or not getCell then return nil end
    local cell = getCell()
    if not cell then return nil end
    local desc = nil
    if SurvivorFactory and SurvivorFactory.CreateSurvivor then
        if SurvivorFactory.SurvivorType and SurvivorFactory.SurvivorType.Neutral then
            desc = SurvivorFactory.CreateSurvivor(SurvivorFactory.SurvivorType.Neutral, row.female and true or false)
        end
        if not desc then
            desc = SurvivorFactory.CreateSurvivor()
        end
    end
    if not desc then return nil end
    if desc.setForename and row.forename then desc:setForename(row.forename) end
    if desc.setSurname and row.surname then desc:setSurname(row.surname) end
    if desc.setFemale then desc:setFemale(row.female and true or false) end
    local actor = IsoPlayer.new(cell, desc, math.floor(row.x or 0), math.floor(row.y or 0), math.floor(row.z or 0), false)
    if not actor then return nil end
    if actor.setNpc then actor:setNpc(true) end
    setIndex(actor, 3)
    if actor.isLocalPlayer and actor:isLocalPlayer() then
        if actor.removeFromWorld then actor:removeFromWorld() end
        return nil
    end
    local serial = tonumber(string.match(tostring(row.id or ""), "%d+")) or 1
    if actor.setOnlineID then actor:setOnlineID(20000 + (serial % 8000)) end
    if actor.setUsername then actor:setUsername("MTDnpc_" .. tostring(row.id)) end
    local full = (row.forename or "") .. " " .. (row.surname or "")
    if actor.setDisplayName then actor:setDisplayName(full) end
    if row.outfit and actor.dressInNamedOutfit then actor:dressInNamedOutfit(row.outfit) end
    if actor.getModData then actor:getModData().MTD_NPC = row.id end
    placeMirror(actor, row.x or 0, row.y or 0, row.z or 0)
    return actor
end

local function applySnapshots(list)
    if not isClient() then return end
    local seen = {}
    for i = 1, #(list or {}) do
        local row = list[i]
        if row and row.id then
            seen[row.id] = true
            local actor = Client.mirrors[row.id]
            if row.alive == false then
                if actor and actor.removeFromWorld then actor:removeFromWorld() end
                Client.mirrors[row.id] = nil
            else
                if not actor then
                    actor = spawnMirror(row)
                    Client.mirrors[row.id] = actor
                end
                if actor then
                    placeMirror(actor, row.x or 0, row.y or 0, row.z or 0)
                    if row.said and row.said ~= actor._mtdSaid and actor.Say then
                        actor._mtdSaid = row.said
                        actor:Say(row.said)
                    end
                end
            end
        end
    end
    for id, actor in pairs(Client.mirrors) do
        if not seen[id] then
            if actor and actor.removeFromWorld then actor:removeFromWorld() end
            Client.mirrors[id] = nil
        end
    end
end

Events.OnFillWorldObjectContextMenu.Add(onFill)
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= MTD.MOD_ID then return end
    if command == "NpcProfile" then
        Client.showProfile(args)
        return
    end
    if command == "NpcSnapshot" and args and args.list then
        applySnapshots(args.list)
    end
end)

Client._booted = true
print("[MilitaryTowerDefense] MTD_NPCClient loaded")
