local UPDATE_INTERVAL = 1000
local MAX_NAME_LENGTH = 99

local positions = {}
local rosters = {}
local audiences = {}
local viewers = {}
local isWaitingForPosition = false

local function getPosition(src)
    local ped = GetPlayerPed(src)
    if ped == 0 or not DoesEntityExist(ped) then
        return
    end

    local coords = GetEntityCoords(ped)
    if coords.x ~= 0.0 or coords.y ~= 0.0 then
        return { x = math.floor(coords.x + 0.5), y = math.floor(coords.y + 0.5) }
    end
end

local function getBlipName(player, settings)
    local grade = settings.grades[player.grade] or player.gradeLabel
    local name = ('%s | %s | %s'):format(player.name, settings.label, grade):gsub('[~<>]', '')
    if #name > MAX_NAME_LENGTH then
        name = name:sub(1, MAX_NAME_LENGTH):gsub('[\xC0-\xFF][\x80-\xBF]*$', '')
    end
    return name
end

local function getTargets()
    local targets, active = {}, {}
    isWaitingForPosition = false

    for src, player in pairs(JobDuty.players) do
        local settings = JobSettings.jobs[player.job]
        if settings and settings.blip.enabled and JobDuty.isActive(player) then
            local position = positions[src] or getPosition(src)
            if position then
                active[src] = position
                targets[player.job] = targets[player.job] or {}
                targets[player.job][src] = { name = getBlipName(player, settings), color = settings.blip.color }
            else
                isWaitingForPosition = true
            end
        end
    end

    positions = active
    return targets
end

local function buildRoster(viewerJob, targets)
    local roster = {}
    for jobName, entries in pairs(targets) do
        if JobSettings.canSee(viewerJob, jobName) then
            for src, entry in pairs(entries) do
                roster[src] = entry
            end
        end
    end
    return roster
end

local function updateViewer(viewer, known, roster)
    local changed, removed = {}, {}

    for src in pairs(known) do
        if not roster[src] then
            known[src] = nil
            removed[#removed + 1] = src
        end
    end

    for src, entry in pairs(roster) do
        local key = entry.color .. entry.name
        if src ~= viewer and known[src] ~= key then
            known[src] = key
            changed[#changed + 1] = { id = src, name = entry.name, color = entry.color, x = positions[src].x, y = positions[src].y }
        end
    end

    if #changed > 0 or #removed > 0 then
        TriggerClientEvent('d-jobcreator:jobBlips:update', viewer, changed, removed)
    end
end

function JobBlips.update()
    local targets = getTargets()
    rosters, audiences = {}, {}

    for viewer, known in pairs(viewers) do
        local player = JobDuty.players[viewer]
        local roster = {}

        if player and JobDuty.canSeeBlips(player) then
            local jobName = player.job
            if not rosters[jobName] then
                rosters[jobName] = buildRoster(jobName, targets)
                audiences[jobName] = {}
            end
            roster = rosters[jobName]
            table.insert(audiences[jobName], viewer)
        end
        updateViewer(viewer, known, roster)
    end
end

function JobBlips.addViewer(src)
    viewers[src] = {}
    JobBlips.update()
end

function JobBlips.removeViewer(src)
    viewers[src] = nil
end

local function sendPositions()
    local moved = {}
    for src, position in pairs(positions) do
        local current = getPosition(src)
        if current and (current.x ~= position.x or current.y ~= position.y) then
            positions[src] = current
            moved[src] = current
        end
    end

    if not next(moved) then
        return
    end

    for jobName, roster in pairs(rosters) do
        local packet = {}
        for src in pairs(roster) do
            local position = moved[src]
            if position then
                local size = #packet
                packet[size + 1], packet[size + 2], packet[size + 3] = src, position.x, position.y
            end
        end

        if #packet > 0 then
            for _, viewer in ipairs(audiences[jobName]) do
                TriggerClientEvent('d-jobcreator:jobBlips:positions', viewer, packet)
            end
        end
    end
end

CreateThread(function()
    while true do
        Wait(UPDATE_INTERVAL)
        if isWaitingForPosition then
            JobBlips.update()
        end
        sendPositions()
    end
end)
