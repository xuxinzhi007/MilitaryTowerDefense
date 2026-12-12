if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Persistence"
require "MilitaryTowerDefense/MTD_Base"
require "MilitaryTowerDefense/MTD_Emplacement"
require "MilitaryTowerDefense/MTD_Physics"
require "MilitaryTowerDefense/MTD_Combat"
require "MilitaryTowerDefense/MTD_Horde"
require "MilitaryTowerDefense/MTD_Attractor"
require "MilitaryTowerDefense/MTD_Delay"
require "MilitaryTowerDefense/MTD_Sense"
require "MilitaryTowerDefense/MTD_Upgrade"
require "MilitaryTowerDefense/MTD_Systems"
require "MilitaryTowerDefense/MTD_NPCApi"
require "MilitaryTowerDefense/MTD_ArmyConfig"
require "MilitaryTowerDefense/MTD_ArmySupply"
require "MilitaryTowerDefense/MTD_ArmyNPCAdapter"
require "MilitaryTowerDefense/MTD_ArmyOrders"
require "MilitaryTowerDefense/MTD_Survivors"
require "MilitaryTowerDefense/MTD_Army"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function statusPayload()
    local data = MTD.getData()
    local list = {}
    for _, emp in pairs(data.emplacements) do
        table.insert(list, {
            key = emp.key,
            type = emp.type,
            x = emp.x, y = emp.y, z = emp.z,
            ammo = emp.ammo,
            maxAmmo = emp.maxAmmo,
            health = math.floor(emp.health or 0),
            maxHealth = emp.maxHealth,
            enabled = emp.enabled and true or false,
            broadcasting = emp.broadcasting and true or false,
            claymoreArmed = emp.claymoreArmed,
            stopReason = emp._stopReason,
            owner = emp.owner,
            baseId = emp.baseId,
            upReinforced = emp.upReinforced or 0,
            upAmmoRack = emp.upAmmoRack or 0,
            upOptics = emp.upOptics or 0,
            sector = emp.sector or "ALL",
        })
    end
    local bases = {}
    local nowH = MTD.worldAgeHours()
    for _, b in pairs(data.bases) do
        table.insert(bases, {
            id = b.id,
            x = b.x, y = b.y, z = b.z,
            nextHordeAtHours = b.nextHordeAtHours,
            hoursToHorde = (b.nextHordeAtHours or nowH) - nowH,
            warningSent = b.warningSent,
            hordeActive = b.hordeActive,
            hordeWave = b.hordeWave,
            hordeSpawned = b.hordeSpawned,
            hordeTarget = b.hordeTarget,
            -- 0.1.19: side the current horde comes from (1..8), once known.
            hordeDir = (b.hordeActive and b.hordeDirAnnounced) and b.hordeDir or nil,
            attractorOn = b.attractorOn,
            attractorBy = b.attractorBy,
            periodicEnabled = MTD.getSandbox().EnablePeriodicHorde ~= false,
        })
        if MTD.Base and MTD.Base.fillStatus then
            MTD.Base.fillStatus(bases[#bases], b)
        end
    end
    return { emplacements = list, bases = bases, worldAgeHours = nowH }
end
MTD.statusPayload = statusPayload

-- 0.1.9: push status to clients when horde / attractor state changes, so the
-- horde panel does not wait for the next periodic request.
function MTD.pushStatusToClients()
    local payload = statusPayload()
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "Status", payload)
            end
        end
    else
        MTD._lastStatus = payload
        if MTD.Client and MTD.Client.fireStatus then
            MTD.Client.fireStatus(payload)
        end
    end
end

local function handleCommand(module, command, player, args)
    if module ~= MTD.MOD_ID then return end
    args = args or {}

    if command == "RequestStatus" then
        local payload = statusPayload()
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "Status", payload)
        else
            MTD._lastStatus = payload
            if MTD.onLocalStatus then MTD.onLocalStatus(payload) end
        end
        return
    end

    if command == "Deploy" then
        local ok, err = MTD.deployFromPlayer(player, args.type, args.x, args.y, args.z, args.north)
        -- Multiplayer shows DeployResult on the client. Single player does not send that packet.
        if not ok and not isServer() then
            local text = nil
            if tostring(err) == "not_deployable" then
                text = getText("IGUI_MTD_TerminalNotDeployable")
            elseif tostring(err) == "outside_base" then
                text = getText("IGUI_MTD_SupplyOutsideBase")
            end
            if text then MTD.notifyPlayer(player, text) end
        end
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "DeployResult", { ok = ok and true or false, err = tostring(err or "") })
            if ok then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        else
            MTD._lastStatus = statusPayload()
            if MTD.Client and MTD.Client.fireStatus then MTD.Client.fireStatus(MTD._lastStatus) end
        end
        return
    end

    if command == "ToggleEnabled" then
        local emp = MTD.getData().emplacements[args.key]
        if emp then
            emp.enabled = not emp.enabled
            local def = MTD.getDef(emp.type)
            local name = getText(def and def.displayKey or emp.type)
            if emp.enabled then
                emp._stopReason = nil
                MTD.notifyNear(emp.x, emp.y, emp.z, 35, getText("IGUI_MTD_EnabledOn", name))
            else
                emp._stopReason = "disabled"
                MTD.notifyNear(emp.x, emp.y, emp.z, 35, getText("IGUI_MTD_EnabledOff", name))
            end
            MTD.saveTransmit()
        end
        if isServer() then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        return
    end

    if command == "Reload" then
        local ok, n = MTD.reloadEmplacement(player, args.key, args.amount or 30)
        local msg
        if ok then
            msg = getText("IGUI_MTD_Reloaded", tostring(n))
        else
            local err = tostring(n or "")
            if err == "no_ammo" then
                -- 0.1.7: name the ammo this particular emplacement needs.
                local data = MTD.getData and MTD.getData() or nil
                local emp = data and data.emplacements and args.key and data.emplacements[args.key] or nil
                local perType = {
                    MGNest = "IGUI_MTD_ReloadFail_NoAmmo_MGNest",
                    SniperNest = "IGUI_MTD_ReloadFail_NoAmmo_SniperNest",
                    Mortar = "IGUI_MTD_ReloadFail_NoAmmo_Mortar",
                    ShotgunNest = "IGUI_MTD_ReloadFail_NoAmmo_ShotgunNest",
                    GrenadeNest = "IGUI_MTD_ReloadFail_NoAmmo_GrenadeNest",
                    HMGNest = "IGUI_MTD_ReloadFail_NoAmmo_HMGNest",
                    HeavyMortar = "IGUI_MTD_ReloadFail_NoAmmo_HeavyMortar",
                    FlamerNest = "IGUI_MTD_ReloadFail_NoAmmo_FlamerNest",
                    FireMission = "IGUI_MTD_ReloadFail_NoAmmo_FireMission",
                }
                local k = emp and perType[emp.type] or nil
                msg = getText(k or "IGUI_MTD_ReloadFail_NoAmmo")
            elseif err == "ammo_full" or err == "full" then
                msg = getText("IGUI_MTD_ReloadFail_Full")
            elseif err == "no_ammo_type" then
                msg = getText("IGUI_MTD_ReloadFail_NoType")
            elseif err == "missing" then
                msg = getText("IGUI_MTD_Fail_Missing")
            else
                msg = getText("IGUI_MTD_ReloadFail", err)
            end
        end
        MTD.notifyPlayer(player, msg)
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload())
        else
            MTD._lastStatus = statusPayload()
            if MTD.Client and MTD.Client.fireStatus then MTD.Client.fireStatus(MTD._lastStatus) end
        end
        return
    end

    if command == "Repair" then
        local ok, n = MTD.repairEmplacement(player, args.key)
        local msg
        if ok then
            msg = getText("IGUI_MTD_Repaired", tostring(n))
        else
            local err = tostring(n or "")
            if err == "hp_full" or err == "full" then
                msg = getText("IGUI_MTD_RepairFail_Full")
            elseif err == "no_mats" then
                msg = getText("IGUI_MTD_RepairFail_NoMats")
            elseif err == "missing" then
                msg = getText("IGUI_MTD_Fail_Missing")
            else
                msg = getText("IGUI_MTD_RepairFail", err)
            end
        end
        MTD.notifyPlayer(player, msg)
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload())
        else
            MTD._lastStatus = statusPayload()
            if MTD.Client and MTD.Client.fireStatus then MTD.Client.fireStatus(MTD._lastStatus) end
        end
        return
    end

    if command == "Pickup" then
        local emp = MTD.getData().emplacements[args.key]
        if emp and (emp.owner == MTD.playerName(player) or not isServer()) then
            MTD.removeEmplacement(args.key, true)
            if isServer() then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        end
        return
    end

    if command == "AttractorOn" then
        local ok, err = MTD.setAttractorBroadcast(player, args.key, true)
        -- 0.1.16: tell the player why the broadcast did not start.
        if not ok then
            MTD.notifyPlayer(player, MTD.attractorFailText(err, true))
            print("[MilitaryTowerDefense] attractor on failed: " .. tostring(err))
        end
        if isServer() then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        return
    end

    if command == "AttractorOff" then
        local ok, err = MTD.setAttractorBroadcast(player, args.key, false)
        if not ok then
            MTD.notifyPlayer(player, MTD.attractorFailText(err, false))
            print("[MilitaryTowerDefense] attractor off failed: " .. tostring(err))
        end
        if isServer() then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        return
    end

    if command == "UseSignalFlare" then
        local ok, err = false, "no_fn"
        if MTD.useSignalFlare then
            ok, err = MTD.useSignalFlare(player)
        end
        if not ok then
            MTD.notifyPlayer(player, getText("IGUI_MTD_SignalFlareFail"))
        end
        return
    end

    if command == "UseFieldMedkit" then
        local ok = false
        if MTD.useFieldMedkit then
            ok = MTD.useFieldMedkit(player)
        end
        if ok then
            MTD.notifyPlayer(player, getText("IGUI_MTD_FieldMedkitUsed"))
        else
            MTD.notifyPlayer(player, getText("IGUI_MTD_FieldMedkitFail"))
        end
        return
    end


    if command == "Upgrade" then
        local ok, n = false, "no_fn"
        if MTD.upgradeEmplacement then
            ok, n = MTD.upgradeEmplacement(player, args.key, args.track)
        end
        local msg
        if ok then
            local track = MTD.UPGRADE_TRACKS and MTD.UPGRADE_TRACKS[args.track] or nil
            local tname = track and getText(track.displayKey) or tostring(args.track)
            msg = getText("IGUI_MTD_Upgraded", tname, tostring(n))
        else
            local err = tostring(n or "")
            if err == "no_mats" then
                msg = getText("IGUI_MTD_UpgradeFail_NoMats")
            elseif err == "max_level" then
                msg = getText("IGUI_MTD_UpgradeFail_Max")
            elseif err == "not_applicable" then
                msg = getText("IGUI_MTD_UpgradeFail_NA")
            elseif err == "disabled" then
                msg = getText("IGUI_MTD_UpgradeFail_Disabled")
            elseif err == "missing" then
                msg = getText("IGUI_MTD_Fail_Missing")
            else
                msg = getText("IGUI_MTD_UpgradeFail", err)
            end
        end
        MTD.notifyPlayer(player, msg)
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload())
        else
            MTD._lastStatus = statusPayload()
            if MTD.Client and MTD.Client.fireStatus then MTD.Client.fireStatus(MTD._lastStatus) end
        end
        return
    end

    if command == "SetSector" then
        local ok, n = false, "no_fn"
        if MTD.setEmplacementSector then
            ok, n = MTD.setEmplacementSector(player, args.key, args.sector)
        end
        local msg
        if ok then
            msg = getText("IGUI_MTD_SectorSet", MTD.sectorDisplayName and MTD.sectorDisplayName(n) or tostring(n))
        else
            local err = tostring(n or "")
            if err == "not_applicable" then
                msg = getText("IGUI_MTD_SectorFail_NA")
            elseif err == "disabled" then
                msg = getText("IGUI_MTD_SectorFail_Disabled")
            elseif err == "missing" then
                msg = getText("IGUI_MTD_Fail_Missing")
            else
                msg = getText("IGUI_MTD_SectorFail", err)
            end
        end
        MTD.notifyPlayer(player, msg)
        if isServer() then
            sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload())
        else
            MTD._lastStatus = statusPayload()
            if MTD.Client and MTD.Client.fireStatus then MTD.Client.fireStatus(MTD._lastStatus) end
        end
        return
    end

    if command == "OpenTerminal" then
        -- A deployed legacy terminal, or the portable terminal in the player's inventory.
        local emp = args.key and MTD.getData().emplacements[args.key] or nil
        local worldOk = emp and emp.type == "Terminal"
        local carried = MTD.playerHasPortableTerminal and MTD.playerHasPortableTerminal(player)
        if args.key then
            if not worldOk then
                return
            end
        elseif not carried then
            MTD.notifyPlayer(player, getText("IGUI_MTD_NeedPortableTerminal"))
            return
        end
        if isServer() then sendServerCommand(player, MTD.MOD_ID, "Status", statusPayload()) end
        if not isServer() then
            MTD._lastStatus = statusPayload()
        end
        return
    end

    -- Base lifecycle, membership, anchors, supply access.
    if MTD.Base and MTD.Base.handleCommand then
        if MTD.Base.handleCommand(command, player, args) then
            return
        end
    end

    -- Army branch owns soldier / squad / training commands.
    -- Implement them on MTD.Army.handleCommand and return true when handled.
    if MTD.Army and MTD.Army.handleCommand then
        if MTD.Army.handleCommand(command, player, args) then
            return
        end
    end
