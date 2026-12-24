JobDuty = { players = {} }

local TOGGLE_COOLDOWN = 1500
local RADIUS_TOLERANCE = 1.0

local players = JobDuty.players
local ready = {}
local savedDuty = {}
local isStarting = false
local isStarted = false

local function notify(src, kind, key)
    TriggerClientEvent('sendNotificationClient', src, kind, locale(key), 3000)
end

function JobDuty.isActive(player)
    return player.onDuty or not JobSettings.getDuty(player.job).enabled
end

function JobDuty.canSeeBlips(player)
    return JobDuty.isActive(player) or JobSettings.getDuty(player.job).seeOffDuty
end

local function sendDuty(src)
    if not ready[src] then
        return
    end

    local player = players[src]
    local duty = player and JobSettings.getDuty(player.job)
    TriggerClientEvent('d-jobcreator:duty:update', src, duty and duty.enabled and { onDuty = player.onDuty, locations = duty.locations } or false)
end

local function saveDuty(player)
    local row = savedDuty[player.identifier]
    if not JobSettings.getDuty(player.job).enabled or (row and row.job == player.job and row.onDuty == player.onDuty) then
        return
    end

    savedDuty[player.identifier] = { job = player.job, onDuty = player.onDuty }
    MySQL.update([[
        INSERT INTO d_duty (identifier, job, on_duty) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE job = VALUES(job), on_duty = VALUES(on_duty)
    ]], { player.identifier, player.job, player.onDuty and 1 or 0 })
end

local function setEsxDuty(player)
    local xPlayer = players[player.source] == player and ESX.GetPlayerFromId(player.source)
    local job = xPlayer and xPlayer.job
    if not job or job.name ~= player.job or job.onDuty == nil or job.onDuty == player.onDuty then
        return
    end

    player.isSyncing = true
    xPlayer.setJob(job.name, job.grade, player.onDuty)
    player.isSyncing = false
end

local function syncEsxDuty(player)
    if JobSettings.getDuty(player.job).enabled then
        setEsxDuty(player)
    end
end

local function forgetJob(jobName)
    for identifier, row in pairs(savedDuty) do
        if row.job == jobName then
            savedDuty[identifier] = nil
        end
    end
    MySQL.update.await('DELETE FROM d_duty WHERE job = ?', { jobName })
end

function JobDuty.rename(oldName, newName)
    for _, row in pairs(savedDuty) do
        if row.job == oldName then
            row.job = newName
        end
    end
    for _, player in pairs(players) do
        if player.job == oldName then
            player.job = newName
        end
    end
    JobBlips.update()
end

local function readPlayer(player, xPlayer)
    player.name = xPlayer.getName()
    player.job = xPlayer.job.name
    player.grade = xPlayer.job.grade
    player.gradeLabel = xPlayer.job.grade_label
end

local function addPlayer(xPlayer)
    local player = { source = xPlayer.source, identifier = xPlayer.identifier }
    readPlayer(player, xPlayer)

    local duty = JobSettings.getDuty(player.job)
    local row = savedDuty[player.identifier]
    if not duty.enabled then
        player.onDuty = xPlayer.job.onDuty ~= false
    elseif row and row.job == player.job then
        player.onDuty = row.onDuty
    else
        player.onDuty = duty.startOnDuty
    end

    players[player.source] = player
    saveDuty(player)
    sendDuty(player.source)
    SetTimeout(1000, function()
        syncEsxDuty(player)
    end)
end

local function removePlayer(src)
    if players[src] then
        players[src] = nil
        sendDuty(src)
        JobBlips.update()
    end
end

local function setOnDuty(player, onDuty)
    player.onDuty = onDuty
    saveDuty(player)
    syncEsxDuty(player)

    if ready[player.source] then
        TriggerClientEvent('d-jobcreator:duty:status', player.source, onDuty)
    end
end

