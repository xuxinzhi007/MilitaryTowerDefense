if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Sandbox"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"
require "MilitaryTowerDefense/MTD_Persistence"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function configureThumpable(javaObject, def, north)
    javaObject:setMaxHealth(def.maxHealth or 100)
    javaObject:setHealth(def.maxHealth or 100)
    javaObject:setCanBarricade(false)
    javaObject:setIsDismantable(true)
    javaObject:setBreakSound("BreakObject")
    javaObject:setName(MTD.OBJECT_NAME_PREFIX .. (def.displayKey or "Emplacement"))
    if def.block then
        javaObject:setBlockAllTheSquare(true)
        javaObject:setIsThumpable(true)
        javaObject:setCanPassThrough(false)
    else
        javaObject:setBlockAllTheSquare(false)
        javaObject:setIsThumpable(true)
        javaObject:setCanPassThrough(true)
    end
    if def.hoppable then
        javaObject:setIsHoppable(true)
    else
        javaObject:setIsHoppable(false)
    end
    javaObject:setThumpDmg(def.thumpDmg or 1)
end

function MTD.createIsoEmplacement(sq, typeKey, north, ownerName)
    local def = MTD.getDef(typeKey)
    if not def or not sq then return nil end
    local cell = getWorld():getCell()
    local sprite = north and (def.northSprite or def.sprite) or def.sprite
    -- 0.1.33: log sprite + shared texture bind (once per name).
    if not MTD._spriteDiag then MTD._spriteDiag = {} end
    if sprite and not MTD._spriteDiag[sprite] then
        MTD._spriteDiag[sprite] = true
        local ok = false
        local detail = "nil"
        if getSprite then
            local spr = getSprite(sprite)
            if spr then
                ok = true
                detail = "getSprite ok"
                if spr.getName then detail = detail .. " name=" .. tostring(spr:getName()) end
                local tex = nil
                if spr.getTexture then
                    tex = spr:getTexture()
                end
                if not tex and getTexture then
                    tex = getTexture(sprite)
                end
                if tex then
                    local tw, th = "?", "?"
                    if tex.getWidth then tw = tostring(tex:getWidth()) end
                    if tex.getHeight then th = tostring(tex:getHeight()) end
                    detail = detail .. " tex=" .. tw .. "x" .. th
                else
                    ok = false
                    detail = detail .. " tex=NIL"
                end
            else
                detail = "getSprite returned nil"
            end
        else
            detail = "getSprite missing"
        end
        print("[MilitaryTowerDefense] sprite diag " .. tostring(sprite) .. " => " .. detail .. (ok and "" or " (INVISIBLE RISK)"))
    end
    local modData = {}
    local javaObject = IsoThumpable.new(cell, sq, sprite, north and true or false, modData)
    configureThumpable(javaObject, def, north)
    local md = javaObject:getModData()
    md.MTD = {
        type = typeKey,
        owner = ownerName or "unknown",
    }
    sq:AddSpecialObject(javaObject)
    javaObject:transmitCompleteItemToClients()
    return javaObject
end

function MTD.registerEmplacement(javaObject, typeKey, ownerName, kitUpgrade)
    local def = MTD.getDef(typeKey)
    if not def or not javaObject then return nil end
    local sq = javaObject:getSquare()
    if not sq then return nil end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local key = MTD.makeKey(x, y, z)
    local data = MTD.getData()
    local emp = {
        key = key,
        type = typeKey,
        x = x, y = y, z = z,
        owner = ownerName or "unknown",
        health = def.maxHealth or 100,
        maxHealth = def.maxHealth or 100,
        enabled = true,
        ammo = def.startAmmo or 0,
        maxAmmo = def.maxAmmo or 0,
        ammoType = def.ammoType,
        lastFireMs = 0,
        claymoreArmed = def.once and true or nil,
        broadcasting = false,
        baseId = nil,
        upReinforced = 0,
        upAmmoRack = 0,
        upOptics = 0,
        sector = "ALL",
    }
    data.emplacements[key] = emp
    if kitUpgrade and MTD.applyKitUpgradeData then
        MTD.applyKitUpgradeData(emp, kitUpgrade)
    end
    if def.isBaseAnchor then
        MTD.ensureBaseForAnchor(emp)
    else
        local base = MTD.findBaseNear(x, y, z, 40)
        if base then emp.baseId = base.id end
    end
    MTD.saveTransmit()
    if MTD.syncStatusToObjects then MTD.syncStatusToObjects(false) end
    return emp
end

-- 0.1.9: collapse / dust effect when an emplacement is destroyed (not when the
-- owner picks it up, and not when a claymore spends itself — that already plays
-- the claymore blast).
local function emitDestroyedFx(emp, dropKit)
    if dropKit or not emp then return end
    if (emp.health or 0) > 0 then return end
    if emp.type == "Claymore" and emp.claymoreArmed == false then return end
    if MTD.emitEffect then
        MTD.emitEffect("destroyed", (emp.x or 0) + 0.5, (emp.y or 0) + 0.5, emp.z or 0, nil)
    end
