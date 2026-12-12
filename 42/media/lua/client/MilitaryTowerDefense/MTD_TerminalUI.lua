if isServer() then return end

require "ISUI/ISCollapsableWindow"
require "ISUI/ISButton"
require "ISUI/ISLabel"
require "ISUI/ISScrollingListBox"
require "ISUI/ISTextEntryBox"
require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local COLOR = {
    panelBg = { r = 0.08, g = 0.082, b = 0.088, a = 0.98 },
    panelBorder = { r = 0.72, g = 0.58, b = 0.28, a = 0.95 },
    header = { r = 0.95, g = 0.80, b = 0.36, a = 1 },
    muted = { r = 0.62, g = 0.60, b = 0.54, a = 1 },
    white = { r = 0.94, g = 0.93, b = 0.90, a = 1 },
    statusOk = { r = 0.30, g = 0.92, b = 0.38, a = 1 },
    statusWarn = { r = 0.95, g = 0.62, b = 0.18, a = 1 },
    statusOff = { r = 0.35, g = 0.34, b = 0.32, a = 1 },
    danger = { r = 0.90, g = 0.32, b = 0.26, a = 1 },
}

local PAGES = { "overview", "works", "squads", "orders", "supply", "ranks", "manage" }
local PAGE_KEY = {
    overview = "IGUI_MTD_Army_Tab_Overview",
    works = "IGUI_MTD_Army_Tab_Works",
    squads = "IGUI_MTD_Army_Tab_Squads",
    orders = "IGUI_MTD_Army_Tab_Orders",
    supply = "IGUI_MTD_Army_Tab_Supply",
    ranks = "IGUI_MTD_Army_Tab_Ranks",
    manage = "IGUI_MTD_Army_Tab_Manage",
}
local ORDERS = { "garrison", "support", "recall", "scout", "collect", "medic", "engineer", "logistics", "corpse" }
local ROLES = { "combat", "scout", "collect", "medic", "engineer", "logistics", "corpse" }
local TERMINAL_TYPES = {
    ["MilitaryTowerDefense.KitTerminal"] = true,
    ["MilitaryTowerDefense.PortableTerminal"] = true,
}

local function styleButton(btn, border)
    btn.backgroundColor = { r = 0.14, g = 0.138, b = 0.13, a = 1 }
    btn.borderColor = border or COLOR.panelBorder
end

function MTD.Client.playerHasPortableTerminal(player)
    player = player or getSpecificPlayer(0) or getPlayer()
    if not player then return false end
    local inv = player.getInventory and player:getInventory() or nil
    if inv and inv.getFirstTypeRecurse then
        if inv:getFirstTypeRecurse("MilitaryTowerDefense.KitTerminal") then return true end
        if inv:getFirstTypeRecurse("MilitaryTowerDefense.PortableTerminal") then return true end
    end
    if player.getAttachedItems then
        local list = player:getAttachedItems()
        if list and list.size then
            for i = 0, list:size() - 1 do
                local entry = list:get(i)
                local item = entry and entry.getItem and entry:getItem() or nil
                if item and item.getFullType and TERMINAL_TYPES[item:getFullType()] then
                    return true
                end
            end
        end
    end
    return false
end

MTD_TerminalUI = ISCollapsableWindow:derive("MTD_TerminalUI")
MTD_TerminalUI.instance = nil

function MTD_TerminalUI:initialise()
    ISCollapsableWindow.initialise(self)
    self.title = getText("IGUI_MTD_TerminalTitle")
    self.page = "overview"
    self.empFilter = "all"
    self.confirmDelete = false
end

function MTD_TerminalUI:createChildren()
    ISCollapsableWindow.createChildren(self)
    local pad = 8
    local y = 28
    self.lblBase = ISLabel:new(pad, y, 18, "", COLOR.header.r, COLOR.header.g, COLOR.header.b, 1, UIFont.Small, true)
    self:addChild(self.lblBase)
    y = y + 18
    self.lblHorde = ISLabel:new(pad, y, 18, "", COLOR.header.r, COLOR.header.g, COLOR.header.b, 1, UIFont.Small, true)
    self:addChild(self.lblHorde)
    y = y + 18
    self.lblMeta = ISLabel:new(pad, y, 16, "", COLOR.muted.r, COLOR.muted.g, COLOR.muted.b, 1, UIFont.Small, true)
    self:addChild(self.lblMeta)
    y = y + 20

    self.tabs = {}
    local tw = math.floor((self.width - pad * 2) / #PAGES)
    for i = 1, #PAGES do
        local id = PAGES[i]
        local btn = ISButton:new(pad + (i - 1) * tw, y, tw - 2, 22, getText(PAGE_KEY[id]), self, MTD_TerminalUI.onTab)
        btn:initialise()
        styleButton(btn)
        btn.pageId = id
        self:addChild(btn)
        self.tabs[i] = btn
    end
    y = y + 26

    local listH = self.height - y - 96
    self.list = ISScrollingListBox:new(pad, y, self.width - pad * 2, listH)
    self.list:initialise()
    self.list:instantiate()
    self.list.itemheight = 40
    self.list.font = UIFont.Small
    self.list.drawBorder = true
    self.list.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.95 }
    self.list.borderColor = COLOR.panelBorder
    self.list.doDrawItem = MTD_TerminalUI.drawRow
    self:addChild(self.list)
    local window = self
    self.list.onMouseDown = function(list, x, y)
        ISScrollingListBox.onMouseDown(list, x, y)
        local row = list.items and list.items[list.selected]
        local item = row and row.item
        if item and item.kind == "squad" and item.squad then
            window.squadId = item.squad.id
        end
    end

    self.entry = ISTextEntryBox:new("", pad, self.height - 92, 220, 20)
    self.entry:initialise()
    self.entry:instantiate()
    self.entry:setVisible(false)
    self:addChild(self.entry)

    self.actions = {}
    local bw = math.floor((self.width - pad * 2) / 6)
    for i = 1, 6 do
        local btn = ISButton:new(pad + (i - 1) * bw, self.height - 66, bw - 4, 24, "", self, nil)
        btn:initialise()
        styleButton(btn)
        btn:setVisible(false)
        self:addChild(btn)
        self.actions[i] = btn
    end

    self.lblResult = ISLabel:new(pad, self.height - 34, 18, getText("IGUI_MTD_Army_ResultNone"), COLOR.muted.r, COLOR.muted.g, COLOR.muted.b, 1, UIFont.Small, true)
    self:addChild(self.lblResult)
