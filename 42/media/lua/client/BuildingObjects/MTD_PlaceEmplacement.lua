-- Placement cursor for MTD kits.
-- Do NOT derive from ISBuildingObject at file load time: on the client,
-- BuildingObjects/ISBuildingObject may still be nil when this file runs
-- (server scripts load later). Derive lazily when the player starts placing.

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Utils"
require "TimedActions/MTD_DeployAction"

local PlaceAPI = {}

local _cls = nil

local function attachMethods(cls)
    -- B42 ISBuildAction:perform() returns early on isClient() and never calls
    -- item:create(). Use our Deploy timed action (sendClientCommand) instead.
    function cls:tryBuild(x, y, z)
        local player = getSpecificPlayer(self.player)
        if not player then return nil end
        if not self:haveKit() then return nil end
        -- Always validate/deploy the same x,y,z square passed by DoTileBuilding.
        -- Do not fall back to a stale self.square; that can desync click vs place.
        local sq = getCell():getGridSquare(x, y, z)
        if not self:isValid(sq) then
            return nil
        end
        if not self:walkTo(x, y, z) then
            return nil
        end
        local kit = self:findKit()
        if not kit then return nil end
        self:getSprite()
        local north = self.north and true or false
        local action = MTD_DeployAction:new(player, kit, self.typeKey, x, y, z, north)
        ISTimedActionQueue.add(action)
        if self.dragNilAfterPlace then
            getCell():setDrag(nil, self.player)
        end
        return action
    end

    function cls:create(x, y, z, north, sprite)
        local player = getSpecificPlayer(self.player)
        if not player or not self:haveKit() then return end
        local args = {
            type = self.typeKey,
            x = x, y = y, z = z,
            north = north and true or false,
        }
        if isClient() then
            sendClientCommand(player, "MilitaryTowerDefense", "Deploy", args)
        else
            if MilitaryTowerDefense and MilitaryTowerDefense.clientCommandLocal then
                MilitaryTowerDefense.clientCommandLocal("Deploy", player, args)
            end
        end
    end

    function cls:findKit()
        local player = getSpecificPlayer(self.player)
        if not player then return nil end
        local def = MilitaryTowerDefense.getDef(self.typeKey)
        if not def or not def.kit then return nil end
        return player:getInventory():getFirstTypeRecurse(def.kit)
    end

    function cls:haveKit()
        return self:findKit() ~= nil
    end

    function cls:haveMaterial(square)
        return self:haveKit()
    end

    function cls:isValid(square)
        if not square then return false end
        if not self:haveKit() then return false end
        if square:isVehicleIntersecting() then return false end
        local MTD = MilitaryTowerDefense
        local key = MTD.makeKey(square:getX(), square:getY(), square:getZ())
        local data = ModData.get(MTD.MODDATA_KEY)
        if data and data.emplacements and data.emplacements[key] then
            return false
        end
        local specials = square:getSpecialObjects()
        if specials then
            for i = 0, specials:size() - 1 do
                local o = specials:get(i)
                if o and instanceof(o, "IsoThumpable") then
                    local md = o:getModData()
                    if md and md.MTD and md.MTD.type then
                        return false
                    end
                end
            end
        end
        local def = MTD.getDef(self.typeKey)
        if def and def.block then
            local blockedByCharacters = self.isWallLike ~= true
            return square:isFreeOrMidair(blockedByCharacters)
        end
        return true
    end

    function cls:render(x, y, z, square)
        ISBuildingObject.render(self, x, y, z, square)
    end

    function cls:new(typeKey, playerNum)
        local o = {}
        setmetatable(o, self)
        self.__index = self
        local MTD = MilitaryTowerDefense
        local def = MTD.getDef(typeKey)
        if not def then return nil end
        o:init()
        o:setSprite(def.sprite)
        o:setNorthSprite(def.northSprite or def.sprite)
        -- 0.1.33: placement preview uses same sprite names as IsoThumpable body
        if not MilitaryTowerDefense._placeTexDiag then MilitaryTowerDefense._placeTexDiag = {} end
        local sn = def.sprite
        if sn and not MilitaryTowerDefense._placeTexDiag[sn] then
            MilitaryTowerDefense._placeTexDiag[sn] = true
            local tex = getTexture and getTexture(sn) or nil
            local detail = "getTexture nil"
            if tex then
                local tw, th = "?", "?"
                if tex.getWidth then tw = tostring(tex:getWidth()) end
                if tex.getHeight then th = tostring(tex:getHeight()) end
                detail = "getTexture " .. tw .. "x" .. th
            end
            print("[MilitaryTowerDefense] place preview tex " .. tostring(sn) .. " => " .. detail)
        end
        o.typeKey = typeKey
        o.player = playerNum or 0
        o.skipBuildAction = true
        o.skipWalk2 = false
        o.noNeedHammer = true
        o.dragNilAfterPlace = true
        o.canBeAlwaysPlaced = false
        o.isWallLike = (typeKey == "BarbedWire")
        o.hoppable = def.hoppable and true or false
        o.canBarricade = false
        o.maxTime = 60
        o.name = "MTD_" .. typeKey
        o.modData = {}
        o.character = getSpecificPlayer(o.player)
        return o
    end
end

local function ensureDerived()
    if _cls and _cls.Type then
        return _cls
    end
    pcall(require, "BuildingObjects/ISBuildingObject")
    if not ISBuildingObject or type(ISBuildingObject) ~= "table" or not ISBuildingObject.derive then
        print("[MilitaryTowerDefense] ISBuildingObject not ready; placement deferred")
        return nil
    end
    local cls = ISBuildingObject:derive("MTD_PlaceEmplacement")
    attachMethods(cls)
    cls.startPlacement = PlaceAPI.startPlacement
    _cls = cls
    MTD_PlaceEmplacement = cls
    if cls.Type then
        _G[cls.Type] = cls
    end
    _G.MTD_PlaceEmplacement = cls
    return cls
end

function PlaceAPI.startPlacement(player, typeKey)
    if not player or not typeKey then return end
    if typeKey == "Terminal" then
        local note = MilitaryTowerDefense and MilitaryTowerDefense.notifyPlayer
        if note then
            note(player, getText("IGUI_MTD_TerminalNotDeployable"))
        end
        return
    end
    local cls = ensureDerived()
    if not cls then
        local pendingPlayer, pendingType = player, typeKey
        local function retry()
            Events.OnTick.Remove(retry)
            local ready = ensureDerived()
            if not ready then return end
            local playerNum = pendingPlayer:getPlayerNum()
            local cursor = ready:new(pendingType, playerNum)
            if cursor then
                getCell():setDrag(cursor, playerNum)
            end
        end
        Events.OnTick.Add(retry)
        return
    end
    local playerNum = player:getPlayerNum()
    local cursor = cls:new(typeKey, playerNum)
    if not cursor then return end
    getCell():setDrag(cursor, playerNum)
end

-- Stub table so ContextMenu can call MTD_PlaceEmplacement.startPlacement
-- before the class has been derived.
MTD_PlaceEmplacement = {
    startPlacement = PlaceAPI.startPlacement,
}

print("[MilitaryTowerDefense] MTD_PlaceEmplacement loaded (lazy derive)")
return MTD_PlaceEmplacement
