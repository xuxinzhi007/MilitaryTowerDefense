if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_WorldDraw"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense
MTD.Client = MTD.Client or {}

local MARK_PREFIX = "Firebase: "

function MTD.Client.tryOpenPortableTerminal()
    local player = getSpecificPlayer(0) or getPlayer()
    if not MTD.playerHasPortableTerminal(player) then
        if MTD.notifyPlayer then
            MTD.notifyPlayer(player, getText("IGUI_MTD_NeedPortableTerminal"))
        elseif player and player.Say then
            player:Say(getText("IGUI_MTD_NeedPortableTerminal"))
        end
        return false
    end
    if MTD.Client.openTerminal then
        MTD.Client.openTerminal()
    end
    return true
end

function MTD.Client.deployFailText(err)
    err = tostring(err or "")
    if err == "not_deployable" then
        return getText("IGUI_MTD_TerminalNotDeployable")
    end
    if err == "outside_base" then
        return getText("IGUI_MTD_SupplyOutsideBase")
    end
    return nil
end

function MTD.Client.openSupplyAt(x, y, z)
    local player = getSpecificPlayer(0) or getPlayer()
    if not player or not getCell then return end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq or not MTD.Client.findIsoOnSquare then return end
    local iso = MTD.Client.findIsoOnSquare(sq, "SupplyCache")
    if not iso or not iso.getContainer then return end
    local container = iso:getContainer()
    if not container then return end
    if isClient() and container.requestServerItemsForContainer then
        local explored = container.isExplored and container:isExplored()
        if not explored then
            container:requestServerItemsForContainer()
        end
    end
    if container.setExplored then container:setExplored(true) end
    local playerNum = player.getPlayerNum and player:getPlayerNum() or 0
    local panel = getPlayerLoot and getPlayerLoot(playerNum) or nil
    if panel and panel.setNewContainer then
        panel:setNewContainer(container)
        if panel.setVisible then panel:setVisible(true) end
    end
end

local function markerLabel(base)
    local name = base.name
    if not name or name == "" then
        name = tostring(base.id or "?")
    end
    if base.grey then
        name = name .. " " .. getText("IGUI_MTD_BaseGreyTag")
    elseif base.abandoned then
        name = name .. " " .. getText("IGUI_MTD_BaseAbandonedTag")
    end
    return MARK_PREFIX .. name
end