end

-- 0.1.16: player-facing reason when the radio attractor cannot be switched.
function MTD.attractorFailText(err, turningOn)
    err = tostring(err or "")
    if err == "already_on" then
        return getText("IGUI_MTD_AttractorFail_AlreadyOn")
    elseif err == "missing" then
        return getText("IGUI_MTD_AttractorFail_Missing")
    elseif err == "not_attractor" then
        return getText("IGUI_MTD_AttractorFail_NotAttractor")
    elseif err == "no_power" then
        return getText("IGUI_MTD_AttractorFail_NoPower")
    end
    if turningOn then
        return getText("IGUI_MTD_AttractorFail_On", err)
    end
    return getText("IGUI_MTD_AttractorFail_Off", err)
end

Events.OnClientCommand.Add(handleCommand)

function MTD.clientCommandLocal(command, player, args)
    handleCommand(MTD.MOD_ID, command, player, args)
end

-- Fast loop (real time). Throttled; skip zombie scans when nothing can fire.
local FAST_TICK_MS = 250
local TRENCH_TICK_MS = 1000
local HORDE_CHECK_MS = 1500
local HORDE_SPAWN_INTERVAL_HOURS = 1 / 60
local DAMAGE_SYNC_MS = 250

local lastFastMs = 0
local lastTrenchMs = 0
local lastHordeCheckMs = 0
local lastDamageSyncMs = 0
local anyBroadcasting = false

