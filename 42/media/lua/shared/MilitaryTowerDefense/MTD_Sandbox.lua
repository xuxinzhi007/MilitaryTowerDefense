-- Read Build 42 custom sandbox options with safe defaults.
-- Option ids match 42/media/sandbox-options.txt (SandboxVars.MilitaryTowerDefense.*)
-- Keep DEFAULTS as the single source of truth for fallbacks and default gameplay.

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Defaults match sandbox-options.txt. Changing either place without the other
-- makes old saves and missing options behave differently from the UI.
local DEFAULTS = {
    EnablePeriodicHorde = true,
    HordeIntervalDays = 7,
    WarningHours = 12,
    -- 0.1.19: war-mod difficulty. Wave 1 = 60, +22 per wave, cap 220.
    HordeBaseCount = 60,
    HordePerWaveBonus = 22,
    HordeMaxCount = 220,
    HordeSpawnRadius = 35,
    -- 0.1.21: was hardcoded 12 in MTD_Horde.tickHordeSpawn.
    HordeSpawnBatchSize = 12,
    -- 0.1.21: keep tagged horde zombies pathing toward the base as a wave.
    HordeKeepChase = true,
    AllowEarlyTrigger = true,
    EarlyRewardMult = 1.5,
    -- 0.1.21: combat world-sound attraction (not base self-pull).
    EnableCombatAttract = true,
    -- 0.1.24: default 3.0 so sustained heavy fire reaches much farther loaded zombies
    -- (MG 165 / sniper 225 / mortar launch 270 / claymore 150). Still 0..5 adjustable.
    CombatAttractMult = 3.0,
    -- Default false: mortar landing still does not attract (same as 0.1.19).
    MortarImpactAttract = false,
    TurretDamageMult = 1.0,
    TurretRangeMult = 1.0,
    AmmoUseMult = 1.0,
    RequirePowerForDevices = true,
    -- RESERVED 0.1.21: no smart-zombie AI yet. Kept off and ignored by gameplay code.
    EnableSmartZombies = false,
    DebugFastHorde = false,
    -- 0.1.31: upgrades + firing sectors. Defaults keep old-save feel (on, max 3).
    EnableUpgrades = true,
    MaxUpgradeLevel = 3,
    EnableSectors = true,
}

local function readOpt(name, fallback)
    local page = SandboxVars and SandboxVars.MilitaryTowerDefense
    if page and page[name] ~= nil then
        return page[name]
    end
    return fallback
end

local function clampNumber(v, lo, hi, fallback)
    if type(v) ~= "number" then return fallback end
    if lo ~= nil and v < lo then return lo end
    if hi ~= nil and v > hi then return hi end
    return v
end

function MTD.getSandbox()
    local s = {}
    for k, v in pairs(DEFAULTS) do
        s[k] = readOpt(k, v)
    end
    -- Soft clamps so a broken save / out-of-range value cannot crash combat.
    s.HordeSpawnBatchSize = math.floor(clampNumber(s.HordeSpawnBatchSize, 1, 40, DEFAULTS.HordeSpawnBatchSize) + 0.0001)
    s.CombatAttractMult = clampNumber(s.CombatAttractMult, 0.0, 5.0, DEFAULTS.CombatAttractMult)
    s.TurretDamageMult = clampNumber(s.TurretDamageMult, 0.1, 5.0, DEFAULTS.TurretDamageMult)
    s.TurretRangeMult = clampNumber(s.TurretRangeMult, 0.5, 3.0, DEFAULTS.TurretRangeMult)
    s.AmmoUseMult = clampNumber(s.AmmoUseMult, 0.1, 5.0, DEFAULTS.AmmoUseMult)
    s.EarlyRewardMult = clampNumber(s.EarlyRewardMult, 1.0, 5.0, DEFAULTS.EarlyRewardMult)
    s.MaxUpgradeLevel = math.floor(clampNumber(s.MaxUpgradeLevel, 0, 5, DEFAULTS.MaxUpgradeLevel) + 0.0001)
    -- 0.1.19: saves created before this version stored the old defaults
    -- (25 / 8 / 120). Treat exactly those old defaults as the new defaults.
    if s.HordeBaseCount == 25 and s.HordePerWaveBonus == 8 and s.HordeMaxCount == 120 then
        s.HordeBaseCount = DEFAULTS.HordeBaseCount
        s.HordePerWaveBonus = DEFAULTS.HordePerWaveBonus
        s.HordeMaxCount = DEFAULTS.HordeMaxCount
    end
    if s.DebugFastHorde then
        -- Acceptance helper: 1 day interval, 1 hour warning
        if s.HordeIntervalDays > 1 then s.HordeIntervalDays = 1 end
        if s.WarningHours > 1 then s.WarningHours = 1 end
    end
    return s
end

-- Effective world-sound radius for kill-layer fire / claymore.
-- Returns 0 when combat attraction is disabled. Does not affect radio broadcast.
function MTD.combatAttractRadius(baseRadius)
    local sb = MTD.getSandbox()
    if not sb.EnableCombatAttract then
        return 0
    end
    local r = (baseRadius or 40) * (sb.CombatAttractMult or DEFAULTS.CombatAttractMult)
    if r < 0 then r = 0 end
    return math.floor(r + 0.5)
end

function MTD.combatAttractVolume(baseVolume)
    local sb = MTD.getSandbox()
    if not sb.EnableCombatAttract then
        return 0
    end
    return math.floor((baseVolume or 50) + 0.5)
end

print("[MilitaryTowerDefense] MTD_Sandbox loaded (0.1.31)")
