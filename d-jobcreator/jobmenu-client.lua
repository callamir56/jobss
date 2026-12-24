local PLAYER_RANGE = 3.0
local VEHICLE_RANGE = 3.0
local SEAT_RANGE = 6.0

local CUFF_ANIM = { dict = 'mp_arresting', clip = 'idle', flag = 49 }
local HANDS_UP_ANIM = { dict = 'missminuteman_1ig_2', clip = 'handsup_enter', flag = 50 }
local ESCORTED_ANIMS = {
    cuffed = {
        walk = { dict = 'anim@move_m@prisoner_cuffed', clip = 'walk', flag = 1 },
        run = { dict = 'anim@move_m@trash', clip = 'run', flag = 1 },
    },
    free = {
        walk = { dict = 'move_m@generic', clip = 'walk', flag = 1 },
        run = { dict = 'move_m@generic', clip = 'run', flag = 1 },
    },
}

local PAIRED_POSITION = vector3(0.07, 0.58, 0.0)
local CHEST_BONE = 24818
local UNARMED = joaat('WEAPON_UNARMED')

local CUFF_CONTROLS = { 21, 22, 23, 24, 25, 37, 44, 45, 47, 58, 75, 140, 141, 142, 143, 257, 263, 264, 289 }
local ESCORT_CONTROLS = { 22, 24, 25, 44, 140, 141, 142, 257, 263, 264 }
local FREE_CONTROLS = { 0, 1, 2, 199, 200, 245, 249 }

local keybind
local menuData
local isOpen = false
local isBusy = false
local isCuffed = false
local isFrozen = false
local pairedWith
local escortTarget
local escortOfficer
local escortedAnim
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

local function setFrozen(value)
    if isFrozen ~= value then
        isFrozen = value
        FreezeEntityPosition(PlayerPedId(), value)
    end
end

local function holsterWeapon()
    local ped = PlayerPedId()
    if GetSelectedPedWeapon(ped) ~= UNARMED then
        TriggerEvent('ox_inventory:disarm', true)
        SetCurrentPedWeapon(ped, UNARMED, true)
    end
end

local function disableControls(controls)
    for _, control in ipairs(controls) do
        DisableControlAction(0, control, true)
    end
end

local function disableAllControls()
    DisableAllControlActions(0)
    for _, control in ipairs(FREE_CONTROLS) do
        EnableControlAction(0, control, true)
    end
end

local function updateInventoryLock()
    local locked = isCuffed or pairedWith ~= nil or escortOfficer ~= nil
    if locked and LocalPlayer.state.invBusy ~= true then
        LocalPlayer.state.invBusy = true
    elseif not locked then
        LocalPlayer.state.invBusy = false
    end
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

local function getClosestPoint(vehicle, coords)
    local min, max = GetModelDimensions(GetEntityModel(vehicle))
    local offset = GetOffsetFromEntityGivenWorldCoords(vehicle, coords.x, coords.y, coords.z)
    local closest = vector3(
        math.max(min.x, math.min(max.x, offset.x)),
        math.max(min.y, math.min(max.y, offset.y)),
        math.max(min.z, math.min(max.z, offset.z))
    )
    return GetOffsetFromEntityInWorldCoords(vehicle, closest.x, closest.y, closest.z)
end

local function getVehicleDistance(vehicle, coords)
    return #(getClosestPoint(vehicle, coords) - coords)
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
            if isDead() or isCuffed or pairedWith or escortOfficer then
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
        setFrozen(false)
        isBusy = false
        if not success then
            print(err)
        end
    end)
end

local function canUseMenu()
    return not isCuffed and not pairedWith and not escortOfficer and not isDead()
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

local function getDoorCoords(vehicle, seat)
    local coords = GetEntryPositionOfDoor(vehicle, seat + 1)
    if #(coords - GetEntityCoords(vehicle)) > 8.0 then
        return getClosestPoint(vehicle, GetEntityCoords(PlayerPedId()))
    end
    return coords
end

