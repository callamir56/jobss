JobSettings = { jobs = {} }

local COLUMNS = { blip = 'job_blip', duty = 'job_duty' }
local MAX_LOCATIONS = 50
local MAX_COORDINATE = 20000

local isLocked = false

local function notify(src, kind, key, ...)
    TriggerClientEvent('sendNotificationClient', src, kind, locale(key, ...), 3000)
end

local function exclusive(callback, ...)
    while isLocked do
        Wait(0)
    end

    isLocked = true
    local results = table.pack(pcall(callback, ...))
    isLocked = false

    if not results[1] then
        error(results[2], 0)
    end
    return table.unpack(results, 2, results.n)
end

JobSettings.exclusive = exclusive

local function toNumber(value, min, max, decimals)
    value = tonumber(value)
    if not value or value ~= value or value < min or value > max then
        return
    end
    local factor = 10 ^ (decimals or 0)
    return math.floor(value * factor + 0.5) / factor
end

local function toText(value, maxLength)
    if type(value) ~= 'string' then
        return
    end
    value = value:gsub('%c', ' '):match('^%s*(.-)%s*$')
    local length = utf8.len(value)
    return length and length > 0 and length <= maxLength and value or nil
end

JobSettings.toText = toText

local function toColor(value)
    return type(value) == 'string' and value:match('^#%x%x%x%x%x%x$') and value:lower() or nil
end

local function decode(value)
    local success, result = pcall(json.decode, value or '')
    return success and type(result) == 'table' and result or {}
end

local function readBlip(value)
    local blip = decode(value)
    local blipType = JobBlips.getType(blip.type)
    return {
        enabled = blip.enabled == true and blipType ~= nil,
        type = blipType and blip.type,
        color = toColor(blip.color) or (blipType and blipType.color),
        viewers = type(blip.viewers) == 'table' and blip.viewers or {},
    }
end

local function readDuty(value)
    local duty = decode(value)
    return {
        enabled = duty.enabled == true,
        startOnDuty = duty.startOnDuty == true,
        seeOffDuty = duty.seeOffDuty == true,
        locations = type(duty.locations) == 'table' and duty.locations or {},
    }
end

local function loadSettings(jobName)
    local jobs = {}

    for _, row in ipairs(MySQL.query.await('SELECT name, label, whitelisted, job_blip, job_duty FROM jobs')) do
        jobs[row.name] = {
            name = row.name,
            label = row.label or row.name,
            whitelisted = row.whitelisted == true or row.whitelisted == 1,
            blip = readBlip(row.job_blip),
            duty = readDuty(row.job_duty),
            grades = {},
        }
    end

    for _, row in ipairs(MySQL.query.await('SELECT job_name, grade, label FROM job_grades')) do
        if jobs[row.job_name] then
            jobs[row.job_name].grades[row.grade] = row.label
        end
    end

    JobSettings.jobs = jobs
    TriggerEvent('d-jobcreator:settingsChanged', jobName)
end

local function saveSettings(job, key, value)
    MySQL.update.await(('UPDATE jobs SET %s = ? WHERE name = ?'):format(COLUMNS[key]), { json.encode(value), job.name })
    job[key] = value
end

AddEventHandler('d-jobcreator:databaseReady', function()
    exclusive(loadSettings)
end)

AddEventHandler('d-jobcreator:jobChanged', function(jobName)
    exclusive(loadSettings, jobName)
end)

AddEventHandler('d-jobcreator:jobDeleted', function(jobName)
    exclusive(function()
        for _, job in pairs(JobSettings.jobs) do
            if job.blip.viewers[jobName] ~= nil then
                job.blip.viewers[jobName] = nil
                saveSettings(job, 'blip', job.blip)
            end
        end
    end)
end)

function JobSettings.rename(oldName, newName, label)
    local jobs = JobSettings.jobs
    local job = jobs[oldName]
    if not job then
        return
    end

    jobs[oldName] = nil
    jobs[newName] = job
    job.name, job.label = newName, label

    if oldName ~= newName then
        for _, other in pairs(jobs) do
            local viewers = other.blip.viewers
            viewers[newName], viewers[oldName] = viewers[oldName], nil
        end
    end
end