end

function MTD_TerminalUI.drawRow(list, y, item, alt)
    if not item or not item.item then return y end
    local row = item.item
    local h = list.itemheight
    if alt then list:drawRect(0, y, list:getWidth(), h, 0.15, 0.12, 0.11, 0.10) end
    if list.selected == item.index then
        list:drawRect(0, y, 4, h, 1, COLOR.panelBorder.r, COLOR.panelBorder.g, COLOR.panelBorder.b)
    end
    local title = row.title or ""
    local line2 = row.line2 or ""
    local c = row.color or COLOR.white
    list:drawText(title, 12, y + 2, c.r, c.g, c.b, 1, UIFont.Small)
    list:drawText(line2, 12, y + 18, COLOR.muted.r, COLOR.muted.g, COLOR.muted.b, 1, UIFont.Small)
    return y + h
end

function MTD_TerminalUI:setResult(text, warn)
    self.lblResult:setName(text or "")
    if warn then
        self.lblResult:setColor(COLOR.statusWarn.r, COLOR.statusWarn.g, COLOR.statusWarn.b)
    else
        self.lblResult:setColor(COLOR.muted.r, COLOR.muted.g, COLOR.muted.b)
    end
end

function MTD_TerminalUI:setActions(specs)
    for i = 1, 6 do
        local btn = self.actions[i]
        local spec = specs and specs[i] or nil
        if not spec then
            btn:setVisible(false)
        else
            btn:setVisible(true)
            btn:setTitle(spec.text)
            btn:setEnable(spec.enabled ~= false)
            btn.onclick = spec.fn
        end
    end
end

function MTD_TerminalUI:currentBase()
    local army = MTD.Client.army
    if not army or not army.bases or #army.bases == 0 then return nil, 0 end
    local id = self.baseId or army.selectedId
    for i = 1, #army.bases do
        if army.bases[i].id == id then return army.bases[i], i end
    end
    return army.bases[1], 1
end

function MTD_TerminalUI:selectedRow()
    local row = self.list.items[self.list.selected]
    return row and row.item or nil
end

function MTD_TerminalUI:sendArmy(command, args)
    args = args or {}
    local base = self:currentBase()
    if base and args.baseId == nil then args.baseId = base.id end
    MTD.Client.send(command, args)
end

function MTD_TerminalUI:onTab(button)
    self.page = button.pageId or "overview"
    self.confirmDelete = false
    self:refill()
end

function MTD_TerminalUI:shiftBase(dir)
    local army = MTD.Client.army
    if not army or not army.bases or #army.bases == 0 then return end
    local _, idx = self:currentBase()
    idx = idx + dir
    if idx < 1 then idx = #army.bases end
    if idx > #army.bases then idx = 1 end
    self.baseId = army.bases[idx].id
    MTD.Client.selectedBaseId = self.baseId
    self.confirmDelete = false
    self:sendArmy("RequestArmy", { baseId = self.baseId })
    self:refill()
end

