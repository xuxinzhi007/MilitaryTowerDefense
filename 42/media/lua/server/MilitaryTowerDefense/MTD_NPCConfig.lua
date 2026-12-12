-- MilitaryTowerDefense NPC configuration.
-- Adapted from Living Fellows (MIT). Copyright (c) 2026 Living Fellows: Companion contributors.
-- See THIRD_PARTY_LICENSES.txt. Not loaded from vendor at runtime.

if isClient() then return end

MilitaryTowerDefense = MilitaryTowerDefense or {}
local MTD = MilitaryTowerDefense

-- Stress numbers are the simple rules from design doc 11 section 15.
-- Personality only changes speed. Desensitized never reaches breakdown.
MTD.NPCConfig = {
    stress = {
        zombieNear = 0.35,
        zombieClose = 0.9,
        chased = 2.2,
        injured = 1.4,
        companionDown = 16,
        safe = 1.1,
        rest = 2.0,
        companionNear = 0.55,
        outdoor = 0.45,
        nearRadius = 14,
        closeRadius = 6,
        companionRadius = 8,
        safeRadius = 40,
        levels = { 25, 50, 75 },
        cap = 100,
        personality = {
            cowardly = { up = 1.65, down = 0.5 },
            brave = { up = 0.55, down = 1 },
            desensitized = { up = 1, down = 1, cap = 74 },
            agoraphobic = { up = 1, down = 1, outdoor = 1.15 },
            jumpy = { up = 1, down = 1, speed = 1.25 },
        },
    },
    desert = {
        highPerMinute = 0.04,
        breakdownPerMinute = 0.18,
        keepGearChance = 50,
    },
    grab = {
        range = 1.25,
        bitePerSecond = 0.4,
        biteDamage = 6,
        turnChance = 55,
    },
    combat = {
        meleeRange = 1.45,
        fireRange = 16,
        cooldownMs = 850,
        gunAmmo = 15,
    },
    move = {
        tilesPerSecond = 1.2,
        arrive = 0.45,
        stuckMs = 450,
        garrisonRadius = 18,
    },
    personalityOrder = { "cowardly", "brave", "desensitized", "agoraphobic", "jumpy" },
    traits = {
        cowardly = "COWARDLY",
        brave = "BRAVE",
        desensitized = "DESENSITIZED",
        agoraphobic = "AGORAPHOBIC",
        jumpy = "ADRENALINE_JUNKIE",
    },
    -- Profession ids match CharacterProfession enum names verified in Build 42.22.2.
    professions = {
        unemployed = {
            enum = "UNEMPLOYED",
            items = { "Base.KitchenKnife" },
            skills = { Strength = 5, Fitness = 5 },
        },
        veteran = {
            enum = "VETERAN",
            outfit = "ArmyCamoGreen",
            items = { "Base.Pistol", "Base.Bullets9mm", "Base.Bullets9mm" },
            skills = { Aiming = 4, Reloading = 3, Strength = 6, Fitness = 6 },
        },
        police = {
            enum = "POLICE_OFFICER",
            outfit = "Police",
            items = { "Base.Pistol", "Base.Bullets9mm" },
            skills = { Aiming = 3, Reloading = 2, Strength = 5, Fitness = 5 },
        },
        doctor = {
            enum = "DOCTOR",
            items = { "Base.Bandage", "Base.Bandage", "Base.Scalpel" },
            skills = { Doctor = 4, Strength = 4, Fitness = 4 },
        },
        nurse = {
            enum = "NURSE",
            items = { "Base.Bandage", "Base.Bandage" },
            skills = { Doctor = 3, Strength = 4, Fitness = 5 },
        },
        carpenter = {
            enum = "CARPENTER",
            items = { "Base.Hammer", "Base.Nails" },
            skills = { Woodwork = 4, Strength = 6, Fitness = 5 },
        },
        mechanic = {
            enum = "MECHANICS",
            items = { "Base.Screwdriver", "Base.Wrench" },
            skills = { Mechanics = 4, Electricity = 2, Strength = 5, Fitness = 5 },
        },
        ranger = {
            enum = "PARK_RANGER",
            items = { "Base.HuntingKnife" },
            skills = { Aiming = 2, Fitness = 6, Strength = 5 },
        },
        firefighter = {
            enum = "FIRE_OFFICER",
            items = { "Base.Axe" },
            skills = { Strength = 7, Fitness = 6 },
        },
    },
    professionOrder = {
        "unemployed", "veteran", "police", "doctor", "nurse",
        "carpenter", "mechanic", "ranger", "firefighter",
    },
    labels = {
        personality = {
            cowardly = { cn = "畏首畏尾", en = "Cowardly" },
            brave = { cn = "无所畏惧", en = "Brave" },
            desensitized = { cn = "麻木不仁", en = "Desensitized" },
            agoraphobic = { cn = "开阔恐惧", en = "Agoraphobic" },
            jumpy = { cn = "心惊肉跳", en = "Adrenaline Junkie" },
        },
        profession = {
            unemployed = { cn = "无业", en = "Unemployed" },
            veteran = { cn = "退伍军人", en = "Veteran" },
            police = { cn = "警察", en = "Police Officer" },
            doctor = { cn = "医生", en = "Doctor" },
            nurse = { cn = "护士", en = "Nurse" },
            carpenter = { cn = "木匠", en = "Carpenter" },
            mechanic = { cn = "技工", en = "Mechanic" },
            ranger = { cn = "公园管理员", en = "Park Ranger" },
            firefighter = { cn = "消防员", en = "Fire Officer" },
        },
        role = {
            survivor = { cn = "幸存者", en = "Survivor" },
            recruit = { cn = "新兵", en = "Recruit" },
            soldier = { cn = "士兵", en = "Soldier" },
        },
        state = {
            survive = { cn = "求生", en = "Surviving" },
            hide = { cn = "躲藏", en = "Hiding" },
            chased = { cn = "被追", en = "Chased" },
            call = { cn = "呼救", en = "Calling" },
            observe = { cn = "观察", en = "Watching" },
            fight = { cn = "战斗", en = "Fighting" },
            follow = { cn = "跟随", en = "Following" },
            move = { cn = "移动", en = "Moving" },
            garrison = { cn = "驻守", en = "Garrison" },
            rest = { cn = "休息", en = "Resting" },
            duty = { cn = "职务", en = "Duty" },
            drive = { cn = "开车", en = "Driving" },
            dead = { cn = "死亡", en = "Dead" },
            turned = { cn = "转变", en = "Turned" },
        },
        duty = {
            combat = { cn = "战斗", en = "Combat" },
            scout = { cn = "侦察", en = "Scout" },
            gather = { cn = "收集", en = "Gather" },
            medic = { cn = "医疗", en = "Medic" },
            engineer = { cn = "工兵", en = "Engineer" },
            logistics = { cn = "后勤", en = "Logistics" },
            corpse = { cn = "尸体处理", en = "Corpse detail" },
            drive = { cn = "开车", en = "Drive" },
        },
        stress = {
            low = { cn = "低", en = "Low" },
            mid = { cn = "中", en = "Medium" },
            high = { cn = "高", en = "High" },
            breakdown = { cn = "崩溃", en = "Breakdown" },
        },
    },
    onlineIdBase = 30000,
    playerIndex = 3,
}

print("[MilitaryTowerDefense] MTD_NPCConfig loaded")
