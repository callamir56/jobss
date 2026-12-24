local ox_inventory = exports.ox_inventory

local jobMenus = {}
local pending = {}
local paired = {}
local cuffed = {}
local escorts = {}
local escortedBy = {}
local revivedAt = {}

local function loadJobMenus()
    local loaded = {}
    local rows = readJobData('SELECT name, job_menu FROM jobs WHERE job_menu IS NOT NULL')

    for _, row in ipairs(rows) do
        local enabled = {}
        for _, typeId in ipairs(json.decode(row.job_menu) or {}) do
            if JobMenu.getType(typeId) then
                enabled[typeId] = true
            end
        end
        loaded[row.name] = enabled
    end

    jobMenus = loaded
end

AddEventHandler('d-jobcreator:loadJobMenus', loadJobMenus)

AddEventHandler('d-jobcreator:jobRenamed', function(oldName, newName)
    jobMenus[oldName], jobMenus[newName] = nil, jobMenus[oldName]
    loadJobMenus()
end)

AddEventHandler('d-jobcreator:databaseReady', function()
    loadJobMenus()

    local reported = {}
    for _, items in pairs(Config.JobMenuItems) do
        for _, item in pairs(items) do
            if item and not reported[item.name] and not ox_inventory:Items(item.name) then
                reported[item.name] = true
                print(('^3Item "%s" is missing in ox_inventory/data/items.lua^0'):format(item.name))
            end
        end
    end
end)

