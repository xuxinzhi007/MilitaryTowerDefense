if isClient() then return end

-- 数值集中在这里，方便以后改平衡。结构参考 Living Fellows 的职务表、命令分组和远征阶段
-- （MIT，Copyright (c) 2026 Living Fellows contributors）。
-- 本文件是 Firebase 自己的配置，不是 vendor 脚本。许可全文：vendor/living-fellows/LICENSE。

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

MTD.Army = MTD.Army or {}

MTD.Army.Config = {
    version = 1,

    -- 压力 0–100。四级：低 / 中 / 高 / 崩溃。麻木不仁的上限卡在崩溃线下面。
    stress = {
        low = 25,
        mid = 50,
        high = 75,
        panic = 100,
        numbCap = 74,
        gain = {
            zombieNear = 4,
            zombieClose = 8,
            chased = 12,
            injured = 6,
            allyDown = 15,
            outdoor = 5,
        },
        loss = {
            safe = 6,
            rest = 4,
            companion = 3,
        },
        nearTiles = 20,
        closeTiles = 8,
        chaseTiles = 6,
        companionTiles = 8,
        -- 每 10 游戏分钟，高压力 / 崩溃的逃兵检定。
        desertHigh = 0.08,
        desertPanic = 0.35,
        takeGear = 0.50,
        traits = {
            coward = { gain = 1.60, loss = 0.50 },
            brave = { gain = 0.55, loss = 1.00 },
            numb = { cap = 74 },
            agoraphobic = { outdoor = 5 },
            jumpy = {},
        },
    },

    -- 每 10 游戏分钟移动的格数。临时命令默认持续的游戏小时。
    moveTilesPerTenMin = 25,
    orderHours = 1,
    trainHours = 3,
    retrainHours = 1,
    squadSize = 5,

    -- 0 = 不限制世界上的幸存者数量。性能保护和编制是两件事。
    worldSurvivorCap = 0,
    spawnChance = 0.35,
    spawnMinDist = 25,
    spawnMaxDist = 70,
    recruitDist = 8,
    talkDist = 6,

    radius = {
        squad = 30,
        platoon = 40,
        company = 55,
        battalion = 75,
    },

    -- 建制内小队数。超出时默认只提示。enforceCap 为真才拒绝。
    squadCap = {
        squad = 1,
        platoon = 3,
        company = 6,
        battalion = 12,
    },

    ranks = {
        { id = "sfc", merit = 0 },
        { id = "2lt", merit = 40 },
        { id = "cpt", merit = 80 },
        { id = "ltc", merit = 120 },
    },
    echelons = {
        { id = "squad", merit = 0 },
        { id = "platoon", merit = 50 },
        { id = "company", merit = 100 },
        { id = "battalion", merit = 180 },
    },
    techs = {
        { id = "field", merit = 0 },
        { id = "reinforced", merit = 60 },
        { id = "fire_support", merit = 120 },
        { id = "battalion_support", merit = 200 },
    },

    -- 三档武装。班组是已有工事。连级、营级使用现有堡垒贴图，没有新模型。
    -- 部署时若类型已在本表且未解锁，deployFromPlayer 会被拒绝。
    armament = {
        {
            id = "squad",
            tech = "field",
            echelon = "squad",
            types = { "MGNest", "SniperNest", "ShotgunNest", "GrenadeNest", "Claymore", "Mortar" },
        },
        {
            id = "company",
            tech = "fire_support",
            echelon = "company",
            types = { "HMGNest", "HeavyMortar", "FlamerNest" },
            ammo = {
                HMGNest = "Base.556Bullets",
                HeavyMortar = "MilitaryTowerDefense.MortarShell",
                FlamerNest = "Base.PetrolCan",
            },
        },
        {
            id = "battalion",
            tech = "battalion_support",
            echelon = "battalion",
            types = { "FireMission" },
            ammo = {
                FireMission = "MilitaryTowerDefense.SignalFlare",
            },
        },
    },

    roles = { "combat", "scout", "collect", "medic", "engineer", "logistics", "corpse" },

    -- 士兵武器和弹药口径。口径沿用工事已经在用的物品，不另造一套。
    kit = {
        combat = { weapon = "Base.AssaultRifle", ammo = "Base.556Bullets", tool = "Base.HuntingKnife" },
        scout = { weapon = "Base.HuntingRifle", ammo = "Base.308Bullets", tool = "Base.HuntingKnife" },
        collect = { weapon = "Base.Pistol", ammo = "Base.Bullets9mm", tool = "Base.Bag_Schoolbag" },
        medic = { weapon = "Base.Pistol", ammo = "Base.Bullets9mm", tool = "Base.Bandage" },
        engineer = { weapon = "Base.Pistol", ammo = "Base.Bullets9mm", tool = "Base.Hammer" },
        logistics = { weapon = "Base.Pistol", ammo = "Base.Bullets9mm", tool = "Base.Hammer" },
        corpse = { weapon = "Base.HuntingKnife", ammo = nil, tool = "Base.Gloves_LeatherGloves" },
    },

    trainNeed = {
        { fullType = "WEAPON", count = 1 },
        { fullType = "Base.Bandage", count = 1 },
    },

    forage = {
        outboundPad = 40,
        lossInjury = 0.12,
        lossDeath = 0.04,
        lossDrop = 0.08,
        loot = {
            { fullType = "Base.556Bullets", n = 12, w = 30 },
            { fullType = "Base.308Bullets", n = 8, w = 16 },
            { fullType = "Base.ShotgunShells", n = 8, w = 12 },
            { fullType = "Base.Bandage", n = 2, w = 14 },
            { fullType = "Base.ScrapMetal", n = 2, w = 14 },
            { fullType = "MilitaryTowerDefense.FieldRepairKit", n = 1, w = 6 },
            { fullType = "MilitaryTowerDefense.MortarShell", n = 1, w = 4 },
            { fullType = "Base.Bullets9mm", n = 8, w = 10 },
        },
    },

    combat = {
        range = 12,
        damage = 0.35,
        ammoPerShot = 1,
        maxShots = 8,
        bite = 12,
        infect = 0.15,
        tickMs = 2000,
    },

    medicItem = { "MilitaryTowerDefense.FieldMedkit", "Base.Bandage" },
    repairKit = "MilitaryTowerDefense.FieldRepairKit",
    repairScrap = { "Base.ScrapMetal", "Base.SheetMetal", "Base.SmallSheetMetal", "Base.Plank" },
    healKit = 0.50,
    healScrap = 0.25,
    squadAmmoTarget = 30,
    names = {
        male = { "Miller", "Reed", "Carter", "Hayes", "Brooks", "Cooper", "Bennett", "Foster" },
        female = { "Hayes", "Brooks", "Ward", "Coleman", "Parker", "Reed", "Bennett", "Foster" },
        givenM = { "James", "Robert", "Daniel", "Thomas", "Paul", "Mark", "Steven", "Andrew" },
        givenF = { "Mary", "Linda", "Karen", "Susan", "Nancy", "Lisa", "Sarah", "Laura" },
    },
    professions = { "veteran", "doctor", "carpenter", "police", "unemployed", "ranger", "mechanic", "nurse" },
    traits = { "coward", "brave", "numb", "agoraphobic", "jumpy", "steady" },
}

function MTD.Army.indexOf(list, id)
    if not list then return nil end
    for i = 1, #list do
        if list[i].id == id then return i end
    end
    return nil
end

function MTD.Army.rankIndex(id)
    return MTD.Army.indexOf(MTD.Army.Config.ranks, id) or 1
end

function MTD.Army.echelonIndex(id)
    return MTD.Army.indexOf(MTD.Army.Config.echelons, id) or 1
end

function MTD.Army.techIndex(id)
    return MTD.Army.indexOf(MTD.Army.Config.techs, id) or 1
end

function MTD.Army.armamentByType(typeKey)
    local tiers = MTD.Army.Config.armament
    for i = 1, #tiers do
        local types = tiers[i].types
        for j = 1, #types do
            if types[j] == typeKey then return tiers[i] end
        end
    end
    return nil
end

function MTD.Army.kitFor(role)
    local kit = MTD.Army.Config.kit[role or "combat"] or MTD.Army.Config.kit.combat
    return kit
end

print("[MilitaryTowerDefense] MTD_ArmyConfig loaded")