local function combatNeedsZombieScan(now)
    local data = MTD.getData()
    for _, emp in pairs(data.emplacements) do
        local def = MTD.getDef(emp.type)
        if def and def.layer == "kill" and emp.enabled and (emp.health or 0) > 0 then
            if now >= (emp.nextAcquireMs or 0) then
                if def.once then
                    if emp.claymoreArmed then return true end
                elseif now - (emp.lastFireMs or 0) >= (def.fireIntervalMs or 1000) then
                    if not def.ammoType or (emp.ammo or 0) > 0 then
                        return true
                    end
                end
            end
        end
    end
    return false
end

local function refreshBroadcastFlag()
    anyBroadcasting = false
    local data = MTD.getData()
    for _, emp in pairs(data.emplacements) do
        if emp.type == "RadioAttractor" and emp.broadcasting then
            anyBroadcasting = true
            return
        end
    end
end

local function onFastTick()
    local now = MTD.nowMs()
    -- 0.1.23: advance scripted flings every frame so arcs stay smooth.
    if MTD.tickPhysics then
        MTD.tickPhysics()
    end
    -- 0.1.15: land mortar shells on time. Checked every tick (cheap when empty),
    -- not only on the 250 ms fast tick, and even if no emplacement can fire.
    if MTD.tickMortarShells then
        MTD.tickMortarShells()
    end
    if now - lastDamageSyncMs >= DAMAGE_SYNC_MS then
        lastDamageSyncMs = now
        -- O(emplacements) square lookups only — not a zombie scan.
        if MTD.pullWorldDamageIntoEmplacements then
            MTD.pullWorldDamageIntoEmplacements()
        end
    end
    -- 0.1.6: mirror status onto object modData when it changed (throttled inside).
    if MTD.syncStatusToObjects then
        MTD.syncStatusToObjects(false)
    end
    if now - lastFastMs >= FAST_TICK_MS then
        lastFastMs = now
        local snapshot = nil
        local needCombat = combatNeedsZombieScan(now)
        local needTrench = false
        if now - lastTrenchMs >= TRENCH_TICK_MS then
            lastTrenchMs = now
            if MTD.trenchScanNeeded and MTD.trenchScanNeeded() then
                needTrench = true
            end
        end
        if needCombat or needTrench then
            snapshot = MTD.collectAliveZombies()
        end
        if needCombat then
            MTD.tickCombat(snapshot)
        end
        if anyBroadcasting then
            MTD.tickAttractors()
            refreshBroadcastFlag()
        end
        if needTrench and MTD.tickTrenches then
            MTD.tickTrenches(snapshot)
        end
        if MTD.tickMotionSensors then
            -- Reuse combat/trench snapshot when present; otherwise scan for sensors only.
            if not snapshot then
                local needSense = false
                local data = MTD.getData and MTD.getData() or nil
                if data and data.emplacements then
                    for _, emp in pairs(data.emplacements) do
                        if emp.type == "MotionSensor" and emp.enabled ~= false and (emp.health or 0) > 0 then
                            needSense = true
                            break
                        end
                    end
                end
                if needSense then
                    snapshot = MTD.collectAliveZombies()
                end
            end
            if snapshot then
                MTD.tickMotionSensors(snapshot)
            end
        end
    end
    if now - lastHordeCheckMs >= HORDE_CHECK_MS then
        lastHordeCheckMs = now
        local data = MTD.getData()
        for _, base in pairs(data.bases) do
            if base.hordeActive then
                local nowH = MTD.worldAgeHours()
                if nowH >= (base.nextSpawnAtHours or 0) then
                    MTD.tickHordeSpawn(base)
                    base.nextSpawnAtHours = nowH + HORDE_SPAWN_INTERVAL_HOURS
                end
                MTD.checkHordeEnd(base)
            end
        end
        -- 0.1.9: push horde progress to the panel when it changed (at most every 1.5 s).
        if MTD.pushStatusToClients then
            local sig = {}
            for id, base in pairs(data.bases) do
                sig[#sig + 1] = tostring(id) .. ":" .. tostring(base.hordeActive and 1 or 0) .. ":"
                    .. tostring(base.hordeWave or 0) .. ":" .. tostring(base.hordeSpawned or 0) .. ":"
                    .. tostring(base.attractorOn and 1 or 0) .. ":" .. tostring(base.nextHordeAtHours or 0) .. ":"
                    .. tostring(base.hordeTarget or 0) .. ":" .. tostring(base.hordeDirAnnounced and base.hordeDir or 0)
            end
            table.sort(sig)
            sig = table.concat(sig, "|")
            if MTD._lastHordeSig ~= nil and sig ~= MTD._lastHordeSig then
                MTD.pushStatusToClients()
            end
            MTD._lastHordeSig = sig
        end
    end
end

local _setAttractor = MTD.setAttractorBroadcast
if _setAttractor then
    MTD.setAttractorBroadcast = function(player, key, enabled)
        local ok, err = _setAttractor(player, key, enabled)
        refreshBroadcastFlag()
        return ok, err
    end
end

local function onTenMinutes()
    MTD.tickHordes()
    refreshBroadcastFlag()
    MTD.saveTransmit()
end

Events.OnTick.Add(onFastTick)
Events.EveryTenMinutes.Add(onTenMinutes)

Events.OnInitGlobalModData.Add(function()
    refreshBroadcastFlag()
end)

-- Zombie/player destruction of IsoThumpable: drop the matching emp record.
-- Signature verified against common B42 usage: (thumpable, playerOrNil).
if Events.OnDestroyIsoThumpable then
    Events.OnDestroyIsoThumpable.Add(function(thump, player)
        local emp, key = MTD.empFromThumpable(thump)
        if emp and key then
            emp.health = 0
            MTD.broadcastHealthBar(emp)
            MTD.removeEmplacement(key, false, { isoAlreadyGone = true })
        end
    end)
end

-- Backup cleanup when any object is about to leave the world.
if Events.OnObjectAboutToBeRemoved then
    Events.OnObjectAboutToBeRemoved.Add(function(obj)
        local emp, key = MTD.empFromThumpable(obj)
        if emp and key and MTD.getData().emplacements[key] then
            MTD.removeEmplacement(key, false, { isoAlreadyGone = true })
        end
    end)
end

-- Player weapon hits on thumpables (args vary; resolve thumpable from any table arg).
if Events.OnWeaponHitThumpable then
    Events.OnWeaponHitThumpable.Add(function(a, b, c, d)
        local candidates = { a, b, c, d }
        for i = 1, #candidates do
            local o = candidates[i]
            if o and instanceof and instanceof(o, "IsoThumpable") then
                if MTD.onThumpableDamaged then
                    MTD.onThumpableDamaged(o)
                end
                return
            end
        end
    end)
end

print("[MilitaryTowerDefense] MTD_ServerMain loaded (0.1.31)")
