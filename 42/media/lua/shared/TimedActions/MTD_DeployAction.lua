require "TimedActions/ISBaseTimedAction"
require "MilitaryTowerDefense/MTD_Defs"

MTD_DeployAction = ISBaseTimedAction:derive("MTD_DeployAction")

function MTD_DeployAction:isValid()
    if not self.character or not self.kit then return false end
    return self.character:getInventory():contains(self.kit)
end

function MTD_DeployAction:start()
    self:setActionAnim("Loot")
    self.character:faceLocation(self.x, self.y)
end

function MTD_DeployAction:stop()
    ISBaseTimedAction.stop(self)
end

function MTD_DeployAction:perform()
    ISBaseTimedAction.perform(self)
end

function MTD_DeployAction:complete()
    local typeKey = self.typeKey
    local args = { type = typeKey, x = self.x, y = self.y, z = self.z, north = self.north }
    if isClient() then
        sendClientCommand(self.character, "MilitaryTowerDefense", "Deploy", args)
    else
        -- SP
        if MilitaryTowerDefense and MilitaryTowerDefense.clientCommandLocal then
            MilitaryTowerDefense.clientCommandLocal("Deploy", self.character, args)
        end
    end
    return true
end

function MTD_DeployAction:getDuration()
    return self.maxTime
end

function MTD_DeployAction:new(character, kit, typeKey, x, y, z, north)
    local o = ISBaseTimedAction.new(self, character)
    o.kit = kit
    o.typeKey = typeKey
    o.x = x
    o.y = y
    o.z = z
    o.north = north and true or false
    o.maxTime = 80
    o.stopOnWalk = true
    o.stopOnRun = true
    return o
end

_G[MTD_DeployAction.Type] = MTD_DeployAction
return MTD_DeployAction
