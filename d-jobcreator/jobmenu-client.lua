local PLAYER_RANGE = 3.0
local VEHICLE_RANGE = 3.0
local SEAT_RANGE = 6.0

local CUFF_ANIM = { dict = 'mp_arresting', clip = 'idle', flag = 49 }
local ARREST_ANIM = { dict = 'mp_arrest_paired', clip = 'crook_p2_back_left', flag = 33 }
local HANDS_UP_ANIM = { dict = 'missminuteman_1ig_2', clip = 'handsup_base', flag = 49 }

local CUFF_CONTROLS = { 21, 22, 23, 24, 25, 37, 44, 45, 47, 58, 75, 140, 141, 142, 143, 257, 263, 264, 289 }
local FREE_CONTROLS = { 0, 1, 2, 199, 200, 245, 249 }

local keybind
local menuData
local isOpen = false
local isBusy = false
local isCuffed = false
local isArrested = false
local escortTarget
local escortOfficer
local targets = {}

local function isDead()
    local state = LocalPlayer.state
    return IsPedFatallyInjured(PlayerPedId()) or state.isDead == true or state.dead == true
end

local function playAnim(anim, duration)
    lib.requestAnimDict(anim.dict)
    TaskPlayAnim(PlayerPedId(), anim.dict, anim.clip, 8.0, -8.0, duration or -1, anim.flag, 0.0, false, false, false)
    RemoveAnimDict(anim.dict)
end

local function isPlayingAnim(anim)
    return IsEntityPlayingAnim(PlayerPedId(), anim.dict, anim.clip, 3)
end

local function stopAnim(anim)
    StopAnimTask(PlayerPedId(), anim.dict, anim.clip, 2.0)
end

local function getPlayerPedFromServerId(serverId)
    local player = GetPlayerFromServerId(serverId)
    local ped = player ~= -1 and GetPlayerPed(player) or 0
    return ped ~= 0 and DoesEntityExist(ped) and ped or nil
end

local function getNetworkVehicle(netId)
    local timeout = GetGameTimer() + 2000
    while not NetworkDoesEntityExistWithNetworkId(netId) do
        if GetGameTimer() > timeout then
            return
        end
        Wait(50)
    end
    return NetworkGetEntityFromNetworkId(netId)
end

local function getVehicleDistance(vehicle, coords)
    local min, max = GetModelDimensions(GetEntityModel(vehicle))
    local offset = GetOffsetFromEntityGivenWorldCoords(vehicle, coords.x, coords.y, coords.z)
    local closest = vector3(
        math.max(min.x, math.min(max.x, offset.x)),
        math.max(min.y, math.min(max.y, offset.y)),
        math.max(min.z, math.min(max.z, offset.z))
    )
    return #(offset - closest)
end

local function sortByDistance(list)
    table.sort(list, function(first, second)
        return first.distance < second.distance
    end)
    return list
end