function MTD.Client.syncBaseMapMarkers()
    local map = ISWorldMap and ISWorldMap.instance or nil
    if not map or not map.mapAPI or not map.mapAPI.getSymbolsAPIv2 then return end
    local api = map.mapAPI:getSymbolsAPIv2()
    if not api or not api.getSymbolCount or not api.addUntranslatedText then return end
    local count = api:getSymbolCount()
    if type(count) ~= "number" then return end
    for i = count, 1, -1 do
        local symbol = api:getSymbolByIndex(i - 1)
        if symbol and symbol.isText and symbol:isText() and symbol.getUntranslatedText then
            local text = symbol:getUntranslatedText()
            if type(text) == "string" and string.sub(text, 1, #MARK_PREFIX) == MARK_PREFIX then
                api:removeSymbolByIndex(i - 1)
            end
        end
    end
    local bases = MTD.Client.status and MTD.Client.status.bases or nil
    if not bases then return end
    local layer = api.getDefaultTextLayerID and api:getDefaultTextLayerID() or nil
    if layer == nil then return end
    for i = 1, #bases do
        local base = bases[i]
        if base and type(base.x) == "number" and type(base.y) == "number" then
            local symbol = api:addUntranslatedText(markerLabel(base), layer, base.x, base.y)
            if symbol and symbol.setAnchor then symbol:setAnchor(0.5, 0.5) end
            if symbol and symbol.setRGBA then
                if base.grey or base.abandoned then
                    symbol:setRGBA(0.55, 0.55, 0.55, 0.9)
                else
                    symbol:setRGBA(0.93, 0.78, 0.35, 1)
                end
            end
        end
    end
end

local mapTick = 0
Events.OnTick.Add(function()
    mapTick = mapTick + 1
    if mapTick % 120 ~= 0 then return end
    local map = ISWorldMap and ISWorldMap.instance or nil
    if not map then return end
    local visible = true
    if map.isVisible then visible = map:isVisible() end
    if not visible then return end
    pcall(MTD.Client.syncBaseMapMarkers)
end)

local function hookStatusListener()
    if not MTD.Client.addStatusListener then return end
    Events.OnTick.Remove(hookStatusListener)
    MTD.Client.addStatusListener(function()
        pcall(MTD.Client.syncBaseMapMarkers)
    end)
end
Events.OnTick.Add(hookStatusListener)

local function drawSegment(renderer, x0, y0, x1, y1, hw, r, g, b, a)
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.01 then return end
    local nx = -dy / len * hw
    local ny = dx / len * hw
    renderer:renderPoly(
        x0 + nx, y0 + ny,
        x1 + nx, y1 + ny,
        x1 - nx, y1 - ny,
        x0 - nx, y0 - ny,
        r, g, b, a
    )
end

local function drawRing(cx, cy, cz, radius, r, g, b, a)
    if not MTD.Client.worldToScreen or not getRenderer then return end
    local renderer = getRenderer()
    if not renderer or not renderer.renderPoly then return end
    local pts = {}
    local segments = 36
    for i = 0, segments do
        local ang = (i / segments) * math.pi * 2
        local sx, sy = MTD.Client.worldToScreen(cx + math.cos(ang) * radius, cy + math.sin(ang) * radius, cz)
        if not sx then return end
        pts[#pts + 1] = { sx, sy }
    end
    for i = 1, #pts - 1 do
        drawSegment(renderer, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2], 1.5, r, g, b, a)
    end
end

local function terminalOpen()
    if MTD.Client.showBaseRanges then return true end
    local ui = MTD_TerminalUI and MTD_TerminalUI.instance or nil
    if not ui then return false end
    if ui.isVisible then return ui:isVisible() end
    if ui.getIsVisible then return ui:getIsVisible() end
    return true
end

if Events.OnPreUIDraw then
Events.OnPreUIDraw.Add(function()
    if not terminalOpen() then return end
    local ok = pcall(function()
        local bases = MTD.Client.status and MTD.Client.status.bases or nil
        if not bases then return end
        local selected = MTD.Client.selectedBaseId
        for i = 1, #bases do
            local base = bases[i]
            if base and (not selected or base.id == selected) and type(base.x) == "number" then
                local radius = tonumber(base.radius) or MTD.baseRadiusForEchelon(base.echelon)
                local r, g, b, a = 0.93, 0.78, 0.35, 0.75
                if base.grey or base.abandoned then
                    r, g, b, a = 0.6, 0.6, 0.6, 0.45
                end
                drawRing((base.x or 0) + 0.5, (base.y or 0) + 0.5, base.z or 0, radius, r, g, b, a)
            end
        end
    end)
    if not ok then
        -- Keep the overlay from taking down the rest of the UI draw.
    end
end)
end

local claimed = false
local function waitToClaim()
    if not MTD.Client.send then return end
    Events.OnTick.Remove(waitToClaim)
    if claimed then return end
    claimed = true
    MTD.Client.send("ClaimPortableTerminal", {})
end

Events.OnCreatePlayer.Add(function()
    if claimed then return end
    if MTD.Client.send then
        claimed = true
        MTD.Client.send("ClaimPortableTerminal", {})
    else
        Events.OnTick.Add(waitToClaim)
    end
end)

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= MTD.MOD_ID or command ~= "SupplyOpen" then return end
    args = args or {}
    MTD.Client.openSupplyAt(args.x, args.y, args.z)
end)

print("[MilitaryTowerDefense] MTD_BaseClient loaded")