end

function MTD.removeEmplacement(key, dropKit, opts)
    local data = MTD.getData()
    local emp = data.emplacements[key]
    if not emp then return end
    emitDestroyedFx(emp, dropKit)
    local def = MTD.getDef(emp.type)
    local skipIso = opts and opts.isoAlreadyGone
    local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
    local packedSupply = false
    if emp.type == "SupplyCache" and dropKit and sq and not skipIso and MTD.Base and MTD.Base.dropSupplyItem then
        MTD.Base.dropSupplyItem(emp, sq)
        packedSupply = true
    end
    if sq and not skipIso then
        local objs = sq:getSpecialObjects()
        if objs then
            for i = objs:size() - 1, 0, -1 do
                local o = objs:get(i)
                if o and instanceof(o, "IsoThumpable") then
                    local md = o:getModData()
                    if md and md.MTD and md.MTD.type == emp.type then
                        sq:transmitRemoveItemFromSquare(o)
                    end
                end
            end
        end
    end
    if dropKit and not packedSupply and def and def.kit and sq then
        local dropped = sq:AddWorldInventoryItem(def.kit, 0.5, 0.5, 0)
        if dropped and MTD.writeKitUpgradeData then
            MTD.writeKitUpgradeData(dropped, emp)
        end
    end
    if MTD.Base and MTD.Base.onAnchorRemoved then
        MTD.Base.onAnchorRemoved(emp)
    elseif data.bases[key] then
        data.bases[key] = nil
    end
    data.emplacements[key] = nil
    MTD.saveTransmit()
end

function MTD.findIsoOnSquare(sq, typeKey)
    if not sq then return nil end
    local objs = sq:getSpecialObjects()
    if not objs then return nil end
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if o and instanceof(o, "IsoThumpable") then
            local md = o:getModData()
            if md and md.MTD and (not typeKey or md.MTD.type == typeKey) then
                return o
            end
        end
    end
    return nil
end

-- Push emp.health -> IsoThumpable. Used after repair / intentional wear.
-- Never raise iso health above emp; never invent full HP when emp is lower.
function MTD.syncIsoHealth(emp)
    if not emp then return end
    local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
    local iso = MTD.findIsoOnSquare(sq, emp.type)
    if not iso or not iso.setHealth then return end
    local h = math.max(0, math.floor(emp.health or 0))
    if h <= 0 then
        -- Object removal is handled by removeEmplacement.
        return
    end
    iso:setHealth(h)
    if iso.transmitModData then iso:transmitModData() end
end

function MTD.broadcastHealthBar(emp)
    if not emp then return end
    local args = {
        key = emp.key,
        x = (emp.x or 0) + 0.5,
        y = (emp.y or 0) + 0.5,
        z = emp.z or 0,
        health = math.max(0, emp.health or 0),
        maxHealth = math.max(1, emp.maxHealth or 1),
    }
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "HealthBar", args)
            end
        end
    else
        if MTD.Client and MTD.Client.addHealthBar then
            MTD.Client.addHealthBar(args)
        end
    end
end

