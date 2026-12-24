Config = {}

Config.openJobCreator = "jobcreator"
Config.reloadGarages = "reloadgarages"
Config.reloadStashes = "reloadstashes"

Config.NotificationSystem = "esx"

Config.AllowedGroups = {
    "servermanager",
    "generalmanager",
    "founder",
}

Config.npcModel = 'a_m_m_eastsa_02'

Config.JobMenuKey = 'F4'
Config.ReviveEvent = false
Config.EscortPosition = vector3(0.25, 0.55, 0.0)

Config.JobMenuItems = {
    gov = {
        cuff = { name = 'handcuffs', remove = true },
        uncuff = { name = 'handcuff_key' },
        search = { name = 'gov_badge' },
        escort = { name = 'gov_badge' },
        putInVehicle = { name = 'gov_badge' },
        takeOutOfVehicle = { name = 'gov_badge' },
        checkId = { name = 'gov_badge' },
        checkPlate = { name = 'radio' },
        unlockVehicle = { name = 'lockpick', remove = true },
        impoundVehicle = { name = 'radio' },
    },
    medical = {
        revive = { name = 'medikit', remove = true },
        heal = { name = 'bandage', remove = true },
        checkPatient = { name = 'medical_bag' },
        escort = { name = 'medical_bag' },
        putInVehicle = { name = 'medical_bag' },
        takeOutOfVehicle = { name = 'medical_bag' },
    },
    mechanic = {
        repairVehicle = { name = 'fixkit', remove = true },
        cleanVehicle = { name = 'sponge' },
        flipVehicle = { name = 'carjack' },
    },
}
