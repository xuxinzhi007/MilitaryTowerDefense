if isClient() then return end

require "MilitaryTowerDefense/MTD_Defs"
require "MilitaryTowerDefense/MTD_BaseConfig"
require "MilitaryTowerDefense/MTD_Utils"
require "MilitaryTowerDefense/MTD_Systems"

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

local function blank()
    return {
        version = 1,
        emplacements = {},
        bases = {},
    }
end

function MTD.getData()
    local data = ModData.getOrCreate(MTD.MODDATA_KEY)
    if not data.version then
        local b = blank()
        for k, v in pairs(b) do data[k] = v end
    end
    data.emplacements = data.emplacements or {}
    data.bases = data.bases or {}
    if data.baseSchema ~= MTD.BASE_SCHEMA and MTD.Base and MTD.Base.migrate and not MTD._migratingBases then
        MTD.Base.migrate(data)
    end
    return data
end

function MTD.saveTransmit()
    ModData.transmit(MTD.MODDATA_KEY)
end

function MTD.findEmplacementAt(x, y, z)
    local data = MTD.getData()
    local key = MTD.makeKey(x, y, z)
    return data.emplacements[key], key
end

function MTD.findBaseNear(x, y, z, radius)
    local data = MTD.getData()
    local best, bestD = nil, nil
    for _, base in pairs(data.bases) do
        if (base.z or 0) == (z or 0) then
            local range = radius
            if MTD.Base and MTD.Base.radiusOf then
                range = MTD.Base.radiusOf(base)
            end
            range = range or 40
            local d = MTD.dist2(x, y, base.x or 0, base.y or 0)
            if d <= range * range and (not bestD or d < bestD) then
                best, bestD = base, d
            end
        end
    end
    return best
end

function MTD.ensureBaseForAnchor(emp)
    local data = MTD.getData()
    local def = MTD.getDef(emp.type)
    if not def or not def.isBaseAnchor then
        return MTD.findBaseNear(emp.x, emp.y, emp.z, 40)
    end
    local id = emp.key
    local base = data.bases[id]
    if not base then
        local sb = MTD.getSandbox()
        local intervalHours = (sb.HordeIntervalDays or 7) * 24
        base = {
            id = id,
            x = emp.x,
            y = emp.y,
            z = emp.z,
            nextHordeAtHours = MTD.worldAgeHours() + intervalHours,
            warningSent = false,
            hordeActive = false,
            hordeWave = 0,
            hordeSpawned = 0,
            hordeTarget = 0,
            earlyTriggered = false,
            earlyBonus = 1.0,
            attractorOn = false,
            attractorBy = nil,
        }
        data.bases[id] = base
    else
        base.x, base.y, base.z = emp.x, emp.y, emp.z
    end
    emp.baseId = id
    return base
end

Events.OnInitGlobalModData.Add(function(isNewGame)
    local data = MTD.getData()
    -- 0.1.31: fill upgrade/sector defaults for older saves (behavior stays omni / unupgraded).
    if MTD.Base and MTD.Base.migrate then
        MTD.Base.migrate(data)
    end
    if data and data.emplacements then
        for _, emp in pairs(data.emplacements) do
            if emp.upReinforced == nil then emp.upReinforced = 0 end
            if emp.upAmmoRack == nil then emp.upAmmoRack = 0 end
            if emp.upOptics == nil then emp.upOptics = 0 end
            if emp.sector == nil or emp.sector == "" then
                emp.sector = "ALL"
            elseif MTD.normalizeSector then
                emp.sector = MTD.normalizeSector(emp.sector)
            end
        end
    end
    print("[MilitaryTowerDefense] ModData ready newGame=" .. tostring(isNewGame))
end)

print("[MilitaryTowerDefense] MTD_Persistence loaded (0.1.31)")