-- Pull IsoThumpable damage (zombie thumps / weapon hits) into emp.health.
-- Only lowers emp; never writes a higher value back onto a damaged object.
-- Returns true if any emplacement HP changed.
function MTD.pullWorldDamageIntoEmplacements()
    local data = MTD.getData()
    if not data or not data.emplacements then return false end
    local changed = false
    local toRemove = {}
    for key, emp in pairs(data.emplacements) do
        local sq = getCell():getGridSquare(emp.x, emp.y, emp.z)
        local iso = MTD.findIsoOnSquare(sq, emp.type)
        if not iso then
            -- World object gone (destroyed / removed) — clear the record.
            toRemove[#toRemove + 1] = key
        elseif iso.getHealth then
            local isoH = iso:getHealth()
            local empH = emp.health or 0
            if isoH < empH then
                emp.health = isoH
                changed = true
                MTD.broadcastHealthBar(emp)
                if emp.health <= 0 then
                    toRemove[#toRemove + 1] = key
                end
            end
        end
    end
    for i = 1, #toRemove do
        MTD.removeEmplacement(toRemove[i], false, { isoAlreadyGone = true })
        changed = true
    end
    return changed
end

function MTD.empFromThumpable(thump)
    if not thump or not instanceof(thump, "IsoThumpable") then return nil, nil end
    if not thump.hasModData or not thump:hasModData() then return nil, nil end
    local md = thump:getModData()
    if not md or not md.MTD or not md.MTD.type then return nil, nil end
    local sq = thump.getSquare and thump:getSquare() or nil
    if not sq then return nil, nil end
    local key = MTD.makeKey(sq:getX(), sq:getY(), sq:getZ())
    local emp = MTD.getData().emplacements[key]
    return emp, key
end

function MTD.onThumpableDamaged(thump)
    local emp = MTD.empFromThumpable(thump)
    if not emp then return end
    if thump.getHealth then
        local isoH = thump:getHealth()
        if isoH < (emp.health or 0) then
            emp.health = isoH
            MTD.broadcastHealthBar(emp)
            if emp.health <= 0 then
                MTD.removeEmplacement(emp.key, false, { isoAlreadyGone = false })
            end
        end
    end
end

function MTD.deployFromPlayer(player, typeKey, x, y, z, north)
    if not player then return false, "no_player" end
    local def = MTD.getDef(typeKey)
    if not def then return false, "bad_type" end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then return false, "no_square" end
    local key = MTD.makeKey(x, y, z)
    if typeKey == "Terminal" then
        return false, "not_deployable"
    end
    if MTD.getData().emplacements[key] then return false, "occupied" end
    if MTD.findIsoOnSquare(sq, nil) then return false, "occupied" end
    if typeKey == "SupplyCache" then
        local near = MTD.findBaseNear(x, y, z)
        if not near then return false, "outside_base" end
    end
    local inv = player:getInventory()
    local kitType = def.kit
    local kit = inv:getFirstTypeRecurse(kitType)
    if not kit then return false, "no_kit" end
    local kitUpgrade = MTD.readKitUpgradeData and MTD.readKitUpgradeData(kit) or nil
    local heldSupply = nil
    if typeKey == "SupplyCache" and MTD.Base and MTD.Base.takeKitContents then
        heldSupply = MTD.Base.takeKitContents(kit)
    end
    inv:Remove(kit)
    local iso = MTD.createIsoEmplacement(sq, typeKey, north, MTD.playerName(player))
    if not iso then
        local restored = inv:AddItem(kit)
        if restored and heldSupply and MTD.Base and MTD.Base.fillSupplyFromHeld then
            local back = restored.getItemContainer and restored:getItemContainer() or nil
            if not back and restored.getInventory then back = restored:getInventory() end
            if back then
                for i = 1, #heldSupply do
                    if heldSupply[i] then back:AddItem(heldSupply[i]) end
                end
            end
        end
        return false, "create_failed"
    end
    if typeKey == "SupplyCache" and MTD.Base and MTD.Base.fillSupplyFromHeld then
        MTD.Base.fillSupplyFromHeld(iso, heldSupply)
    end
    local emp = MTD.registerEmplacement(iso, typeKey, MTD.playerName(player), kitUpgrade)
    MTD.notifyPlayer(player, getText("IGUI_MTD_Deployed", getText(def.displayKey)))
    return true, emp
end

-- ---------------------------------------------------------------------------
-- 0.1.6 status mirror. Writes compact status into the world object's modData
-- (md.MTD.st) only when it changed, and pushes "EmpState" to clients.
-- Iterates emplacements only (no zombie scan). Called ~every 500 ms.
-- ---------------------------------------------------------------------------
local function sendEmpState(args)
    if isServer() then
        local players = getOnlinePlayers and getOnlinePlayers() or nil
        if players then
            for i = 0, players:size() - 1 do
                sendServerCommand(players:get(i), MTD.MOD_ID, "EmpState", args)
            end
        end
    elseif MTD.Client and MTD.Client.applyEmpState then
        MTD.Client.applyEmpState(args)
    end
end

local lastSyncMs = 0
function MTD.syncStatusToObjects(force)
    local now = MTD.nowMs()
    if not force and now - lastSyncMs < 500 then return end
    lastSyncMs = now
    local data = MTD.getData()
    if not data or not data.emplacements then return end
    local cell = getCell and getCell() or nil
    if not cell then return end
    for key, emp in pairs(data.emplacements) do
        local sq = cell:getGridSquare(emp.x, emp.y, emp.z)
        -- Unloaded squares: nothing to mirror.
        local iso = sq and MTD.findIsoOnSquare(sq, emp.type) or nil
        if iso then
            local md = iso:getModData()
            md.MTD = md.MTD or { type = emp.type }
            local st = MTD.buildStatus(emp)
            if force or not MTD.sameStatus(md.MTD.st, st) then
                md.MTD.st = st
                md.MTD.sv = MTD.STATUS_CODE_VERSION
                if isServer() and iso.transmitModData then
                    iso:transmitModData()
                end
                sendEmpState({
                    key = key, x = emp.x, y = emp.y, z = emp.z,
                    t = st.t, h = st.h, mh = st.mh, a = st.a, ma = st.ma,
                    en = st.en, sr = st.sr, bc = st.bc, ca = st.ca,
                    ur = st.ur, ua = st.ua, uo = st.uo, sc = st.sc,
                })
            end
        end
    end
end

print("[MilitaryTowerDefense] MTD_Emplacement loaded (0.1.32)")
