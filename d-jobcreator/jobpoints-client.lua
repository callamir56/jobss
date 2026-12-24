local ox_target = exports.ox_target

local MARKER_RANGE = 10.0
local TARGET_RANGE = 2.0
local CLOSE_RANGE = 4.0

local COMPONENTS = { 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local PROPS = { 0, 1, 2, 6, 7 }
local GENDERS = {
    [GetHashKey('mp_m_freemode_01')] = 'male',
    [GetHashKey('mp_f_freemode_01')] = 'female',
}
local CHANGE_ANIM = { dict = 'clothingtie', clip = 'try_tie_positive_a', flag = 49 }

local ICONS = {
    boss = 'fa-solid fa-briefcase',
    clothing = 'fa-solid fa-shirt',
    shop = 'fa-solid fa-cart-shopping',
}

local activePoints = {}
local refreshId = 0
local openKind
local isChanging = false

local function getGender()
    return GENDERS[GetEntityModel(PlayerPedId())]
end

local function readOutfit()
    local ped = PlayerPedId()
    local outfit = { components = {}, props = {} }

    for index, id in ipairs(COMPONENTS) do
        outfit.components[index] = {
            id = id,
            drawable = GetPedDrawableVariation(ped, id),
            texture = GetPedTextureVariation(ped, id),
        }
    end
    for index, id in ipairs(PROPS) do
        outfit.props[index] = {
            id = id,
            drawable = GetPedPropIndex(ped, id),
            texture = GetPedPropTextureIndex(ped, id),
        }
    end
    return outfit
end

local function applyOutfit(outfit)
    local ped = PlayerPedId()

    for _, part in ipairs(outfit.components) do
        SetPedComponentVariation(ped, part.id, part.drawable, part.texture, 0)
    end
    for _, part in ipairs(outfit.props) do
        if part.drawable < 0 then
            ClearPedProp(ped, part.id)
        else
            SetPedPropIndex(ped, part.id, part.drawable, math.max(part.texture, 0), true)
        end
    end
end

local function isWearing(outfit)
    local ped = PlayerPedId()
    for _, part in ipairs(outfit.components) do
        if (part.id == 4 or part.id == 11)
            and (GetPedDrawableVariation(ped, part.id) ~= part.drawable or GetPedTextureVariation(ped, part.id) ~= part.texture) then
            return false
        end
    end
    return true
end

local function getWornOutfit()
    local saved = LocalPlayer.state.jobOutfit
    return saved and saved.gender == getGender() and isWearing(saved.worn) and saved or nil
end

local function closeWindow()
    if openKind then
        openKind = nil
        SetNuiFocus(false, false)
        SendNUIMessage({ action = 'jobPoint:close' })
    end
end

local function openWindow(point, data)
    openKind = point.kind
    SendNUIMessage({ action = 'jobPoint:open', kind = point.kind, data = data })
    SetNuiFocus(true, true)

    CreateThread(function()
        while openKind == point.kind do
            if not canUseJobMenus() or #(GetEntityCoords(PlayerPedId()) - point.coords) > CLOSE_RANGE then
                closeWindow()
                break
            end
            Wait(250)
        end
    end)
end

local function canOpen()
    return not openKind and not isChanging and canUseJobMenus()
end

local function openPoint(point)
    if not canOpen() then
        return
    end

    local data = {}
    if point.kind ~= 'clothing' then
        data = lib.callback.await(('d-jobcreator:%s:get'):format(point.kind), false)
        if not data then
            return sendNotification('error', locale('point_no_access'), 3000)
        end
    end

    if canOpen() then
        openWindow(point, data)
    end
end

local function drawPointMarker(point)
    DrawMarker(2, point.coords.x, point.coords.y, point.coords.z, 0.0, 0.0, 0.0, 180.0, 0.0, 0.0,
        0.25, 0.25, 0.25, 33, 150, 243, 180, false, true, 2, false, nil, nil, false)
end

local function clearPoints()
    for _, point in ipairs(activePoints) do
        point.marker:remove()
        ox_target:removeZone(point.zone)
    end
    activePoints = {}
end

local function refreshPoints()
    refreshId = refreshId + 1
    local id = refreshId
    local points = lib.callback.await('d-jobcreator:jobPoints:get', false)
    if id ~= refreshId then
        return
    end

    clearPoints()
    for _, data in ipairs(points or {}) do
        local point = { kind = data.kind, coords = vector3(data.x, data.y, data.z) }
        point.marker = lib.points.new({ coords = point.coords, distance = MARKER_RANGE, nearby = drawPointMarker })
        point.zone = ox_target:addBoxZone({
            coords = point.coords,
            size = vector3(1.5, 1.5, 2.0),
            options = {
                {
                    name = 'd_jobpoint_' .. point.kind,
                    icon = ICONS[point.kind],
                    label = locale('point_' .. point.kind),
                    distance = TARGET_RANGE,
                    canInteract = canOpen,
                    onSelect = function()
                        openPoint(point)
                    end,
                },
            },
        })
        activePoints[#activePoints + 1] = point
    end

    if openKind then
        for _, point in ipairs(activePoints) do
            if point.kind == openKind then
                return
            end
        end
        closeWindow()
    end
end

RegisterNetEvent('d-jobcreator:jobPoints:refresh', refreshPoints)
RegisterNetEvent('esx:playerLoaded', refreshPoints)
RegisterNetEvent('esx:setJob', refreshPoints)

RegisterNetEvent('esx:onPlayerLogout', function()
    refreshId = refreshId + 1
    closeWindow()
    clearPoints()
end)

CreateThread(refreshPoints)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == GetCurrentResourceName() and openKind then
        SetNuiFocus(false, false)
    end
end)

local function changeClothes(getOutfit)
    if isChanging or openKind ~= 'clothing' then
        return
    end

    isChanging = true
    closeWindow()

    local gender = getGender()
    local outfit, err
    if gender then
        outfit, err = getOutfit(gender)
    else
        err = 'clothing_wrong_model'
    end

    if not outfit then
        sendNotification('error', locale(err), 3000)
    elseif lib.progressBar({
        duration = 3000,
        label = locale('clothing_changing'),
        canCancel = true,
        disable = { move = true, car = true, combat = true },
        anim = CHANGE_ANIM,
    }) then
        return outfit, gender
    end
end

RegisterNUICallback('clothingWear', function(_, cb)
    cb('ok')
    local outfit, gender = changeClothes(function(gender)
        return lib.callback.await('d-jobcreator:clothing:get', false, gender)
    end)

    if outfit then
        local saved = getWornOutfit()
        local civilian = saved and saved.civilian or readOutfit()
        applyOutfit(outfit)
        LocalPlayer.state:set('jobOutfit', { gender = gender, civilian = civilian, worn = readOutfit() }, false)
        sendNotification('success', locale('clothing_worn'), 3000)
    end
    isChanging = false
end)

RegisterNUICallback('clothingCivilian', function(_, cb)
    cb('ok')
    local outfit = changeClothes(function()
        local saved = getWornOutfit()
        return saved and saved.civilian, 'clothing_not_worn'
    end)

    if outfit then
        applyOutfit(outfit)
        LocalPlayer.state:set('jobOutfit', nil, false)
        sendNotification('success', locale('clothing_removed'), 3000)
    end
    isChanging = false
end)

RegisterNUICallback('jobPointClose', function(_, cb)
    closeWindow()
    cb('ok')
end)

RegisterNUICallback('bossAction', function(data, cb)
    if openKind ~= 'boss' then
        return cb(false)
    end

    local result
    if data.action == 'saveOutfit' then
        result = lib.callback.await('d-jobcreator:boss:action', false, data.action, data.value, getGender() or false, readOutfit())
    else
        result = lib.callback.await('d-jobcreator:boss:action', false, data.action, data.value, data.extra)
    end

    if not result then
        closeWindow()
    end
    cb(result or false)
end)

RegisterNUICallback('shopBuy', function(data, cb)
    if openKind ~= 'shop' then
        return cb(false)
    end

    local result = lib.callback.await('d-jobcreator:shop:buy', false, data.name, data.count, data.account)
    if not result then
        closeWindow()
    end
    cb(result or false)
end)

RegisterNUICallback('getJobPoint', function(data, cb)
    cb(lib.callback.await('d-jobcreator:getJobPoint', false, data.jobName, data.kind) or false)
end)

RegisterNUICallback('saveJobPoint', function(data, cb)
    cb(lib.callback.await('d-jobcreator:saveJobPoint', false, data.jobName, data.kind, data.point) or false)
end)

RegisterNUICallback('getPosition', function(_, cb)
    local coords = GetEntityCoords(PlayerPedId())
    cb(('%.2f, %.2f, %.2f'):format(coords.x, coords.y, coords.z))
end)
