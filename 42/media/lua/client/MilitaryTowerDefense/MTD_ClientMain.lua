if isServer() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Tracers"
require "MilitaryTowerDefense/MTD_StatusOverlay"
require "MilitaryTowerDefense/MTD_AmmoLabel"
require "MilitaryTowerDefense/MTD_HitFeedback"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.Client = MTD.Client or {
    status = { emplacements = {}, bases = {}, worldAgeHours = 0 },
    _statusListeners = {},
}

require "MilitaryTowerDefense/MTD_TempLight"

function MTD.Client.addStatusListener(fn)
    if not fn then return end
    MTD.Client._statusListeners = MTD.Client._statusListeners or {}
    table.insert(MTD.Client._statusListeners, fn)
end

function MTD.Client.fireStatus(status)
    MTD.Client.status = status or MTD.Client.status
    local list = MTD.Client._statusListeners or {}
    for i = 1, #list do
        list[i](MTD.Client.status)
    end
end

function MTD.Client.send(command, args)
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then return end
    args = args or {}
    if isClient() then
        sendClientCommand(player, MTD.MOD_ID, command, args)
    else
        if MTD.clientCommandLocal then
            MTD.clientCommandLocal(command, player, args)
            if MTD._lastStatus then
                MTD.Client.fireStatus(MTD._lastStatus)
            end
        end
    end
end

function MTD.Client.requestStatus()
    MTD.Client.send("RequestStatus", {})
    if not isClient() and MTD.getData then
        MTD.Client.send("RequestStatus", {})
    end
end

local function showNotify(text)
    local player = getSpecificPlayer(0) or getPlayer()
    if not player or not text then return end
    if HaloTextHelper and HaloTextHelper.addGoodText then
        HaloTextHelper.addGoodText(player, text)
    elseif player.Say then
        player:Say(text)
    end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module ~= MTD.MOD_ID then return end
    args = args or {}
    if command == "Status" then
        MTD.Client.fireStatus(args)
    elseif command == "Notify" then
        showNotify(args.text)
    elseif command == "DeployResult" then
        if not args.ok then
            local text = MTD.Client.deployFailText and MTD.Client.deployFailText(args.err) or nil
            showNotify(text or getText("IGUI_MTD_DeployFail", tostring(args.err or "")))
        end
    elseif command == "Tracer" then
        if MTD.Client.addTracer then
            MTD.Client.addTracer(args)
        end
    elseif command == "EmpState" then
        if MTD.Client.applyEmpState then
            MTD.Client.applyEmpState(args)
        end
    elseif command == "ZombieHit" then
        if MTD.Client.addZombieHit then
            MTD.Client.addZombieHit(args)
        end
    elseif command == "HealthBar" then
        if MTD.Client.addHealthBar then
            MTD.Client.addHealthBar(args)
        end
    elseif command == "TempLight" then
        if MTD.Client.addTempLight then
            MTD.Client.addTempLight(args)
        end
    end
end)

local function onKeyPressed(key)
    if Keyboard and Keyboard.KEY_F8 and key == Keyboard.KEY_F8 then
        if MTD.Client.tryOpenPortableTerminal then
            MTD.Client.tryOpenPortableTerminal()
        elseif MTD.Client.openTerminal then
            MTD.Client.openTerminal()
        end
    end
end
Events.OnKeyPressed.Add(onKeyPressed)

print("[MilitaryTowerDefense] MTD_ClientMain loaded (0.1.25)")