local function start()
    isStarting = true
    for _, row in ipairs(MySQL.query.await('SELECT identifier, job, on_duty FROM d_duty')) do
        savedDuty[row.identifier] = { job = row.job, onDuty = row.on_duty == true or row.on_duty == 1 }
    end

    isStarted = true
    for _, xPlayer in pairs(ESX.GetExtendedPlayers()) do
        addPlayer(xPlayer)
    end
    JobBlips.update()
end

AddEventHandler('d-jobcreator:settingsChanged', function(jobName)
    if not isStarted then
        return not isStarting and start()
    end

    for src, player in pairs(players) do
        if not jobName or player.job == jobName then
            sendDuty(src)
        end
    end
    JobBlips.update()
end)

AddEventHandler('d-jobcreator:dutyDisabled', function(jobName)
    for _, player in pairs(players) do
        if player.job == jobName and not player.onDuty then
            player.onDuty = true
            setEsxDuty(player)
        end
    end
    forgetJob(jobName)
end)

AddEventHandler('d-jobcreator:jobDeleted', forgetJob)

AddEventHandler('esx:playerLoaded', function(playerId)
    moveLoadedPlayer(playerId)
    local xPlayer = isStarted and ESX.GetPlayerFromId(playerId)
    if xPlayer then
        addPlayer(xPlayer)
        JobBlips.update()
    end
end)

AddEventHandler('esx:setJob', function(src, job, lastJob)
    local player = players[src]
    local xPlayer = player and not player.isSyncing and ESX.GetPlayerFromId(src)
    if not xPlayer then
        return
    end

    if job.name ~= player.job then
        local duty = JobSettings.getDuty(job.name)
        player.onDuty = job.onDuty ~= false and (not duty.enabled or duty.startOnDuty)
    elseif job.grade == player.grade and job.onDuty ~= nil and lastJob and job.onDuty ~= lastJob.onDuty then
        player.onDuty = job.onDuty
    end

    readPlayer(player, xPlayer)
    saveDuty(player)
    sendDuty(src)
    JobBlips.update()
    SetTimeout(0, function()
        syncEsxDuty(player)
    end)
end)

AddEventHandler('esx:playerLogout', removePlayer)

AddEventHandler('playerDropped', function()
    local src = source
    ready[src] = nil
    JobBlips.removeViewer(src)
    removePlayer(src)
end)

AddStateBagChangeHandler('name', nil, function(bagName)
    local src = tonumber(bagName:match('^player:(%d+)$'))
    local player = players[src]
    local xPlayer = player and ESX.GetPlayerFromId(src)
    if xPlayer and xPlayer.getName() ~= player.name then
        player.name = xPlayer.getName()
        JobBlips.update()
    end
end)

RegisterNetEvent('d-jobcreator:duty:ready', function()
    local src = source
    if ready[src] then
        return
    end

    ready[src] = true
    sendDuty(src)
    JobBlips.addViewer(src)
end)

local function isAtLocation(src, locations)
    local coords = GetEntityCoords(GetPlayerPed(src))
    for _, location in ipairs(locations) do
        if #(coords - vector3(location.x, location.y, location.z)) <= location.radius + RADIUS_TOLERANCE then
            return true
        end
    end
    return false
end

lib.callback.register('d-jobcreator:duty:toggle', function(src)
    local player = players[src]
    local duty = player and JobSettings.getDuty(player.job)
    if not duty or not duty.enabled then
        notify(src, 'error', 'duty_unavailable')
        return false
    end
    if not isAtLocation(src, duty.locations) then
        notify(src, 'error', 'duty_too_far')
        return false
    end
    if player.toggledAt and GetGameTimer() - player.toggledAt < TOGGLE_COOLDOWN then
        notify(src, 'error', 'duty_wait')
        return false
    end

    player.toggledAt = GetGameTimer()
    setOnDuty(player, not player.onDuty)
    JobBlips.update()
    notify(src, 'success', player.onDuty and 'duty_now_on' or 'duty_now_off')
    return true
end)