local function findSeat()
    local vehicle = getNearbyVehicles(SEAT_RANGE)[1]
    if not vehicle then
        return
    end

    local coords = GetEntityCoords(PlayerPedId())
    local result = { vehicle = vehicle.id }
    local door, closest

    for seat = GetVehicleModelNumberOfSeats(GetEntityModel(vehicle.entity)) - 2, 0, -1 do
        if IsVehicleSeatFree(vehicle.entity, seat) and (seat > 0 or not result.seat) then
            local seatDoor = getDoorCoords(vehicle.entity, seat)
            local distance = #(seatDoor - coords)
            if not closest or distance < closest then
                result.seat, door, closest = seat, seatDoor, distance
            end
        end
    end
    return result, door, vehicle.entity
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

local function isTargetDown(target)
    local state = Player(target.id).state
    return IsPedFatallyInjured(target.entity) or state.isDead == true or state.dead == true
end

local function walkTo(coords, distance, facing)
    local ped = PlayerPedId()
    local position = GetEntityCoords(ped)
    local offset = vector3(position.x - coords.x, position.y - coords.y, 0.0)
    local length = #offset

    if length > distance + 0.15 then
        local x = coords.x + offset.x / length * distance
        local y = coords.y + offset.y / length * distance
        local startedAt = GetGameTimer()
        TaskGoStraightToCoord(ped, x, y, position.z, 1.0, -1, GetHeadingFromVector_2d(-offset.x, -offset.y), 0.1)

        while GetGameTimer() - startedAt < 5000 do
            Wait(50)
            position = GetEntityCoords(ped)
            local isStuck = GetGameTimer() - startedAt > 1500 and GetEntitySpeed(ped) < 0.1
            if isStuck or not canUseMenu() or #vector3(position.x - x, position.y - y, 0.0) < 0.2 then
                break
            end
        end
    end

    if canUseMenu() then
        TaskTurnPedToFaceCoord(ped, facing.x, facing.y, facing.z, 500)
        Wait(500)
    end
end

local function approachTarget(kind, target)
    if kind == 'vehicle' then
        local coords = getClosestPoint(target.entity, GetEntityCoords(PlayerPedId()))
        walkTo(coords, 0.6, coords)
        return isTargetValid(kind, target)
    end

    local coords = GetEntityCoords(target.entity)
    local vehicle = GetVehiclePedIsIn(target.entity, false)

    if vehicle ~= 0 then
        local door = getClosestPoint(vehicle, GetEntityCoords(PlayerPedId()))
        for seat = -1, GetVehicleModelNumberOfSeats(GetEntityModel(vehicle)) - 2 do
            if GetPedInVehicleSeat(vehicle, seat) == target.entity then
                door = getDoorCoords(vehicle, seat)
                break
            end
        end
        walkTo(door, 0.9, coords)
        return isTargetValid(kind, target)
    end

    if isTargetDown(target) then
        local chest = GetPedBoneCoords(target.entity, CHEST_BONE, 0.0, 0.0, 0.0)
        walkTo(chest, 0.8, chest)
        return isTargetValid(kind, target)
    end

    walkTo(coords, 0.9, coords)
    return isTargetValid(kind, target) and #(GetEntityCoords(target.entity) - GetEntityCoords(PlayerPedId())) <= 2.0
end

local function prepareAction(action, kind, target)
    local isEscorting = kind == 'player' and escortTarget == target.id
    if IsPedInAnyVehicle(PlayerPedId(), true) or (isEscorting and action.id == 'escort') then
        return true
    end

    holsterWeapon()
    if not isEscorting then
        return approachTarget(kind, target)
    end

    if action.id == 'putInVehicle' then
        local extra, door, vehicle = findSeat()
        if door then
            walkTo(door, 0.6, GetEntityCoords(vehicle))
        end
        return true, extra
    end
    return true
end

