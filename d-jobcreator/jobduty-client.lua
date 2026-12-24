local TOGGLE_KEY = 38
local GROUND_OFFSET = 0.97

local points = {}
local onDuty = false
local promptPoint
local promptText
local isToggling = false

local function hidePrompt()
    if not promptPoint then
        return
    end

    local isOpen, text = lib.isTextUIOpen()
    if isOpen and (not text or text == promptText) then
        lib.hideTextUI()
    end
    promptPoint, promptText = nil, nil
end

local function showPrompt(point)
    local text = locale('duty_prompt', point.location.text, locale(onDuty and 'duty_on' or 'duty_off'))
    if promptPoint ~= point or promptText ~= text then
        promptPoint, promptText = point, text
        lib.showTextUI(text)
    end
end

local function toggleDuty()
    if isToggling then
        return
    end

    isToggling = true
    CreateThread(function()
        pcall(lib.callback.await, 'd-jobcreator:duty:toggle', false)
        isToggling = false
    end)
end

local function getGroundHeight(point)
    if not point.ground then
        local coords = point.coords
        local found, height = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z + 0.5, false)
        if not found or math.abs(coords.z - height) > 2.0 then
            return coords.z - GROUND_OFFSET
        end
        point.ground = height + 0.03
    end
    return point.ground
end

local function drawMarker(point)
    local coords, marker, heading = point.coords, point.marker, point.heading
    local red, green, blue = point.red, point.green, point.blue

    if marker.ground then
        local size = point.location.radius * 2.0
        DrawMarker(marker.id, coords.x, coords.y, getGroundHeight(point), 0.0, 0.0, 0.0, 0.0, 0.0, heading or 0.0,
            size, size, 1.0, red, green, blue, 120, false, false, 2, false, nil, nil, false)
    else
        DrawMarker(marker.id, coords.x, coords.y, coords.z, 0.0, 0.0, 0.0, marker.flip and 180.0 or 0.0, 0.0, heading or 0.0,
            0.4, 0.4, 0.4, red, green, blue, 180, false, heading == nil, 2, false, nil, nil, false)
    end
end

local function updatePoint(point)
    if point.isRemoved then
        return
    end

    local distance = #(GetEntityCoords(PlayerPedId()) - point.coords)
    if distance <= point.location.marker.distance then
        drawMarker(point)
    end

    if distance <= point.location.radius and canUseJobMenus() then
        if not promptPoint or promptPoint == point then
            showPrompt(point)
            if IsControlJustReleased(0, TOGGLE_KEY) then
                toggleDuty()
            end
        end
    elseif promptPoint == point then
        hidePrompt()
    end
end

local function leavePoint(point)
    if promptPoint == point then
        hidePrompt()
    end
end

local function createMapBlip(location)
    local blip = AddBlipForCoord(location.x + 0.0, location.y + 0.0, location.z + 0.0)
    SetBlipSprite(blip, location.blip.sprite)
    SetBlipDisplay(blip, 2)
    SetBlipScale(blip, 0.8)
    SetBlipColour(blip, JobBlips.toBlipColor(location.blip.color))
    SetBlipAsShortRange(blip, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(location.name)
    EndTextCommandSetBlipName(blip)
    return blip
end

local function clearPoints()
    hidePrompt()
    for _, point in ipairs(points) do
        point.isRemoved = true
        point:remove()
        if point.mapBlip then
            RemoveBlip(point.mapBlip)
        end
    end
    points = {}
end

RegisterNetEvent('d-jobcreator:duty:update', function(duty)
    clearPoints()
    if not duty then
        return
    end

    onDuty = duty.onDuty
    for index, location in ipairs(duty.locations) do
        local red, green, blue = JobBlips.toRgb(location.marker.color)
        points[index] = lib.points.new({
            coords = vector3(location.x, location.y, location.z),
            distance = math.max(location.marker.distance, location.radius),
            location = location,
            heading = location.heading and location.heading + 0.0,
            marker = JobBlips.getMarker(location.marker.type),
            red = red,
            green = green,
            blue = blue,
            mapBlip = location.blip.enabled and createMapBlip(location),
            nearby = updatePoint,
            onExit = leavePoint,
        })
    end
end)

RegisterNetEvent('d-jobcreator:duty:status', function(value)
    onDuty = value
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == GetCurrentResourceName() then
        clearPoints()
    end
end)

CreateThread(function()
    TriggerServerEvent('d-jobcreator:duty:ready')
end)
