if isServer() then return end

require "ISUI/ISCollapsableWindow"
require "ISUI/ISButton"
require "ISUI/ISLabel"
require "ISUI/ISScrollingListBox"
require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Military terminal palette (aligned with SimpleAdminMenu_cn)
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

MTD_TerminalUI = ISCollapsableWindow:derive("MTD_TerminalUI")
MTD_TerminalUI.instance = nil

function MTD_TerminalUI:initialise()
    ISCollapsableWindow.initialise(self)
    self.title = getText("IGUI_MTD_TerminalTitle")
end

function MTD_TerminalUI:createChildren()
    ISCollapsableWindow.createChildren(self)
    local pad = 10
    local y = 30
    self.lblHorde = ISLabel:new(pad, y, 20, "", COLOR.header.r, COLOR.header.g, COLOR.header.b, COLOR.header.a, UIFont.Medium, true)
    self:addChild(self.lblHorde)
    y = y + 24
    self.lblMeta = ISLabel:new(pad, y, 18, "", COLOR.muted.r, COLOR.muted.g, COLOR.muted.b, COLOR.muted.a, UIFont.Small, true)
    self:addChild(self.lblMeta)
    y = y + 22

    self.list = ISScrollingListBox:new(pad, y, self.width - pad * 2, self.height - y - 70)
    self.list:initialise()
    self.list:instantiate()
    self.list.itemheight = 46
    self.list.font = UIFont.Small
    self.list.drawBorder = true
    self.list.backgroundColor = { r = 0.06, g = 0.06, b = 0.07, a = 0.95 }
    self.list.borderColor = COLOR.panelBorder
    self.list.doDrawItem = MTD_TerminalUI.drawEmpItem
    self:addChild(self.list)

    local by = self.height - 55
    self.btnRefresh = ISButton:new(pad, by, 90, 28, getText("IGUI_MTD_Refresh"), self, MTD_TerminalUI.onRefresh)
    self.btnRefresh:initialise()
    self.btnRefresh.backgroundColor = { r = 0.14, g = 0.138, b = 0.13, a = 1 }
    self.btnRefresh.borderColor = COLOR.panelBorder
    self:addChild(self.btnRefresh)

    self.btnReload = ISButton:new(pad + 100, by, 90, 28, getText("IGUI_MTD_BtnReload"), self, MTD_TerminalUI.onReload)
    self.btnReload:initialise()
    self.btnReload.backgroundColor = { r = 0.14, g = 0.138, b = 0.13, a = 1 }
    self.btnReload.borderColor = COLOR.panelBorder
    self:addChild(self.btnReload)

    self.btnToggle = ISButton:new(pad + 200, by, 90, 28, getText("IGUI_MTD_BtnToggle"), self, MTD_TerminalUI.onToggle)
    self.btnToggle:initialise()
    self.btnToggle.backgroundColor = { r = 0.08, g = 0.14, b = 0.10, a = 1 }
    self.btnToggle.borderColor = { r = 0.35, g = 0.82, b = 0.42, a = 1 }
    self:addChild(self.btnToggle)
end

function MTD_TerminalUI.drawEmpItem(list, y, item, alt)
    if not item or not item.item then return y end
    local emp = item.item
    local def = MTD.getDef(emp.type)
    local name = getText(def and def.displayKey or emp.type)
    local h = list.itemheight
    if alt then
        list:drawRect(0, y, list:getWidth(), h, 0.15, 0.12, 0.11, 0.10)
    end
    if list.selected == item.index then
        list:drawRect(0, y, 4, h, 1, COLOR.panelBorder.r, COLOR.panelBorder.g, COLOR.panelBorder.b)
    end
    local led = COLOR.statusOff
    if emp.broadcasting then
        led = COLOR.statusWarn
    elseif emp.enabled == false then
        led = COLOR.statusOff
    elseif (emp.ammo or 0) == 0 and def and def.ammoType then
        led = COLOR.danger
    elseif (emp.health or 0) < (emp.maxHealth or 1) * 0.35 then
        led = COLOR.statusWarn
    else
        led = COLOR.statusOk
    end
    list:drawRect(12, y + 14, 10, 10, 1, led.r, led.g, led.b)
    list:drawText(name, 30, y + 4, COLOR.white.r, COLOR.white.g, COLOR.white.b, 1, UIFont.Small)
    local line2 = string.format("HP %d/%d", emp.health or 0, emp.maxHealth or 0)
    if def and def.ammoType then
        line2 = line2 .. string.format("  AMMO %d/%d", emp.ammo or 0, emp.maxAmmo or 0)
    end
    local ur = emp.upReinforced or 0
    local ua = emp.upAmmoRack or 0
    local uo = emp.upOptics or 0
    if ur > 0 or ua > 0 or uo > 0 then
        line2 = line2 .. string.format("  UP R%d/A%d/O%d", ur, ua, uo)
    end
    if def and def.layer == "kill" then
        local sec = emp.sector or "ALL"
        local secName = MTD.sectorDisplayName and MTD.sectorDisplayName(sec) or tostring(sec)
        line2 = line2 .. "  " .. getText("IGUI_MTD_TermSector", secName)
    end
    if emp.owner then line2 = line2 .. "  @" .. tostring(emp.owner) end
    list:drawText(line2, 30, y + 20, COLOR.muted.r, COLOR.muted.g, COLOR.muted.b, 1, UIFont.Small)
    return y + h
