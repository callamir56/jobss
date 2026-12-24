local CIRCLE_SPRITE = 1
local MOVE_TIME = 1000
local MAX_SLIDE_DISTANCE = 300.0

local blips = {}
local isMoving = false

local function setAppearance(blip, data)
    SetBlipColour(blip, JobBlips.toBlipColor(data.color))
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(data.name)
    EndTextCommandSetBlipName(blip)
end

local function createBlip(data)
    local blip = AddBlipForCoord(data.x + 0.0, data.y + 0.0, 0.0)
    SetBlipSprite(blip, CIRCLE_SPRITE)
    SetBlipDisplay(blip, 2)
    SetBlipScale(blip, 0.85)
    SetBlipAsShortRange(blip, true)
    ShowHeightOnBlip(blip, false)
    return blip
end

local function setTarget(entry, x, y)
    entry.startX, entry.startY = entry.x, entry.y
    entry.targetX, entry.targetY = x + 0.0, y + 0.0
    entry.startedAt = GetGameTimer()

    if math.max(math.abs(entry.targetX - entry.x), math.abs(entry.targetY - entry.y)) > MAX_SLIDE_DISTANCE then
        entry.startX, entry.startY = entry.targetX, entry.targetY
    end
end

local function getCurrentPosition(id, entry)
    local player = GetPlayerFromServerId(id)
    local ped = player ~= -1 and GetPlayerPed(player) or 0
    if ped ~= 0 and DoesEntityExist(ped) then
        local coords = GetEntityCoords(ped)
        return coords.x, coords.y
    end

    local progress = math.min((GetGameTimer() - entry.startedAt) / MOVE_TIME, 1.0)
    return entry.startX + (entry.targetX - entry.startX) * progress, entry.startY + (entry.targetY - entry.startY) * progress
end

local function moveBlips()
    if isMoving then
        return
    end

    isMoving = true
    CreateThread(function()
        while next(blips) do
            for id, entry in pairs(blips) do
                local x, y = getCurrentPosition(id, entry)
                if x ~= entry.x or y ~= entry.y then
                    entry.x, entry.y = x, y
                    SetBlipCoords(entry.blip, x, y, 0.0)
                end
            end
            Wait(50)
        end
        isMoving = false
    end)
end

local function removeBlip(id)
    if blips[id] then
        RemoveBlip(blips[id].blip)
        blips[id] = nil
    end
end

RegisterNetEvent('d-jobcreator:jobBlips:update', function(changed, removed)
    for _, id in ipairs(removed) do
        removeBlip(id)
    end

    for _, data in ipairs(changed) do
        local entry = blips[data.id]
        if not entry then
            entry = { blip = createBlip(data), x = data.x + 0.0, y = data.y + 0.0 }
            blips[data.id] = entry
        end
        setTarget(entry, data.x, data.y)
        setAppearance(entry.blip, data)
    end
    moveBlips()
end)

RegisterNetEvent('d-jobcreator:jobBlips:positions', function(packet)
    for index = 1, #packet, 3 do
        local entry = blips[packet[index]]
        if entry then
            setTarget(entry, packet[index + 1], packet[index + 2])
        end
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == GetCurrentResourceName() then
        for id in pairs(blips) do
            removeBlip(id)
        end
    end
end)