local function runAction(typeId, action, kind, target)
    local isReady, extra = prepareAction(action, kind, target)
    if not canUseMenu() then
        return
    end
    if not isReady then
        return notifyError('menu_too_far')
    end

    if action.id == 'putInVehicle' and not extra then
        extra = findSeat()
    end
    if action.targetAnim then
        setFrozen(true)
    end

    local success, result, arg = lib.callback.await('d-jobcreator:jobMenu:start', false, typeId, action.id, target.id, extra)
    if not success then
        return notifyError(result, arg)
    end

    if not action.duration then
        return
    end
    if not canUseMenu() then
        TriggerServerEvent('d-jobcreator:jobMenu:cancel')
        return
    end

    local isDown = action.downAnim and isTargetDown(target)
    ClearPedSecondaryTask(PlayerPedId())

    local completed = lib.progressBar({
        duration = action.duration,
        label = action.progress,
        canCancel = action.canCancel ~= false,
        disable = { move = true, car = true, combat = true },
        anim = isDown and action.downAnim or action.anim,
        prop = not isDown and action.prop or nil,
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
        runAction(data.type, action, kind, target)
    end)
end)

local function attachToOfficer(officerPed, position)
    local ped = PlayerPedId()
    if IsEntityAttachedToEntity(ped, officerPed) then
        local coords = GetEntityCoords(ped)
        if #(GetOffsetFromEntityGivenWorldCoords(officerPed, coords.x, coords.y, coords.z) - position) < 0.4 then
            return
        end
    end
    AttachEntityToEntity(ped, officerPed, -1, position.x, position.y, position.z, 0.0, 0.0, 0.0, false, false, false, true, 2, true)
end

local function detachFromOfficer(officerPed)
    local ped = PlayerPedId()
    if not IsEntityAttached(ped) then
        return
    end

    DetachEntity(ped, true, false)
    if not officerPed or not DoesEntityExist(officerPed) then
        return
    end

    local from, to = GetEntityCoords(officerPed), GetEntityCoords(ped)
    local probe = StartExpensiveSynchronousShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1, ped, 4)
    local _, hit = GetShapeTestResult(probe)
    if hit == true or hit == 1 then
        SetEntityCoordsNoOffset(ped, from.x, from.y, from.z, false, false, false)
    end
end

RegisterNetEvent('d-jobcreator:jobMenu:paired', function(actionId, officerId)
    if not actionId then
        pairedWith = nil
        return
    end

    local officerPed = getPlayerPedFromServerId(officerId)
    if not officerPed or isDead() then
        return
    end

    local pairing = {}
    pairedWith = pairing
    closeMenu()
    if lib.progressActive() then
        lib.cancelProgress()
    end
    TriggerEvent('ox_inventory:closeInventory')
    holsterWeapon()

    local action = JobMenu.getAction('gov', actionId)
    ClearPedTasks(PlayerPedId())
    ClearPedSecondaryTask(PlayerPedId())
    attachToOfficer(officerPed, PAIRED_POSITION)
    playAnim(action.targetAnim)

    local endsAt = GetGameTimer() + action.duration + 2000
    while pairedWith == pairing and GetGameTimer() < endsAt do
        if isDead() or not DoesEntityExist(officerPed) then
            break
        end
        updateInventoryLock()
        disableAllControls()
        Wait(0)
    end

    stopAnim(action.targetAnim)
    if pairedWith and pairedWith ~= pairing then
        return
    end

    pairedWith = nil
    if not escortOfficer then
        detachFromOfficer(officerPed)
    end
    updateInventoryLock()
end)

local function applyCuffs()
    local ped = PlayerPedId()
    if not IsPedCuffed(ped) then
        SetEnableHandcuffs(ped, true)
        SetCurrentPedWeapon(ped, UNARMED, true)
    end

    updateInventoryLock()
    if not pairedWith and not isDead() and not isPlayingAnim(CUFF_ANIM) then
        playAnim(CUFF_ANIM)
    end
end

local function removeCuffs()
    SetEnableHandcuffs(PlayerPedId(), false)
    stopAnim(CUFF_ANIM)
    updateInventoryLock()
end