end

function MTD_TerminalUI:populate(status)
    status = status or MTD.Client.status or {}
    self.list:clear()
    local emps = status.emplacements or {}
    table.sort(emps, function(a, b)
        return tostring(a.type) < tostring(b.type)
    end)
    for _, emp in ipairs(emps) do
        self.list:addItem(emp.type, emp)
    end

    local bases = status.bases or {}
    local base = bases[1]
    if base then
        if base.hordeActive then
            self.lblHorde:setName(getText("IGUI_MTD_TermHordeActive", tostring(base.hordeWave), tostring(base.hordeSpawned), tostring(base.hordeTarget)))
            self.lblHorde:setColor(COLOR.statusWarn.r, COLOR.statusWarn.g, COLOR.statusWarn.b)
        else
            local hours = math.max(0, math.floor(base.hoursToHorde or 0))
            self.lblHorde:setName(getText("IGUI_MTD_TermHordeEta", tostring(hours), tostring(base.hordeWave or 0)))
            self.lblHorde:setColor(COLOR.header.r, COLOR.header.g, COLOR.header.b)
        end
        local attr = base.attractorOn and getText("IGUI_MTD_TermAttrOn", tostring(base.attractorBy or "?")) or getText("IGUI_MTD_TermAttrOff")
        self.lblMeta:setName(attr .. "  |  " .. getText("IGUI_MTD_TermCount", tostring(#emps)))
    else
        self.lblHorde:setName(getText("IGUI_MTD_TermNoBase"))
        self.lblHorde:setColor(COLOR.muted.r, COLOR.muted.g, COLOR.muted.b)
        self.lblMeta:setName(getText("IGUI_MTD_TermCount", tostring(#emps)))
    end
end

function MTD_TerminalUI:onRefresh()
    MTD.Client.requestStatus()
end

function MTD_TerminalUI:selectedEmp()
    local row = self.list.items[self.list.selected]
    return row and row.item or nil
end

function MTD_TerminalUI:onReload()
    local emp = self:selectedEmp()
    if not emp then return end
    MTD.Client.send("Reload", { key = emp.key, amount = 30 })
    MTD.Client.requestStatus()
end

function MTD_TerminalUI:onToggle()
    local emp = self:selectedEmp()
    if not emp then return end
    MTD.Client.send("ToggleEnabled", { key = emp.key })
    MTD.Client.requestStatus()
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
    MTD.Client.requestStatus()
    if MTD_TerminalUI.instance then
        MTD_TerminalUI.instance:populate(MTD.Client.status)
        MTD_TerminalUI.instance:setVisible(true)
        MTD_TerminalUI.instance:addToUIManager()
        return
    end
    local w, h = 520, 420
    local ui = MTD_TerminalUI:new((getCore():getScreenWidth() - w) / 2, (getCore():getScreenHeight() - h) / 2, w, h)
    ui:initialise()
    ui:addToUIManager()
    ui:setVisible(true)
    ui:populate(MTD.Client.status)
    MTD_TerminalUI.instance = ui
end

MTD.Client.addStatusListener(function(status)
    if MTD_TerminalUI.instance then
        MTD_TerminalUI.instance:populate(status)
    end
end)

print("[MilitaryTowerDefense] MTD_TerminalUI loaded (0.1.31)")