function MTD_TerminalUI:header()
    local base = self:currentBase()
    local status = MTD.Client.status or {}
    local emps = status.emplacements or {}
    if not base then
        self.lblBase:setName(getText("IGUI_MTD_Army_NoBase"))
        self.lblHorde:setName(getText("IGUI_MTD_TermNoBase"))
        self.lblMeta:setName(getText("IGUI_MTD_TermCount", tostring(#emps)))
        return
    end
    local anchor = base.anchor and getText("IGUI_MTD_Army_AnchorOk") or getText("IGUI_MTD_Army_AnchorMissing")
    local flag = ""
    if base.greyed then flag = "  " .. getText("IGUI_MTD_Army_Grey") end
    if base.abandoned then flag = flag .. "  " .. getText("IGUI_MTD_Army_Abandoned") end
    self.lblBase:setName(string.format("%s  %s / %s / %s%s",
        tostring(base.name or base.id),
        getText("IGUI_MTD_Army_Name_" .. tostring(base.rank or "sfc")),
        getText("IGUI_MTD_Army_Name_" .. tostring(base.echelon or "squad")),
        getText("IGUI_MTD_Army_Name_" .. tostring(base.tech or "field")),
        flag))
    if base.hordeActive then
        self.lblHorde:setName(getText("IGUI_MTD_TermHordeActive", tostring(base.hordeWave), tostring(base.hordeSpawned), tostring(base.hordeTarget)))
        self.lblHorde:setColor(COLOR.statusWarn.r, COLOR.statusWarn.g, COLOR.statusWarn.b)
    else
        local hours = math.max(0, math.floor(base.hoursToHorde or 0))
        self.lblHorde:setName(getText("IGUI_MTD_TermHordeEta", tostring(hours), tostring(base.hordeWave or 0)) .. "  " .. anchor)
        self.lblHorde:setColor(COLOR.header.r, COLOR.header.g, COLOR.header.b)
    end
    local radius = tostring(base.radius or "?")
    self.lblMeta:setName(getText("IGUI_MTD_Army_Radius", radius) .. "  " .. getText("IGUI_MTD_TermCount", tostring(self:baseEmpCount(base))))
end

function MTD_TerminalUI:baseEmpCount(base)
    local n = 0
    local emps = (MTD.Client.status and MTD.Client.status.emplacements) or {}
    for i = 1, #emps do
        if self:empMatches(emps[i], base) then n = n + 1 end
    end
    return n
end

function MTD_TerminalUI:empMatches(emp, base)
    if not emp or not base then return false end
    local id = tostring(emp.baseId or "")
    if id == tostring(base.id or "") then return true end
    if id == tostring(base.anchorKey or "") then return true end
    return false
end

function MTD_TerminalUI:add(title, line2, data)
    data = data or {}
    data.title = title
    data.line2 = line2
    self.list:addItem(title, data)
end

function MTD_TerminalUI:refill()
    if not self.list then return end
    self:header()
    self.list:clear()
    local page = self.page or "overview"
    local base = self:currentBase()
    self.entry:setVisible(page == "manage")
    if page == "overview" then self:pageOverview(base)
    elseif page == "works" then self:pageWorks(base)
    elseif page == "squads" then self:pageSquads(base)
    elseif page == "orders" then self:pageOrders(base)
    elseif page == "supply" then self:pageSupply(base)
    elseif page == "ranks" then self:pageRanks(base)
    elseif page == "manage" then self:pageManage(base)
    end
end

function MTD_TerminalUI:pageOverview(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_Prev"), fn = function(t) t:shiftBase(-1) end },
        { text = getText("IGUI_MTD_Army_Next"), fn = function(t) t:shiftBase(1) end },
        { text = getText("IGUI_MTD_Refresh"), fn = function(t) t:sendArmy("RequestArmy", {}) MTD.Client.requestStatus() end },
        { text = getText("IGUI_MTD_Army_Recruit"), fn = function(t) t:recruitSelected() end },
    })
    if not base then
        self:add(getText("IGUI_MTD_Army_NoBase"), getText("IGUI_MTD_Army_NoBaseHint"), {})
    else
        local over = base.overCap and getText("IGUI_MTD_Army_Warn_OverCap", getText("IGUI_MTD_Army_Name_" .. tostring(base.echelon)), tostring(base.squadCap), tostring(base.squadCount)) or getText("IGUI_MTD_Army_CapLine", tostring(base.squadCount), tostring(base.squadCap))
        self:add(getText("IGUI_MTD_Army_OverviewLine", tostring(#(base.squads or {})), tostring(#(base.soldiers or {})), tostring(#(base.training or {}))), over, {})
        if base.warning and base.warning ~= "" then
            self:add(base.warning, "", { color = COLOR.statusWarn })
        end
        local losses = base.losses or {}
        for i = 1, math.min(4, #losses) do
            local row = losses[i]
            self:add(tostring(row.name or "?"), tostring(row.cause or ""), {})
        end
    end
    local nearby = (MTD.Client.army and MTD.Client.army.nearby) or {}
    for i = 1, #nearby do
        local g = nearby[i]
        local names = table.concat(g.names or {}, ", ")
        self:add(names, getText("IGUI_MTD_Army_Rel_" .. tostring(g.relation or "solo")) .. "  " .. getText("IGUI_MTD_Army_Mood_" .. tostring(g.mood or "traveling")), { kind = "group", groupId = g.groupId })
    end
    if #nearby == 0 then
        self:add(getText("IGUI_MTD_Army_NoNearby"), "", {})
    end
end

function MTD_TerminalUI:pageWorks(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_BtnReload"), fn = function(t) t:empCommand("Reload") end },
        { text = getText("IGUI_MTD_BtnRepair"), fn = function(t)
            local emp = t:selectedEmp()
            if not emp then t:setResult(getText("IGUI_MTD_Army_Err_NoTarget"), true) return end
            MTD.Client.send("Repair", { key = emp.key })
        end },
        { text = getText("IGUI_MTD_BtnToggle"), fn = function(t) t:empCommand("ToggleEnabled") end },
        { text = getText("IGUI_MTD_Army_CycleSector"), fn = function(t) t:cycleEmpSector() end },
        { text = getText("IGUI_MTD_Army_Filter"), fn = function(t) t:cycleFilter() end },
    })
    local emps = (MTD.Client.status and MTD.Client.status.emplacements) or {}
    local groups = {}
    local order = {}
    for i = 1, #emps do
        local emp = emps[i]
        if not base or self:empMatches(emp, base) then
            if self:passFilter(emp) then
                local k = tostring(emp.type)
                if not groups[k] then groups[k] = {} order[#order + 1] = k end
                groups[k][#groups[k] + 1] = emp
            end
        end
    end
    table.sort(order)
    for i = 1, #order do
        local k = order[i]
        local def = MTD.getDef(k)
        local name = getText(def and def.displayKey or k)
        self:add(name .. "  x" .. tostring(#groups[k]), "", { kind = "header", color = COLOR.header })
        for j = 1, #groups[k] do
            local emp = groups[k][j]
            local line = string.format("HP %d/%d", emp.health or 0, emp.maxHealth or 0)
            if def and def.ammoType then
                line = line .. string.format("  AMMO %d/%d", emp.ammo or 0, emp.maxAmmo or 0)
            end
            local sec = emp.sector or "ALL"
            line = line .. "  " .. getText("IGUI_MTD_TermSector", MTD.sectorDisplayName and MTD.sectorDisplayName(sec) or sec)
            if emp.enabled == false then line = line .. "  OFF" end
            self:add(name, line, { kind = "emp", emp = emp })
        end
    end
    if #order == 0 then self:add(getText("IGUI_MTD_Army_NoWorks"), "", {}) end
end

function MTD_TerminalUI:passFilter(emp)
    local f = self.empFilter or "all"
    if f == "all" then return true end
    local def = MTD.getDef(emp.type)
    if f == "ammo" then
        return def and def.ammoType and (emp.ammo or 0) <= 0
    end
    if f == "hurt" then
        return (emp.health or 0) < (emp.maxHealth or 1) * 0.99
    end
    if f == "off" then return emp.enabled == false end
    return true
end

function MTD_TerminalUI:cycleFilter()
    local seq = { "all", "ammo", "hurt", "off" }
    local idx = 1
    for i = 1, #seq do if seq[i] == self.empFilter then idx = i end end
    idx = idx + 1
    if idx > #seq then idx = 1 end
    self.empFilter = seq[idx]
    self:setResult(getText("IGUI_MTD_Army_Filter_" .. self.empFilter), false)
    self:refill()
end

function MTD_TerminalUI:selectedEmp()
    local row = self:selectedRow()
    return row and row.emp or nil
end

function MTD_TerminalUI:empCommand(command)
    local emp = self:selectedEmp()
    if not emp then self:setResult(getText("IGUI_MTD_Army_Err_NoTarget"), true) return end
    local args = { key = emp.key }
    if command == "Reload" then args.amount = 30 end
    MTD.Client.send(command, args)
    MTD.Client.requestStatus()
end

function MTD_TerminalUI:cycleEmpSector()
    local emp = self:selectedEmp()
    if not emp then self:setResult(getText("IGUI_MTD_Army_Err_NoTarget"), true) return end
    local order = MTD.SECTOR_ORDER or { "ALL", "N", "E", "S", "W" }
    local idx = 1
    for i = 1, #order do if order[i] == (emp.sector or "ALL") then idx = i end end
    idx = idx + 1
    if idx > #order then idx = 1 end
    MTD.Client.send("SetSector", { key = emp.key, sector = order[idx] })
    MTD.Client.requestStatus()
end

function MTD_TerminalUI:pageSquads(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_CycleSector"), fn = function(t) t:cycleSquadSector() end },
        { text = getText("IGUI_MTD_Army_CycleRole"), fn = function(t) t:cycleRole() end },
        { text = getText("IGUI_MTD_Army_CancelTrain"), fn = function(t) t:cancelTrain() end },
    })
    if not base then self:add(getText("IGUI_MTD_Army_NoBase"), "", {}) return end
    local squads = base.squads or {}
    for i = 1, #squads do
        local q = squads[i]
        local order = q.orderKind and getText("IGUI_MTD_Army_Ord_" .. q.orderKind) or getText("IGUI_MTD_Army_Ord_garrison")
        local line = getText("IGUI_MTD_Army_Role_" .. tostring(q.role or "combat"))
            .. "  " .. getText("IGUI_MTD_TermSector", MTD.sectorDisplayName(q.homeSector or q.sector or "ALL"))
            .. "  " .. order
            .. "  " .. tostring(q.count or 0)
            .. "  " .. getText("IGUI_MTD_Army_Casualties", tostring(q.casualties or 0))
        self:add(q.name or q.id, line, { kind = "squad", squad = q })
    end
    if #squads == 0 then self:add(getText("IGUI_MTD_Army_NoSquad"), "", {}) end
    local soldiers = base.soldiers or {}
    for i = 1, #soldiers do
        local s = soldiers[i]
        local stats = s.stats or {}
        local traitText = {}
        for ti = 1, #(s.traits or {}) do
            traitText[#traitText + 1] = getText("IGUI_MTD_Army_Trait_" .. tostring(s.traits[ti]))
        end
        local traits = table.concat(traitText, ",")
        local line = getText("IGUI_MTD_Army_Prof_" .. tostring(s.profession or "unemployed"))
            .. "  " .. getText("IGUI_MTD_Army_Band_" .. tostring(s.band or "low"))
            .. " " .. tostring(s.stress or 0)
            .. "  HP" .. tostring(s.health or 0)
        if s.injured then line = line .. "  " .. getText("IGUI_MTD_Army_Injured") end
        if s.infected then line = line .. "  " .. getText("IGUI_MTD_Army_Infected") end
        line = line .. "  " .. tostring(s.weapon or "") .. " / " .. tostring(s.tool or "")
        line = line .. string.format("  STR%d FIT%d AIM%d", stats.strength or 0, stats.fitness or 0, stats.aiming or 0)
        if traits ~= "" then line = line .. "  " .. traits end
        self:add(tostring(s.name) .. "  " .. getText("IGUI_MTD_Army_State_" .. tostring(s.state or "soldier")), line, { kind = "soldier", soldier = s })
    end
    local training = base.training or {}
    for i = 1, #training do
        local e = training[i]
        local why = ""
        if e.paused == "gear" then
            why = getText("IGUI_MTD_Army_Err_TrainGear", tostring(e.guns or 0), tostring(e.bands or 0))
        elseif e.paused == "cap" then
            why = getText("IGUI_MTD_Army_Err_CapBlock")
        else
            why = getText("IGUI_MTD_Army_TrainLeft", string.format("%.1f", e.remaining or 0))
        end
        self:add(getText("IGUI_MTD_Army_Training", tostring(e.soldierId)), why, { kind = "train", train = e })
    end
end

function MTD_TerminalUI:selectedSquad()
    local row = self:selectedRow()
    if row and row.kind == "squad" and row.squad then
        self.squadId = row.squad.id
        return row.squad
    end
    local base = self:currentBase()
    if not base or not base.squads then return nil end
    if self.squadId then
        for i = 1, #base.squads do
            if base.squads[i].id == self.squadId then return base.squads[i] end
        end
    end
    return base.squads[1]
end

function MTD_TerminalUI:cycleSquadSector()
    local squad = self:selectedSquad()
    if not squad then self:setResult(getText("IGUI_MTD_Army_Err_NoSquad"), true) return end
    local order = MTD.SECTOR_DIR_KEYS or { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
    local idx = 1
    for i = 1, #order do if order[i] == (squad.homeSector or "N") then idx = i end end
    idx = idx + 1
    if idx > #order then idx = 1 end
    self:sendArmy("ArmySetSector", { squadId = squad.id, sector = order[idx] })
end

function MTD_TerminalUI:cycleRole()
    local row = self:selectedRow()
    if not row or not row.soldier then self:setResult(getText("IGUI_MTD_Army_Err_NoTarget"), true) return end
    local idx = 1
    for i = 1, #ROLES do if ROLES[i] == row.soldier.role then idx = i end end
    idx = idx + 1
    if idx > #ROLES then idx = 1 end
    self:sendArmy("ArmySetRole", { soldierId = row.soldier.id, role = ROLES[idx] })
end

function MTD_TerminalUI:cancelTrain()
    local row = self:selectedRow()
    local id = row and row.soldier and row.soldier.id or nil
    if row and row.train then id = row.train.soldierId end
    if not id then self:setResult(getText("IGUI_MTD_Army_Err_NoTarget"), true) return end
    self:sendArmy("ArmyCancelTrain", { soldierId = id })
end

function MTD_TerminalUI:pageOrders(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_Issue"), fn = function(t) t:issueOrder(false) end },
        { text = getText("IGUI_MTD_Army_IssueDrive"), fn = function(t) t:issueOrder(true) end },
    })
    local squad = self:selectedSquad()
    local squadName = squad and (squad.name or squad.id) or getText("IGUI_MTD_Army_Err_NoSquad")
    self:add(getText("IGUI_MTD_Army_OrderTarget", squadName), getText("IGUI_MTD_Army_WalkForage"), { kind = "hint" })
    local squads = base and base.squads or {}
    for i = 1, #squads do
        local q = squads[i]
        self:add(q.name or q.id, getText("IGUI_MTD_Army_Role_" .. tostring(q.role or "combat")), { kind = "squad", squad = q })
    end
    for i = 1, #ORDERS do
        local id = ORDERS[i]
        self:add(getText("IGUI_MTD_Army_Ord_" .. id), getText("IGUI_MTD_Army_OrdHelp_" .. id), { kind = "order", order = id, squad = squad })
    end
end

function MTD_TerminalUI:issueOrder(drive)
    local row = self:selectedRow()
    local kind = row and row.order or nil
    if not kind then self:setResult(getText("IGUI_MTD_Army_Err_NoOrder"), true) return end
    local squad = self:selectedSquad()
    if not squad then self:setResult(getText("IGUI_MTD_Army_Err_NoSquad"), true) return end
    local player = getSpecificPlayer(0) or getPlayer()
    local args = { squadId = squad.id, kind = kind, drive = (drive and kind == "collect") and true or false }
    if kind == "support" and player and player.getX then
        args.x = player:getX()
        args.y = player:getY()
        args.z = player:getZ()
    end
    self:sendArmy("ArmyOrder", args)
end

function MTD_TerminalUI:pageSupply(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_Deposit"), fn = function(t) t:supplyMove("deposit") end },
        { text = getText("IGUI_MTD_Army_Withdraw"), fn = function(t) t:supplyMove("withdraw") end },
        { text = getText("IGUI_MTD_Army_Auto"), fn = function(t) t:sendArmy("ArmySupply", { mode = "auto" }) end },
        { text = getText("IGUI_MTD_Army_Allocate"), fn = function(t) t:sendArmy("ArmySupply", { mode = "run" }) end },
    })
    if not base then self:add(getText("IGUI_MTD_Army_NoBase"), "", {}) return end
    local crateLine = getText("IGUI_MTD_Army_CrateCount", tostring(base.supplyCrates or 0))
    if base.supplyUnloaded then crateLine = crateLine .. "  " .. getText("IGUI_MTD_Army_Err_CrateUnloaded") end
    if (base.supplyCrates or 0) == 0 then crateLine = crateLine .. "  " .. getText("IGUI_MTD_Army_Err_NoCrate") end
    self:add(crateLine, getText("IGUI_MTD_Army_PendingLoot", tostring(base.pendingLoot or 0)), {})
    if base.autoLogistics then self:add(getText("IGUI_MTD_Army_AutoOn"), "", {}) end
    local supply = base.supply or {}
    for i = 1, #supply do
        local row = supply[i]
        self:add(tostring(row.fullType), tostring(row.count), { kind = "item", fullType = row.fullType })
    end
    if #supply == 0 then self:add(getText("IGUI_MTD_Army_EmptySupply"), "", {}) end
    local shorts = base.shortages or {}
    for i = 1, #shorts do
        local row = shorts[i]
        self:add(getText("IGUI_MTD_Army_Err_Short", tostring(row.fullType), tostring(row.need or 0), tostring(row.have or 0)), "", { color = COLOR.statusWarn })
    end
end

function MTD_TerminalUI:supplyMove(mode)
    local row = self:selectedRow()
    if not row or not row.fullType then self:setResult(getText("IGUI_MTD_Army_Err_NoItem"), true) return end
    self:sendArmy("ArmySupply", { mode = mode, fullType = row.fullType, count = 20 })
end

function MTD_TerminalUI:pageRanks(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_UpRank"), fn = function(t) t:sendArmy("ArmyPromote", { track = "rank" }) end },
        { text = getText("IGUI_MTD_Army_UpEchelon"), fn = function(t) t:sendArmy("ArmyPromote", { track = "echelon" }) end },
        { text = getText("IGUI_MTD_Army_UpTech"), fn = function(t) t:sendArmy("ArmyPromote", { track = "tech" }) end },
        { text = getText("IGUI_MTD_Army_CapToggle"), fn = function(t) t:sendArmy("ArmyCap", {}) end },
    })
    if not base then self:add(getText("IGUI_MTD_Army_NoBase"), "", {}) return end
    self:add(getText("IGUI_MTD_Army_Merit", tostring(base.merit or 0)), "", { color = COLOR.header })
    local function costLine(nextId, cost)
        if not nextId then return getText("IGUI_MTD_Army_Err_Max") end
        return getText("IGUI_MTD_Army_Next", getText("IGUI_MTD_Army_Name_" .. nextId), tostring(cost or 0))
    end
    self:add(getText("IGUI_MTD_Army_Name_" .. tostring(base.rank)), costLine(base.nextRank, base.rankCost), {})
    self:add(getText("IGUI_MTD_Army_Name_" .. tostring(base.echelon)), costLine(base.nextEchelon, base.echelonCost), {})
    self:add(getText("IGUI_MTD_Army_Name_" .. tostring(base.tech)), costLine(base.nextTech, base.techCost), {})
    local cap = base.enforceCap and getText("IGUI_MTD_Army_CapOn") or getText("IGUI_MTD_Army_CapOff")
    self:add(cap, getText("IGUI_MTD_Army_CapLine", tostring(base.squadCount), tostring(base.squadCap)), {})
    local arms = base.armament or {}
    for i = 1, #arms do
        local tier = arms[i]
        local state = tier.unlocked and getText("IGUI_MTD_Army_Unlocked") or getText("IGUI_MTD_Army_Locked")
        local types = table.concat(tier.types or {}, ", ")
        self:add(getText("IGUI_MTD_Army_Tier_" .. tier.id) .. "  " .. state,
            getText("IGUI_MTD_Army_TierNeed", getText("IGUI_MTD_Army_Name_" .. tostring(tier.echelon)), getText("IGUI_MTD_Army_Name_" .. tostring(tier.tech))) .. "  " .. types,
            {})
    end
end

function MTD_TerminalUI:pageManage(base)
    local ui = self
    self:setActions({
        { text = getText("IGUI_MTD_Army_Rename"), fn = function(t) t:doRename() end },
        { text = getText("IGUI_MTD_Army_Abandon"), fn = function(t) t:sendArmy("ArmyAbandon", {}) end },
        { text = getText("IGUI_MTD_Army_Reactivate"), fn = function(t) t:sendArmy("ArmyReactivate", {}) end },
        { text = getText("IGUI_MTD_Army_Delete"), fn = function(t) t:doDelete() end },
        { text = getText("IGUI_MTD_Army_Prev"), fn = function(t) t:shiftBase(-1) end },
        { text = getText("IGUI_MTD_Army_Next"), fn = function(t) t:shiftBase(1) end },
    })
    if not base then self:add(getText("IGUI_MTD_Army_NoBase"), "", {}) return end
    self:add(getText("IGUI_MTD_Army_Radius", tostring(base.radius or "?")), getText("IGUI_MTD_Army_RadiusNote"), {})
    self:add(getText("IGUI_MTD_Army_MapNote"), "", {})
    local mp = MTD.Client.army and MTD.Client.army.multiplayer
    if mp then
        self:add(getText("IGUI_MTD_Army_Commander", base.commander ~= "" and base.commander or getText("IGUI_MTD_Army_NoCommander")), "", {})
        local members = base.members or {}
        if #members == 0 then
            self:add(getText("IGUI_MTD_Army_NoMembers"), "", {})
        else
            self:add(getText("IGUI_MTD_Army_Members", table.concat(members, ", ")), "", {})
        end
    end
    self:add(getText("IGUI_MTD_Army_DeleteHint", tostring(#(base.soldiers or {})), tostring(#(base.training or {})), tostring(base.pendingLoot or 0)), "", {})
end

function MTD_TerminalUI:doRename()
    local name = self.entry:getText() or ""
    self:sendArmy("ArmyRename", { name = name })
end

function MTD_TerminalUI:doDelete()
    if not self.confirmDelete then
        self.confirmDelete = true
        self:setResult(getText("IGUI_MTD_Army_DeleteAsk"), true)
        return
    end
    self.confirmDelete = false
    self:sendArmy("ArmyDelete", { confirm = true })
end

function MTD_TerminalUI:recruitSelected()
    local row = self:selectedRow()
    if not row or not row.groupId then
        local nearby = MTD.Client.army and MTD.Client.army.nearby or {}
        if nearby[1] then row = { groupId = nearby[1].groupId } end
    end
    if not row or not row.groupId then self:setResult(getText("IGUI_MTD_Army_Err_NoGroup"), true) return end
    self:sendArmy("ArmyRecruit", { groupId = row.groupId })
end

function MTD_TerminalUI:populate(status)
    self:refill()
end

function MTD_TerminalUI:onArmy(payload)
    if payload and payload.selectedId and not self.baseId then
        self.baseId = payload.selectedId
    end
    if self.baseId then MTD.Client.selectedBaseId = self.baseId end
    if payload and payload.reason and payload.reason ~= "" then
        self:setResult(payload.reason, payload.ok == false)
    elseif payload and payload.bases then
        local base = self:currentBase()
        if base and base.warning and base.warning ~= "" then
            self:setResult(base.warning, true)
        end
    end
    self:refill()
end

function MTD_TerminalUI:prerender()
    ISCollapsableWindow.prerender(self)
    self:drawRect(0, 0, self.width, self.height, COLOR.panelBg.a, COLOR.panelBg.r, COLOR.panelBg.g, COLOR.panelBg.b)
    self:drawRectBorder(0, 0, self.width, self.height, COLOR.panelBorder.a, COLOR.panelBorder.r, COLOR.panelBorder.g, COLOR.panelBorder.b)
end

function MTD_TerminalUI:close()
    self:setVisible(false)
    self:removeFromUIManager()
    MTD_TerminalUI.instance = nil
end

function MTD_TerminalUI:new(x, y, w, h)
    local o = ISCollapsableWindow.new(self, x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.backgroundColor = COLOR.panelBg
    o.borderColor = COLOR.panelBorder
    o.resizable = false
    return o
end

function MTD.Client.openTerminal()
    local player = getSpecificPlayer(0) or getPlayer()
    local has = false
    if MTD.playerHasPortableTerminal then
        has = MTD.playerHasPortableTerminal(player)
    else
        has = MTD.Client.playerHasPortableTerminal(player)
    end
    if not has then
        local text = getText("IGUI_MTD_NeedPortableTerminal")
        if not text or text == "IGUI_MTD_NeedPortableTerminal" then
            text = getText("IGUI_MTD_Army_NeedTerminal")
        end
        if player and HaloTextHelper and HaloTextHelper.addBadText then
            HaloTextHelper.addBadText(player, text)
        elseif player and player.Say then
            player:Say(text)
        end
        return
    end
    MTD.Client.requestStatus()
    MTD.Client.send("RequestArmy", {})
    if MTD_TerminalUI.instance then
        MTD_TerminalUI.instance:populate(MTD.Client.status)
        MTD_TerminalUI.instance:setVisible(true)
        MTD_TerminalUI.instance:addToUIManager()
        return
    end
    local w, h = 780, 640
    local ui = MTD_TerminalUI:new((getCore():getScreenWidth() - w) / 2, (getCore():getScreenHeight() - h) / 2, w, h)
    ui:initialise()
    ui:addToUIManager()
    ui:setVisible(true)
    ui:populate(MTD.Client.status)
    MTD_TerminalUI.instance = ui
end

MTD.Client.onArmyStatus = function(payload)
    MTD.Client.army = payload
    if MTD_TerminalUI.instance then
        MTD_TerminalUI.instance:onArmy(payload)
    end
end

MTD_ArmyTalk = ISCollapsableWindow:derive("MTD_ArmyTalk")
MTD_ArmyTalk.instance = nil

function MTD_ArmyTalk:initialise()
    ISCollapsableWindow.initialise(self)
    self.title = getText("IGUI_MTD_Army_TalkTitle")
end

function MTD_ArmyTalk:createChildren()
    ISCollapsableWindow.createChildren(self)
    self.lbl = ISLabel:new(10, 30, 20, "", COLOR.white.r, COLOR.white.g, COLOR.white.b, 1, UIFont.Small, true)
    self:addChild(self.lbl)
    self.btnYes = ISButton:new(10, 90, 140, 26, getText("IGUI_MTD_Army_Recruit"), self, MTD_ArmyTalk.onYes)
    self.btnYes:initialise()
    styleButton(self.btnYes)
    self:addChild(self.btnYes)
    self.btnNo = ISButton:new(160, 90, 140, 26, getText("IGUI_MTD_Army_Later"), self, MTD_ArmyTalk.onNo)
    self.btnNo:initialise()
    styleButton(self.btnNo)
    self:addChild(self.btnNo)
end

function MTD_ArmyTalk:setTalk(payload)
    self.payload = payload
    local names = table.concat(payload.names or {}, ", ")
    local line = getText("IGUI_MTD_Army_Line",
        names,
        getText("IGUI_MTD_Army_Rel_" .. tostring(payload.relation or "solo")),
        tostring(payload.count or 1),
        getText("IGUI_MTD_Army_Mood_" .. tostring(payload.mood or "traveling")))
    self.lbl:setName(line)
end

function MTD_ArmyTalk:onYes()
    local payload = self.payload or {}
    local baseId = nil
    if MTD_TerminalUI.instance then
        local base = MTD_TerminalUI.instance:currentBase()
        if base then baseId = base.id end
    end
    if not baseId and MTD.Client.army then baseId = MTD.Client.army.selectedId end
    MTD.Client.send("ArmyRecruit", { groupId = payload.groupId, baseId = baseId })
    self:close()
end

function MTD_ArmyTalk:onNo()
    self:close()
end

function MTD_ArmyTalk:close()
    self:setVisible(false)
    self:removeFromUIManager()
    MTD_ArmyTalk.instance = nil
end

function MTD_ArmyTalk:new(x, y, w, h)
    local o = ISCollapsableWindow.new(self, x, y, w, h)
    setmetatable(o, self)
    self.__index = self
    o.backgroundColor = COLOR.panelBg
    o.borderColor = COLOR.panelBorder
    o.resizable = false
    return o
end

local function showTalk(payload)
    if not payload or not payload.groupId then return end
    if MTD_ArmyTalk.instance and MTD_ArmyTalk.instance.payload and MTD_ArmyTalk.instance.payload.groupId == payload.groupId and MTD_ArmyTalk.instance:isVisible() then
        return
    end
    if not MTD_ArmyTalk.instance then
        local ui = MTD_ArmyTalk:new(80, 80, 460, 140)
        ui:initialise()
        ui:addToUIManager()
        MTD_ArmyTalk.instance = ui
    end
    MTD_ArmyTalk.instance:setTalk(payload)
    MTD_ArmyTalk.instance:setVisible(true)
    MTD_ArmyTalk.instance:addToUIManager()
end

MTD.Client.onArmyTalk = showTalk

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= MTD.MOD_ID then return end
    args = args or {}
    if command == "ArmyStatus" and MTD.Client.onArmyStatus then
        MTD.Client.onArmyStatus(args)
    elseif command == "ArmyTalk" and MTD.Client.onArmyTalk then
        MTD.Client.onArmyTalk(args)
    elseif command == "Notify" and MTD_TerminalUI.instance and args.text then
        MTD_TerminalUI.instance:setResult(args.text, false)
    end
end)

if MTD.Client.addStatusListener then
    MTD.Client.addStatusListener(function(status)
        if MTD_TerminalUI.instance then
            MTD_TerminalUI.instance:populate(status)
        end
    end)
end

print("[MilitaryTowerDefense] MTD_TerminalUI loaded")