RegisterNetEvent('d-jobcreator:jobMenu:cuffed', function(value)
    if value == isCuffed then
        return
    end

    isCuffed = value
    pairedWith = nil
    if not value then
        return removeCuffs()
    end

    closeMenu()
    TriggerEvent('ox_inventory:closeInventory')
    holsterWeapon()

    CreateThread(function()
        local nextCheck = 0
        while isCuffed do
            if GetGameTimer() >= nextCheck then
                nextCheck = GetGameTimer() + 250
                applyCuffs()
            end
            disableControls(CUFF_CONTROLS)
            Wait(0)
        end
    end)
end)

local function canKeepEscorting()
    local ped = PlayerPedId()
    return not isDead() and not isCuffed and not pairedWith
        and not IsPedInAnyVehicle(ped, true) and not IsPedRagdoll(ped) and not IsPedSwimming(ped)
end

RegisterNetEvent('d-jobcreator:jobMenu:escorting', function(targetId)
    escortTarget = targetId or nil
    if not targetId then
        return
    end

    local anim = JobMenu.getAction('gov', 'escort').loop
    local nextCheck = 0
    while escortTarget == targetId do
        if GetGameTimer() >= nextCheck then
            nextCheck = GetGameTimer() + 250
            if not canKeepEscorting() then
                TriggerServerEvent('d-jobcreator:jobMenu:stopEscort')
                break
            end
            if not isBusy and not isPlayingAnim(anim) then
                playAnim(anim)
            end
        end
        disableControls(ESCORT_CONTROLS)
        Wait(0)
    end
    stopAnim(anim)
end)

local function getEscortedAnim(officerPed)
    local anims = isCuffed and ESCORTED_ANIMS.cuffed or ESCORTED_ANIMS.free
    if IsPedRunning(officerPed) or IsPedSprinting(officerPed) then
        return anims.run
    end
    return IsPedWalking(officerPed) and anims.walk or nil
end

local function updateEscortedAnim(anim)
    if escortedAnim and not anim then
        stopAnim(escortedAnim)
    end

    escortedAnim = anim
    if anim and not isPlayingAnim(anim) then
        playAnim(anim)
    end
end

RegisterNetEvent('d-jobcreator:jobMenu:escorted', function(officerId)
    if not officerId then
        local officerPed = escortOfficer and getPlayerPedFromServerId(escortOfficer)
        escortOfficer = nil
        updateEscortedAnim(nil)
        detachFromOfficer(officerPed)
        updateInventoryLock()
        return
    end

    escortOfficer = officerId
    closeMenu()
    if lib.progressActive() then
        lib.cancelProgress()
    end
    stopAnim(HANDS_UP_ANIM)
    holsterWeapon()
    if not isCuffed then
        lib.showTextUI('[X] Stop escort')
    end

    local nextRequest, nextCheck = 0, 0
    while escortOfficer == officerId do
        local officerPed = getPlayerPedFromServerId(officerId)
        local wantsRelease = not officerPed or isDead() or (not isCuffed and IsDisabledControlJustPressed(0, 73))

        if wantsRelease and GetGameTimer() >= nextRequest then
            nextRequest = GetGameTimer() + 1000
            TriggerServerEvent('d-jobcreator:jobMenu:stopEscort')
        end

        if GetGameTimer() >= nextCheck then
            nextCheck = GetGameTimer() + 100
            updateInventoryLock()
            if officerPed and not isDead() then
                attachToOfficer(officerPed, Config.EscortPosition)
                updateEscortedAnim(getEscortedAnim(officerPed))
            else
                updateEscortedAnim(nil)
                detachFromOfficer(officerPed)
            end
        end

        disableAllControls()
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
    if escortOfficer then
        lib.hideTextUI()
    end
    if escortOfficer or pairedWith then
        DetachEntity(PlayerPedId(), true, false)
        ClearPedTasks(PlayerPedId())
    end
    if isCuffed or escortOfficer or pairedWith then
        isCuffed, escortOfficer, pairedWith = false, nil, nil
        removeCuffs()
    end
    if escortTarget then
        stopAnim(JobMenu.getAction('gov', 'escort').loop)
    end
    setFrozen(false)
end)