local function getNearbyVehicles(range)
    local coords = GetEntityCoords(PlayerPedId())
    local vehicles = {}

    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        if NetworkGetEntityIsNetworked(vehicle) and #(GetEntityCoords(vehicle) - coords) < range + 12.0 then
            local distance = getVehicleDistance(vehicle, coords)
            if distance <= range then
                vehicles[#vehicles + 1] = { id = NetworkGetNetworkIdFromEntity(vehicle), entity = vehicle, distance = distance }
            end
        end
    end
    return sortByDistance(vehicles)
end

local function getNearbyPlayers(range)
    local coords = GetEntityCoords(PlayerPedId())
    local players = {}

    for _, player in ipairs(GetActivePlayers()) do
        local ped = GetPlayerPed(player)
        if player ~= PlayerId() and DoesEntityExist(ped) then
            local distance = #(GetEntityCoords(ped) - coords)
            if distance <= range then
                players[#players + 1] = { id = GetPlayerServerId(player), entity = ped, distance = distance }
            end
        end
    end
    return sortByDistance(players)
end

local function pickNext(list, current)
    for index, target in ipairs(list) do
        if current and target.id == current.id then
            return list[index % #list + 1]
        end
    end
    return list[1]
end

local function getVehicleLabel(vehicle)
    local displayName = GetDisplayNameFromVehicleModel(GetEntityModel(vehicle))
    local label = GetLabelText(displayName)
    if label == 'NULL' then
        label = displayName
    end
    return ('%s [%s]'):format(label, GetVehicleNumberPlateText(vehicle):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function findPlayerTarget(current)
    local target
    if escortTarget then
        local ped = getPlayerPedFromServerId(escortTarget)
        target = ped and { id = escortTarget, entity = ped }
    else
        target = pickNext(getNearbyPlayers(PLAYER_RANGE), current)
    end

    if target then
        target.label = ('ID %d'):format(target.id)
    end
    return target
end

local function findVehicleTarget(current)
    local target = pickNext(getNearbyVehicles(VEHICLE_RANGE), current)
    if target then
        target.label = getVehicleLabel(target.entity)
    end
    return target
end

local finders = { player = findPlayerTarget, vehicle = findVehicleTarget }

local function isTargetValid(kind, target)
    if not target or not DoesEntityExist(target.entity) then
        return false
    end

    local coords = GetEntityCoords(PlayerPedId())
    if kind == 'vehicle' then
        return getVehicleDistance(target.entity, coords) <= VEHICLE_RANGE
    end
    return getPlayerPedFromServerId(target.id) == target.entity
        and #(GetEntityCoords(target.entity) - coords) <= PLAYER_RANGE
end

local function updateTargets(force)
    for kind in pairs(menuData.kinds) do
        if force or not isTargetValid(kind, targets[kind]) then
            targets[kind] = finders[kind](force and targets[kind] or nil)
        end
    end

    SendNUIMessage({
        action = 'jobMenu:targets',
        targets = {
            player = targets.player and targets.player.label or false,
            vehicle = targets.vehicle and targets.vehicle.label or false,
        },
    })
end

local function drawTargetMarker(target)
    if not target or not DoesEntityExist(target.entity) then
        return
    end

    local coords = GetEntityCoords(target.entity)
    local _, max = GetModelDimensions(GetEntityModel(target.entity))
    DrawMarker(2, coords.x, coords.y, coords.z + max.z + 0.35, 0.0, 0.0, 0.0, 180.0, 0.0, 0.0,
        0.2, 0.2, 0.2, 255, 255, 255, 180, false, true, 2, false, nil, nil, false)
end

local function closeMenu()
    if not isOpen then
        return
    end

    isOpen = false
    targets = {}
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'jobMenu:close' })
end

local function showMenu(info)
    isOpen = true
    targets = {}
    SendNUIMessage({
        action = 'jobMenu:open',
        label = menuData.label,
        key = keybind.currentKey,
        types = menuData.types,
        escorting = escortTarget ~= nil,
        info = info,
    })
    SetNuiFocus(true, true)
    updateTargets(true)

    CreateThread(function()
        local nextUpdate = GetGameTimer() + 250
        while isOpen do
            if isDead() or isCuffed or isArrested or escortOfficer then
                closeMenu()
                break
            end

            if GetGameTimer() >= nextUpdate then
                nextUpdate = GetGameTimer() + 250
                updateTargets(false)
            end

            drawTargetMarker(targets.player)
            drawTargetMarker(targets.vehicle)
            Wait(0)
        end
    end)
end

local function runExclusive(callback)
    if isBusy then
        return
    end

    isBusy = true
    CreateThread(function()
        local success, err = pcall(callback)
        isBusy = false
        if not success then
            print(err)
        end
    end)
end

local function canUseMenu()
    return not isCuffed and not isArrested and not escortOfficer and not isDead()
end

function canUseJobMenus()
    return not isOpen and not isBusy and canUseMenu()
end

local function openMenu()
    local data = lib.callback.await('d-jobcreator:jobMenu:get', false)
    if not data or not canUseMenu() or IsNuiFocused() then
        return
    end

    local types, kinds = {}, {}
    for _, typeId in ipairs(data.types) do
        local menu = JobMenu.getType(typeId)
        local groups = {}
        for _, group in ipairs(menu.groups) do
            local actions = {}
            for _, action in ipairs(group.actions) do
                actions[#actions + 1] = { id = action.id, label = action.label }
            end
            groups[#groups + 1] = { target = group.target, actions = actions }
            kinds[group.target] = true
        end
        types[#types + 1] = { id = menu.id, title = menu.title, groups = groups }
    end

    menuData = { label = data.label, types = types, kinds = kinds }
    showMenu()
end

keybind = lib.addKeybind({
    name = 'd_jobmenu_' .. Config.JobMenuKey:lower(),
    description = 'Job menu',
    defaultKey = Config.JobMenuKey,
    onPressed = function()
        if isOpen then
            closeMenu()
        elseif not isBusy and canUseMenu() and not IsNuiFocused() and not lib.progressActive() then
            runExclusive(openMenu)
        end
    end,
})

local function findSeat()
    local vehicle = getNearbyVehicles(SEAT_RANGE)[1]
    if not vehicle then
        return
    end

    local result = { vehicle = vehicle.id }
    for seat = GetVehicleModelNumberOfSeats(GetEntityModel(vehicle.entity)) - 2, 0, -1 do
        if IsVehicleSeatFree(vehicle.entity, seat) then
            result.seat = seat
            break
        end
    end
    return result
end

local function notifyError(key, ...)
    sendNotification('error', locale(key or 'menu_failed', ...), 3000)
end

local function watchSearch(target)
    CreateThread(function()
        Wait(1000)
        while LocalPlayer.state.invOpen do
            if not DoesEntityExist(target.entity) or #(GetEntityCoords(target.entity) - GetEntityCoords(PlayerPedId())) > PLAYER_RANGE + 1.0 then
                TriggerEvent('ox_inventory:closeInventory')
                break
            end
            Wait(250)
        end
    end)
end

local function runAction(typeId, action, target)
    local extra = action.id == 'putInVehicle' and findSeat() or nil

    if action.duration and not IsPedInAnyVehicle(PlayerPedId(), true) then
        TaskTurnPedToFaceEntity(PlayerPedId(), target.entity, 500)
        Wait(500)
    end

    local success, result, arg = lib.callback.await('d-jobcreator:jobMenu:start', false, typeId, action.id, target.id, extra)
    if not success then
        return notifyError(result, arg)
    end

    if not action.duration then
        return
    end

    local completed = lib.progressBar({
        duration = action.duration,
        label = action.progress,
        canCancel = action.canCancel ~= false,
        disable = { move = true, car = true, combat = true },
        anim = action.anim,
        prop = action.prop,
    })

    if not completed then
        TriggerServerEvent('d-jobcreator:jobMenu:cancel')
        return notifyError('menu_cancelled')
    end

    success, result, arg = lib.callback.await('d-jobcreator:jobMenu:finish', false)
    if not success then
        return notifyError(result, arg)
    end

    if action.id == 'search' then
        watchSearch(target)
    elseif result and canUseMenu() and not IsNuiFocused() then
        showMenu(result)
    end
end

RegisterNUICallback('jobMenuClose', function(_, cb)
    closeMenu()
    cb('ok')
end)

RegisterNUICallback('jobMenuRefresh', function(_, cb)
    if isOpen then
        updateTargets(true)
    end
    cb('ok')
end)

RegisterNUICallback('jobMenuHandsUp', function(_, cb)
    cb('ok')
    if isPlayingAnim(HANDS_UP_ANIM) then
        stopAnim(HANDS_UP_ANIM)
    elseif isOpen and not IsPedInAnyVehicle(PlayerPedId(), true) then
        playAnim(HANDS_UP_ANIM)
    end
end)

RegisterNUICallback('jobMenuAction', function(data, cb)
    cb('ok')
    if not isOpen or isBusy then
        return
    end

    local action, kind = JobMenu.getAction(data.type, data.action)
    local target = action and targets[kind]
    if not target then
        return
    end

    closeMenu()
    runExclusive(function()
        runAction(data.type, action, target)
    end)
end)

RegisterNetEvent('d-jobcreator:jobMenu:arrest', function(officerId)
    local officerPed = getPlayerPedFromServerId(officerId)
    if not officerPed or isArrested then
        return
    end

    isArrested = true
    if lib.progressActive() then
        lib.cancelProgress()
    end

    local ped = PlayerPedId()
    local coords = GetOffsetFromEntityInWorldCoords(officerPed, -0.1, 0.45, 0.0)
    ClearPedTasks(ped)
    SetEntityHeading(ped, GetEntityHeading(officerPed) + 20.0)
    SetEntityCoordsNoOffset(ped, coords.x, coords.y, coords.z, true, false, false)
    playAnim(ARREST_ANIM, 4500)

    local endsAt = GetGameTimer() + 4500
    while not isCuffed and GetGameTimer() < endsAt do
        DisableAllControlActions(0)
        for _, control in ipairs(FREE_CONTROLS) do
            EnableControlAction(0, control, true)
        end
        Wait(0)
    end

    stopAnim(ARREST_ANIM)
    isArrested = false
end)

local function applyCuffs()
    local ped = PlayerPedId()
    if not IsPedCuffed(ped) then
        SetEnableHandcuffs(ped, true)
        SetCurrentPedWeapon(ped, joaat('WEAPON_UNARMED'), true)
    end

    if LocalPlayer.state.invBusy ~= true then
        LocalPlayer.state.invBusy = true
    end

    if not isDead() and not isPlayingAnim(CUFF_ANIM) then
        playAnim(CUFF_ANIM)
    end
end

local function removeCuffs()
    SetEnableHandcuffs(PlayerPedId(), false)
    stopAnim(CUFF_ANIM)
    LocalPlayer.state.invBusy = false
end

RegisterNetEvent('d-jobcreator:jobMenu:cuffed', function(value)
    if value == isCuffed then
        return
    end

    isCuffed = value
    if not value then
        return removeCuffs()
    end

    closeMenu()
    TriggerEvent('ox_inventory:closeInventory')
    TriggerEvent('ox_inventory:disarm', true)

    CreateThread(function()
        local nextCheck = 0
        while isCuffed do
            if GetGameTimer() >= nextCheck then
                nextCheck = GetGameTimer() + 250
                applyCuffs()
            end
            for _, control in ipairs(CUFF_CONTROLS) do
                DisableControlAction(0, control, true)
            end
            Wait(0)
        end
    end)
end)

RegisterNetEvent('d-jobcreator:jobMenu:escorting', function(targetId)
    escortTarget = targetId or nil
    if not targetId then
        return
    end

    local action = JobMenu.getAction('gov', 'escort')
    while escortTarget == targetId do
        if isDead() or isCuffed or IsPedInAnyVehicle(PlayerPedId(), true) then
            TriggerServerEvent('d-jobcreator:jobMenu:stopEscort')
            break
        end
        if not isBusy and not isPlayingAnim(action.loop) then
            playAnim(action.loop)
        end
        Wait(250)
    end
    stopAnim(action.loop)
end)

RegisterNetEvent('d-jobcreator:jobMenu:escorted', function(officerId)
    escortOfficer = officerId or nil
    if not officerId then
        DetachEntity(PlayerPedId(), true, false)
        return
    end

    closeMenu()
    if not isCuffed then
        lib.showTextUI('[X] Stop escort')
    end

    local nextRequest = 0
    while escortOfficer == officerId do
        local ped = PlayerPedId()
        local officerPed = getPlayerPedFromServerId(officerId)
        local wantsRelease = not officerPed or isDead() or (not isCuffed and IsDisabledControlJustPressed(0, 73))

        if wantsRelease and GetGameTimer() >= nextRequest then
            nextRequest = GetGameTimer() + 1000
            TriggerServerEvent('d-jobcreator:jobMenu:stopEscort')
        end

        if officerPed and not isDead() then
            if not IsEntityAttachedToEntity(ped, officerPed) then
                AttachEntityToEntity(ped, officerPed, 11816, 0.54, 0.54, 0.0, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
            end
        elseif IsEntityAttached(ped) then
            DetachEntity(ped, true, false)
        end

        DisableAllControlActions(0)
        for _, control in ipairs(FREE_CONTROLS) do
            EnableControlAction(0, control, true)
        end
        Wait(0)
    end

    lib.hideTextUI()
end)

RegisterNetEvent('d-jobcreator:jobMenu:enterVehicle', function(netId, seat)
    local vehicle = getNetworkVehicle(netId)
    if vehicle then
        local ped = PlayerPedId()
        DetachEntity(ped, true, false)
        TaskWarpPedIntoVehicle(ped, vehicle, seat)
    end
end)

RegisterNetEvent('d-jobcreator:jobMenu:leaveVehicle', function()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 then
        return
    end

    if isDead() then
        local min = GetModelDimensions(GetEntityModel(vehicle))
        local coords = GetOffsetFromEntityInWorldCoords(vehicle, min.x - 0.8, 0.0, 0.0)
        SetEntityCoords(ped, coords.x, coords.y, coords.z, false, false, false, false)
    else
        TaskLeaveVehicle(ped, vehicle, 16)
    end
end)

RegisterNetEvent('d-jobcreator:jobMenu:healed', function()
    local ped = PlayerPedId()
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    ClearPedBloodDamage(ped)
    ResetPedVisibleDamage(ped)
end)

RegisterNetEvent('d-jobcreator:jobMenu:revived', function()
    local ped = PlayerPedId()
    if IsPedFatallyInjured(ped) then
        local coords = GetEntityCoords(ped)
        NetworkResurrectLocalPlayer(coords.x, coords.y, coords.z, GetEntityHeading(ped), true, false)
        ped = PlayerPedId()
    end
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    ClearPedBloodDamage(ped)
    ClearPedTasks(ped)
    TriggerServerEvent('esx:onPlayerSpawn')
    TriggerEvent('esx:onPlayerSpawn')
end)

local vehicleActions = {
    unlockVehicle = function(vehicle)
        SetVehicleDoorsLocked(vehicle, 1)
        SetVehicleDoorsLockedForAllPlayers(vehicle, false)
    end,
    repairVehicle = function(vehicle)
        SetVehicleFixed(vehicle)
        SetVehicleDeformationFixed(vehicle)
        SetVehicleEngineHealth(vehicle, 1000.0)
        SetVehicleBodyHealth(vehicle, 1000.0)
        SetVehiclePetrolTankHealth(vehicle, 1000.0)
        SetVehicleUndriveable(vehicle, false)
    end,
    cleanVehicle = function(vehicle)
        SetVehicleDirtLevel(vehicle, 0.0)
        WashDecalsFromVehicle(vehicle, 1.0)
    end,
    flipVehicle = function(vehicle)
        SetEntityRotation(vehicle, 0.0, 0.0, GetEntityHeading(vehicle), 2, true)
        SetVehicleOnGroundProperly(vehicle)
    end,
}

RegisterNetEvent('d-jobcreator:jobMenu:applyVehicle', function(netId, actionId)
    local vehicle = getNetworkVehicle(netId)
    if not vehicle then
        return
    end

    local timeout = GetGameTimer() + 1000
    while not NetworkHasControlOfEntity(vehicle) and GetGameTimer() < timeout do
        NetworkRequestControlOfEntity(vehicle)
        Wait(50)
    end
    vehicleActions[actionId](vehicle)
end)

AddEventHandler('esx:onPlayerSpawn', function()
    if isCuffed or escortOfficer then
        TriggerServerEvent('d-jobcreator:jobMenu:respawned')
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then
        return
    end

    if isOpen then
        SetNuiFocus(false, false)
    end
    if isCuffed then
        removeCuffs()
    end
    if escortOfficer then
        DetachEntity(PlayerPedId(), true, false)
        lib.hideTextUI()
    end
end)