local function getEnabledTypes(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    local job = xPlayer and xPlayer.job
    return job and jobMenus[job.name], job
end

local function isDead(playerId)
    if GetResourceState('esx_death') == 'started' then
        return exports.esx_death:IsDead(playerId) == true
    end

    local state = Player(playerId).state
    return state.isDead == true or state.dead == true or GetEntityHealth(GetPlayerPed(playerId)) < 100
end

local function isInVehicle(ped)
    return GetVehiclePedIsIn(ped, false) ~= 0
end

local function getVehicle(netId)
    if type(netId) ~= 'number' then
        return
    end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if entity and entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == 2 then
        return entity
    end
end

local function getDistance(first, second)
    return #(GetEntityCoords(first) - GetEntityCoords(second))
end

local function releaseEscort(officer)
    local target = escorts[officer]
    if not target then
        return
    end

    escorts[officer] = nil
    escortedBy[target] = nil
    TriggerClientEvent('d-jobcreator:jobMenu:escorted', target, false)
    TriggerClientEvent('d-jobcreator:jobMenu:escorting', officer, false)
end

local function releaseTarget(target)
    if escortedBy[target] then
        releaseEscort(escortedBy[target])
    end
end

local function setCuffed(target, value)
    cuffed[target] = value or nil
    TriggerClientEvent('d-jobcreator:jobMenu:cuffed', target, value ~= false)
end

local function isPaired(playerId, ctx)
    local current = paired[playerId]
    return current ~= nil and current ~= ctx
        and GetGameTimer() - current.startedAt < current.action.duration + 5000
end

local function startPaired(ctx)
    releaseEscort(ctx.target)
    releaseTarget(ctx.target)
    paired[ctx.target] = ctx
    TriggerClientEvent('d-jobcreator:jobMenu:paired', ctx.target, ctx.action.id, ctx.src)
end

local function endPaired(ctx)
    if ctx and paired[ctx.target] == ctx then
        paired[ctx.target] = nil
        TriggerClientEvent('d-jobcreator:jobMenu:paired', ctx.target, false)
    end
end

local function cancelPending(src)
    local ctx = pending[src]
    pending[src] = nil
    endPaired(ctx)
end

local function applyToVehicle(ctx)
    local owner = NetworkGetEntityOwner(ctx.entity)
    if not owner or owner < 1 then
        owner = ctx.src
    end
    TriggerClientEvent('d-jobcreator:jobMenu:applyVehicle', owner, ctx.target, ctx.action.id)
    return true
end

local function revivePlayer(target)
    revivedAt[target] = GetGameTimer()
    if Config.ReviveEvent then
        TriggerClientEvent(Config.ReviveEvent, target)
    elseif GetResourceState('esx_death') == 'started' then
        exports.esx_death:Revive(target, 'ems')
    elseif GetResourceState('esx_ambulancejob') == 'started' then
        TriggerClientEvent('esx_ambulancejob:revive', target)
    else
        TriggerClientEvent('d-jobcreator:jobMenu:revived', target)
    end
end

local function trimPlate(plate)
    return (plate:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function getVehicleOwner(plate)
    local success, name = pcall(function()
        local vehicle = MySQL.single.await('SELECT owner FROM owned_vehicles WHERE plate = ?', { plate })
        local user = vehicle and MySQL.single.await('SELECT * FROM users WHERE identifier = ?', { vehicle.owner })
        return user and user.firstname and ('%s %s'):format(user.firstname, user.lastname or '')
    end)
    return success and name or nil
end

local rules = {}

rules.cuff = {
    check = function(ctx)
        if cuffed[ctx.target] then return 'menu_already_cuffed' end
        if isInVehicle(ctx.entity) then return 'menu_target_in_vehicle' end
        if isDead(ctx.target) then return 'menu_target_dead' end
    end,
    start = startPaired,
    run = function(ctx)
        setCuffed(ctx.target, ctx.item and ctx.item.remove and ctx.item.name or true)
        return true
    end,
}

rules.uncuff = {
    check = function(ctx)
        if not cuffed[ctx.target] then return 'menu_not_cuffed' end
        if isInVehicle(ctx.entity) then return 'menu_target_in_vehicle' end
    end,
    start = startPaired,
    run = function(ctx)
        local item = cuffed[ctx.target]
        setCuffed(ctx.target, false)
        if type(item) == 'string' then
            ox_inventory:AddItem(ctx.src, item, 1)
        end
        return true
    end,
}

rules.search = {
    run = function(ctx)
        TriggerClientEvent('ox_inventory:closeInventory', ctx.target)
        Wait(300)
        if ox_inventory:forceOpenInventory(ctx.src, 'player', ctx.target) then
            return true
        end
        return false, 'menu_search_failed'
    end,
}

rules.escort = {
    check = function(ctx)
        if escortedBy[ctx.target] then return 'menu_already_escorted' end
        if isDead(ctx.target) then return 'menu_target_dead' end
        if isInVehicle(ctx.entity) then return 'menu_target_in_vehicle' end
        if ctx.typeId == 'gov' and not cuffed[ctx.target] then return 'menu_must_be_cuffed' end
    end,
    run = function(ctx)
        releaseEscort(ctx.target)
        escorts[ctx.src] = ctx.target
        escortedBy[ctx.target] = ctx.src
        TriggerClientEvent('d-jobcreator:jobMenu:escorted', ctx.target, ctx.src)
        TriggerClientEvent('d-jobcreator:jobMenu:escorting', ctx.src, ctx.target)
        return true
    end,
}

rules.putInVehicle = {
    check = function(ctx)
        if isDead(ctx.target) then return 'menu_target_dead' end
        if isInVehicle(ctx.entity) then return 'menu_target_in_vehicle' end
        if ctx.typeId == 'gov' and not cuffed[ctx.target] then return 'menu_must_be_cuffed' end

        local extra = type(ctx.extra) == 'table' and ctx.extra or {}
        local vehicle = getVehicle(extra.vehicle)
        if not vehicle or getDistance(GetPlayerPed(ctx.src), vehicle) > 9.0 then return 'menu_no_vehicle' end
        if type(extra.seat) ~= 'number' or extra.seat < 0 then return 'menu_no_seat' end
        if GetPedInVehicleSeat(vehicle, extra.seat) ~= 0 then return 'menu_no_seat' end
    end,
    run = function(ctx)
        releaseTarget(ctx.target)
        TriggerClientEvent('d-jobcreator:jobMenu:enterVehicle', ctx.target, ctx.extra.vehicle, ctx.extra.seat)
        return true
    end,
}

rules.takeOutOfVehicle = {
    check = function(ctx)
        local vehicle = GetVehiclePedIsIn(ctx.entity, false)
        if vehicle == 0 then return 'menu_target_not_in_vehicle' end
        if GetEntitySpeed(vehicle) > 1.5 then return 'menu_vehicle_moving' end
    end,
    run = function(ctx)
        TriggerClientEvent('d-jobcreator:jobMenu:leaveVehicle', ctx.target)
        return true
    end,
}

rules.checkId = {
    run = function(ctx)
        local xTarget = ESX.GetPlayerFromId(ctx.target)
        local job = xTarget.job
        return true, {
            title = 'ID Card',
            rows = {
                { 'Name', xTarget.getName() },
                { 'Date of birth', xTarget.get('dateofbirth') or '-' },
                { 'Sex', xTarget.get('sex') or '-' },
                { 'Job', ('%s - %s'):format(job.label, job.grade_label) },
            },
        }
    end,
}

rules.checkPlate = {
    run = function(ctx)
        local plate = trimPlate(GetVehicleNumberPlateText(ctx.entity))
        return true, {
            title = 'Vehicle',
            rows = {
                { 'Plate', plate },
                { 'Owner', getVehicleOwner(plate) or 'Not registered' },
            },
        }
    end,
}

rules.unlockVehicle = {
    check = function(ctx)
        if GetVehicleDoorLockStatus(ctx.entity) <= 1 then return 'menu_vehicle_unlocked' end
    end,
    run = applyToVehicle,
}

rules.impoundVehicle = {
    check = function(ctx)
        for seat = -1, 6 do
            if GetPedInVehicleSeat(ctx.entity, seat) ~= 0 then return 'menu_vehicle_occupied' end
        end
    end,
    run = function(ctx)
        DeleteEntity(ctx.entity)
        return true
    end,
}

rules.revive = {
    check = function(ctx)
        if not isDead(ctx.target) then return 'menu_not_dead' end
    end,
    run = function(ctx)
        revivePlayer(ctx.target)
        return true
    end,
}

rules.heal = {
    check = function(ctx)
        if isDead(ctx.target) then return 'menu_target_dead' end
    end,
    run = function(ctx)
        TriggerClientEvent('d-jobcreator:jobMenu:healed', ctx.target)
        return true
    end,
}

rules.checkPatient = {
    run = function(ctx)
        local dead = isDead(ctx.target)
        local health = math.floor((GetEntityHealth(ctx.entity) - 100) / math.max(GetEntityMaxHealth(ctx.entity) - 100, 1) * 100 + 0.5)
        return true, {
            title = 'Patient',
            rows = {
                { 'Condition', dead and 'Unconscious' or 'Conscious' },
                { 'Health', ('%d%%'):format(dead and 0 or math.max(0, math.min(100, health))) },
            },
        }
    end,
}

rules.repairVehicle = { run = applyToVehicle }
rules.cleanVehicle = { run = applyToVehicle }
rules.flipVehicle = {
    check = function(ctx)
        local rotation = GetEntityRotation(ctx.entity)
        if math.abs(rotation.x) < 45.0 and math.abs(rotation.y) < 45.0 then return 'menu_vehicle_upright' end
    end,
    run = applyToVehicle,
}

local function validate(ctx)
    local enabled = getEnabledTypes(ctx.src)
    if not enabled or not enabled[ctx.typeId] then
        return 'no_permissions'
    end

    local ped = GetPlayerPed(ctx.src)
    if isDead(ctx.src) or cuffed[ctx.src] or escortedBy[ctx.src] or isPaired(ctx.src) then
        return 'menu_not_now'
    end
    if isInVehicle(ped) then
        return 'menu_leave_vehicle'
    end

    if ctx.targetType == 'player' then
        if type(ctx.target) ~= 'number' or ctx.target == ctx.src or not ESX.GetPlayerFromId(ctx.target) then
            return 'menu_no_target'
        end
        ctx.entity = GetPlayerPed(ctx.target)
        if ctx.entity == 0 then
            return 'menu_no_target'
        end
        if isPaired(ctx.target, ctx) then
            return 'menu_not_now'
        end
    else
        ctx.entity = getVehicle(ctx.target)
        if not ctx.entity then
            return 'menu_no_vehicle'
        end
    end

    if getDistance(ped, ctx.entity) > (ctx.targetType == 'player' and 5.0 or 12.0) then
        return 'menu_too_far'
    end

    if ctx.item then
        local definition = ox_inventory:Items(ctx.item.name)
        if not definition then
            return 'menu_item_not_registered', ctx.item.name
        end
        ctx.itemLabel = definition.label
        if (ox_inventory:Search(ctx.src, 'count', ctx.item.name) or 0) < 1 then
            return 'menu_missing_item', definition.label
        end
    end

    local check = rules[ctx.action.id].check
    return check and check(ctx)
end

local function execute(ctx)
    if ctx.item and ctx.item.remove and not ox_inventory:RemoveItem(ctx.src, ctx.item.name, 1) then
        return false, 'menu_missing_item', ctx.itemLabel
    end
    return rules[ctx.action.id].run(ctx)
end

lib.callback.register('d-jobcreator:jobMenu:get', function(src)
    local enabled, job = getEnabledTypes(src)
    if not enabled then
        return false
    end

    local types = {}
    for _, menu in ipairs(JobMenu.types) do
        if enabled[menu.id] then
            types[#types + 1] = menu.id
        end
    end
    return #types > 0 and { label = job.label, types = types }
end)

lib.callback.register('d-jobcreator:jobMenu:start', function(src, typeId, actionId, target, extra)
    cancelPending(src)

    local action, targetType = JobMenu.getAction(typeId, actionId)
    if not action then
        return false, 'no_permissions'
    end

    if actionId == 'escort' and escorts[src] then
        releaseEscort(src)
        return true
    end

    local ctx = {
        src = src,
        typeId = typeId,
        action = action,
        targetType = targetType,
        target = target,
        extra = extra,
        item = Config.JobMenuItems[typeId][actionId] or nil,
    }

    local err, arg = validate(ctx)
    if err then
        return false, err, arg
    end

    if not action.duration then
        return execute(ctx)
    end

    ctx.startedAt = GetGameTimer()
    pending[src] = ctx
    if rules[actionId].start then
        rules[actionId].start(ctx)
    end
    return true
end)

local function finishAction(ctx)
    if GetGameTimer() - ctx.startedAt < ctx.action.duration - 500 then
        return false, 'menu_cancelled'
    end

    local err, arg = validate(ctx)
    if err then
        return false, err, arg
    end
    return execute(ctx)
end

lib.callback.register('d-jobcreator:jobMenu:finish', function(src)
    local ctx = pending[src]
    pending[src] = nil
    if not ctx then
        return false, 'menu_cancelled'
    end

    local success, result, arg = finishAction(ctx)
    endPaired(ctx)
    return success, result, arg
end)

RegisterNetEvent('d-jobcreator:jobMenu:cancel', function()
    cancelPending(source)
end)

RegisterNetEvent('d-jobcreator:jobMenu:stopEscort', function()
    local src = source
    releaseEscort(src)

    local officer = escortedBy[src]
    if not officer then
        return
    end

    if not cuffed[src] or isDead(src) or getDistance(GetPlayerPed(src), GetPlayerPed(officer)) > 10.0 then
        releaseTarget(src)
    end
end)

RegisterNetEvent('d-jobcreator:jobMenu:respawned', function()
    local src = source
    releaseTarget(src)
    if cuffed[src] and GetGameTimer() - (revivedAt[src] or -30000) > 20000 then
        setCuffed(src, false)
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    releaseEscort(src)
    releaseTarget(src)
    cancelPending(src)
    paired[src] = nil
    cuffed[src] = nil
    revivedAt[src] = nil
end)

AddEventHandler('esx:playerLogout', function(playerId)
    releaseEscort(playerId)
    releaseTarget(playerId)
    cancelPending(playerId)
    if cuffed[playerId] then
        setCuffed(playerId, false)
    end
end)