local function seesByType(viewer, target)
    local blipType = viewer.blip.enabled and JobBlips.getType(viewer.blip.type)
    if not blipType then
        return false
    end
    return blipType.seesAll or lib.table.contains(blipType.sees, target.blip.type)
end

local function isAllowed(viewer, target)
    local override = target.blip.viewers[viewer.name]
    if override ~= nil then
        return override
    end
    return seesByType(viewer, target)
end

function JobSettings.canSee(viewerName, targetName)
    local viewer, target = JobSettings.jobs[viewerName], JobSettings.jobs[targetName]
    if not viewer or not target or not target.blip.enabled then
        return false
    end
    return viewerName == targetName or isAllowed(viewer, target)
end

function JobSettings.getDuty(jobName)
    local job = JobSettings.jobs[jobName]
    return job and job.duty or readDuty()
end

local function getOtherJobs(job)
    local jobs = {}
    for _, other in pairs(JobSettings.jobs) do
        if other ~= job then
            jobs[#jobs + 1] = other
        end
    end
    table.sort(jobs, function(first, second)
        return first.label:lower() < second.label:lower()
    end)
    return jobs
end

local function getTypeLabel(job)
    return job.blip.enabled and JobBlips.getType(job.blip.type).label or nil
end

local sections = { general = {}, blip = {}, permissions = {}, duty = {}, locations = {} }

function sections.general.get(job)
    return {
        label = job.label,
        whitelisted = job.whitelisted,
        blip = getTypeLabel(job) or false,
        duty = job.duty.enabled,
        locations = #job.duty.locations,
    }
end

function sections.general.save(job, data)
    local label = toText(data.label, 50)
    if not label then
        return 'settings_invalid_label'
    end
    if MySQL.scalar.await('SELECT 1 FROM jobs WHERE label = ? AND name <> ?', { label, job.name }) then
        return 'job_exists'
    end

    local whitelisted = data.whitelisted == true
    MySQL.update.await('UPDATE jobs SET label = ?, whitelisted = ? WHERE name = ?', { label, whitelisted and 1 or 0, job.name })
    job.label, job.whitelisted = label, whitelisted
    refreshEsxJob(job.name)
end

function sections.blip.get(job)
    local suggested = JobBlips.guessType(job.name)
    return {
        enabled = job.blip.enabled,
        type = job.blip.type or suggested.id,
        color = job.blip.color or suggested.color,
        types = JobBlips.types,
    }
end

function sections.blip.save(job, data)
    local color = toColor(data.color)
    if not JobBlips.getType(data.type) or not color then
        return 'settings_invalid_value'
    end

    saveSettings(job, 'blip', {
        enabled = data.enabled == true,
        type = data.type,
        color = color,
        viewers = (not job.blip.type or data.type == job.blip.type) and job.blip.viewers or {},
    })
end

function sections.permissions.get(job)
    local jobs, sees = {}, {}
    for _, other in ipairs(getOtherJobs(job)) do
        jobs[#jobs + 1] = {
            name = other.name,
            label = other.label,
            type = getTypeLabel(other) or false,
            allowed = isAllowed(other, job),
        }
        if JobSettings.canSee(job.name, other.name) then
            sees[#sees + 1] = other.label
        end
    end
    return { label = job.label, enabled = job.blip.enabled, jobs = jobs, sees = sees }
end

function sections.permissions.save(job, data)
    local viewers = {}
    if not data.reset then
        if type(data.allowed) ~= 'table' then
            return 'settings_invalid_value'
        end
        for _, other in ipairs(getOtherJobs(job)) do
            local allowed = lib.table.contains(data.allowed, other.name)
            if allowed ~= seesByType(other, job) then
                viewers[other.name] = allowed
            end
        end
    end

    saveSettings(job, 'blip', { enabled = job.blip.enabled, type = job.blip.type, color = job.blip.color, viewers = viewers })
end

function sections.duty.get(job)
    return {
        enabled = job.duty.enabled,
        startOnDuty = job.duty.startOnDuty,
        seeOffDuty = job.duty.seeOffDuty,
        locations = #job.duty.locations,
    }
end

function sections.duty.save(job, data)
    local wasEnabled = job.duty.enabled
    saveSettings(job, 'duty', {
        enabled = data.enabled == true,
        startOnDuty = data.startOnDuty == true,
        seeOffDuty = data.seeOffDuty == true,
        locations = job.duty.locations,
    })

    if wasEnabled and not job.duty.enabled then
        TriggerEvent('d-jobcreator:dutyDisabled', job.name)
    end
end

local function parseLocation(data)
    if type(data) ~= 'table' or type(data.marker) ~= 'table' or type(data.blip) ~= 'table' then
        return nil, 'settings_invalid_value'
    end

    local location = {
        name = toText(data.name, 60),
        text = toText(data.text, 80),
        x = toNumber(data.x, -MAX_COORDINATE, MAX_COORDINATE, 2),
        y = toNumber(data.y, -MAX_COORDINATE, MAX_COORDINATE, 2),
        z = toNumber(data.z, -MAX_COORDINATE, MAX_COORDINATE, 2),
        radius = toNumber(data.radius, 0.5, 100, 1),
        marker = {
            type = toNumber(data.marker.type, 0, 100),
            color = toColor(data.marker.color),
            distance = toNumber(data.marker.distance, 1, 200, 1),
        },
        blip = {
            enabled = data.blip.enabled == true,
            sprite = toNumber(data.blip.sprite, 1, 2000),
            color = toColor(data.blip.color),
        },
    }

    if not location.x or not location.y or not location.z then
        return nil, 'locations_invalid'
    end
    if data.heading then
        location.heading = toNumber(data.heading, -360, 360, 2)
        if not location.heading then
            return nil, 'locations_invalid'
        end
        location.heading = location.heading % 360
    end

    local marker, blip = location.marker, location.blip
    if not location.name or not location.text or not location.radius
        or not marker.type or not JobBlips.getMarker(marker.type) or not marker.color or not marker.distance
        or not blip.sprite or not blip.color then
        return nil, 'settings_invalid_value'
    end

    marker.type = math.floor(marker.type)
    blip.sprite = math.floor(blip.sprite)
    return location
end

function sections.locations.get(job)
    local locations = job.duty.locations
    local last = locations[#locations]
    local blipType = JobBlips.getType(job.blip.type) or JobBlips.guessType(job.name)
    local color = job.blip.color or blipType.color

    return {
        locations = locations,
        markers = JobBlips.markers,
        template = {
            name = job.label .. ' Duty',
            text = last and last.text or 'Change duty status',
            radius = last and last.radius or 2.0,
            marker = last and last.marker or { type = 25, color = color, distance = 15.0 },
            blip = last and last.blip or { enabled = true, sprite = blipType.sprite, color = color },
        },
    }
end

function sections.locations.save(job, data)
    local locations = {}
    local id = tonumber(data.id)
    local nextId = 1
    local index

    for position, location in ipairs(job.duty.locations) do
        locations[position] = location
        nextId = math.max(nextId, location.id + 1)
        if location.id == id then
            index = position
        end
    end

    if data.delete then
        if not index then
            return 'settings_invalid_value'
        end
        table.remove(locations, index)
    else
        local location, err = parseLocation(data.location)
        if not location then
            return err
        end
        if not index and #locations >= MAX_LOCATIONS then
            return 'duty_location_limit', MAX_LOCATIONS
        end
        location.id = index and id or nextId
        locations[index or #locations + 1] = location
    end

    local duty = job.duty
    saveSettings(job, 'duty', { enabled = duty.enabled, startOnDuty = duty.startOnDuty, seeOffDuty = duty.seeOffDuty, locations = locations })
end

registerAdminCallback('d-jobcreator:settings:get', function(src, jobName, sectionId)
    local section, job = sections[sectionId], JobSettings.jobs[jobName]
    if not section then
        return false
    end
    if not job then
        notify(src, 'error', 'no_job_found')
        return false
    end
    return section.get(job)
end)

registerAdminCallback('d-jobcreator:settings:save', function(src, jobName, sectionId, data)
    local section = sections[sectionId]
    if not section or type(data) ~= 'table' then
        return false
    end

    return exclusive(function()
        local job = JobSettings.jobs[jobName]
        if not job then
            notify(src, 'error', 'no_job_found')
            return false
        end

        local err, arg = section.save(job, data)
        if err then
            notify(src, 'error', err, arg)
            return false
        end

        TriggerEvent('d-jobcreator:settingsChanged', jobName)
        notify(src, 'success', 'settings_saved')
        return section.get(job)
    end)
end)
