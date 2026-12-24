lib.locale()

local function isAllowed(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    if not xPlayer then
        return false
    end

    local group = xPlayer.getGroup()
    for _, allowedGroup in ipairs(Config.AllowedGroups) do
        if group == allowedGroup then
            return true
        end
    end
    return false
end

local function notifyNoPermission(src)
    TriggerClientEvent('sendNotificationClient', src, 'error', locale('no_permissions'), 3000)
end

local LOCK_TIMEOUT = 10000

local isJobDataLocked = false
local jobDataVersion = 0
local runningHandlers = 0

local function unpackResult(results)
    if not results[1] then
        error(results[2], 0)
    end
    return table.unpack(results, 2, results.n)
end

local function runHandler(handler, ...)
    runningHandlers = runningHandlers + 1
    local results = table.pack(pcall(handler, ...))
    runningHandlers = runningHandlers - 1
    return unpackResult(results)
end

local function waitForJobData()
    while isJobDataLocked do
        Wait(0)
    end
end

function readJobData(...)
    while true do
        waitForJobData()
        local version = jobDataVersion
        local rows = MySQL.query.await(...)
        if version == jobDataVersion then
            return rows
        end
    end
end

function lockJobData(callback)
    waitForJobData()
    isJobDataLocked = true
    jobDataVersion = jobDataVersion + 1

    local startedAt = GetGameTimer()
    while runningHandlers > 0 do
        if GetGameTimer() - startedAt > LOCK_TIMEOUT then
            isJobDataLocked = false
            return
        end
        Wait(0)
    end

    local results = table.pack(pcall(callback))
    isJobDataLocked = false
    return unpackResult(results)
end

local function registerAdminEvent(eventName, handler)
    RegisterNetEvent(eventName, function(...)
        local src = source
        if isAllowed(src) then
            waitForJobData()
            source = src
            runHandler(handler, ...)
        else
            notifyNoPermission(src)
        end
    end)
end

function registerAdminCallback(callbackName, handler, isLocking)
    lib.callback.register(callbackName, function(src, ...)
        if not isAllowed(src) then
            notifyNoPermission(src)
            return false
        end
        if isLocking then
            return handler(src, ...)
        end
        waitForJobData()
        return runHandler(handler, src, ...)
    end)
end

function refreshEsxJob(jobName)
    if ESX.RefreshJob then
        ESX.RefreshJob(jobName)
    elseif ESX.RefreshJobs then
        ESX.RefreshJobs()
    end
    TriggerEvent('d-jobcreator:jobChanged', jobName)
end

RegisterCommand(Config.openJobCreator, function(source)
    if source == 0 then
        return
    end

    if isAllowed(source) then
        TriggerClientEvent('d-jobcreator:open', source)
    else
        notifyNoPermission(source)
    end
end, false)

registerAdminEvent('d-jobcreator:requestJobsList', function()
    local src = source
    local jobs = {}
    local result = MySQL.query.await('SELECT * FROM jobs')
    if result then
        for _, job in pairs(result) do
            table.insert(jobs, { name = job.name or 'Undefined' })
        end
    end
    TriggerClientEvent('d-jobcreator:receiveJobsList', src, jobs)
end)

registerAdminEvent('d-jobcreator:getJobGrades', function(jobName)
    local src = source
    local grades = {}
    local query = 'SELECT job_name, grade, name, label, salary FROM job_grades WHERE job_name = ? ORDER BY grade ASC'
    local result = MySQL.query.await(query, { jobName })
    if result then
        for _, row in pairs(result) do
            table.insert(grades, {
                job_name = row.job_name,
                grade = row.grade,
                name = row.name,
                label = row.label,
                salary = row.salary
            })
        end
    end
    TriggerClientEvent('d-jobcreator:receiveJobGrades', src, grades)
end)

registerAdminEvent('d-jobcreator:updateJobGrades', function(updates)
    if not updates or #updates == 0 then
        print("ERROR: No data received")
        return
    end

    local playerSource = source  
    local successCount = 0
    local failCount = 0

    for _, update in ipairs(updates) do
        local jobName = update.job_name
        local grade = update.grade
        local name = update.name
        local label = update.label
        local salary = update.salary
        local updateJobGradesQuery = [[
            UPDATE job_grades 
            SET label = ?, salary = ?, name = ?
            WHERE job_name = ? AND grade = ?
        ]]
        local affectedRows = MySQL.Sync.execute(updateJobGradesQuery, {label, salary, name, jobName, grade})
        if affectedRows < 1 then
            failCount = failCount + 1
            print("Failed to update job_grades for job:", jobName, "and grade:", grade)
        else
            successCount = successCount + 1
            print("Successfully updated job_grades for job:", jobName, "and grade:", grade)
        end
    end
    refreshEsxJob(updates[1].job_name)

    if failCount > 0 then
        typee = 'error'
        message = locale('job_grade_update_failed')
    else
        typee = 'success'
        message = locale('job_grades_updated')
    end
    TriggerClientEvent('sendNotificationClient', playerSource, typee, message, 3000)
end)


registerAdminEvent('d-jobcreator:addJob', function(new)
    if not new then
        print("ERROR: No data received.")
        return
    end
    local playerSource = source  
    local jobName = new.job_name
    local label = new.label
    local whitelisted = new.whitelisted 
    local checkQuery = [[
        SELECT COUNT(*) as count FROM jobs WHERE name = ? OR label = ?
    ]]
    local result = MySQL.Sync.fetchAll(checkQuery, {jobName, label})

    if result and result[1] and result[1].count > 0 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_exists'), 3000)
        return
    end
    local insertQuery = [[
        INSERT INTO jobs (name, label, whitelisted) VALUES (?, ?, ?)
    ]]
    local affectedRows = MySQL.Sync.execute(insertQuery, {jobName, label, whitelisted})

    if affectedRows > 0 then
        print(source, playerSource)
        TriggerEvent('d-jobcreator:jobChanged', jobName)
        TriggerClientEvent('sendNotificationClient', playerSource, 'success', 'Job added successfully', 3000)
        TriggerClientEvent('d-jobcreator:receiveJobsList', -1, MySQL.query.await('SELECT name FROM jobs'))
    else
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('add_job_failed'), 3000)
    end
end)



registerAdminEvent('d-jobcreator:addJobGrade', function(update)
    if not update then
        print("ERRO: No data received.")
        return
    end
    local playerSource = source
    local jobName = update.job_name
    local grade = update.grade
    local name = update.name
    local label = update.label
    local salary = update.salary
    local checkNameQuery = [[
        SELECT COUNT(*) FROM job_grades 
        WHERE job_name = ? AND name = ?
    ]]
    local nameCount = MySQL.Sync.fetchScalar(checkNameQuery, {jobName, name})

    if nameCount > 0 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_grade_name'), 3000)
        print("DUPLICATED:", jobName, ", name:", name)
        return
    end
    local checkGradeQuery = [[
        SELECT COUNT(*) FROM job_grades 
        WHERE job_name = ? AND grade = ?
    ]]
    local gradeCount = MySQL.Sync.fetchScalar(checkGradeQuery, {jobName, grade})

    if gradeCount > 0 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale("job_grade_exists"), 3000)
        return
    end
    local insertJobGradesQuery = [[
        INSERT INTO job_grades (job_name, name, grade, label, salary, skin_male, skin_female) 
        VALUES (?, ?, ?, ?, ?, '{}', '{}')
    ]]
    local affectedRows1 = MySQL.Sync.execute(insertJobGradesQuery, {jobName, name, grade, label, salary})

    if affectedRows1 < 1 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', 'job_grade_insert_failed', 3000)
    else
        TriggerClientEvent('d-jobcreator:receiveJobGrades', -1, MySQL.query.await('SELECT * FROM job_grades WHERE job_name = ?', {jobName}))
    end

    if affectedRows1 > 0 then
        refreshEsxJob(jobName)
        TriggerClientEvent('sendNotificationClient', playerSource, 'success', locale("job_grade_added"), 3000)
    else
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_grade_added_failed'), 3000)
    end
end)

registerAdminEvent('d-jobcreator:deleteJobGrade', function(jobName, grade)
    local playerSource = source
    local deleteQuery = [[
        DELETE FROM job_grades WHERE job_name = ? AND grade = ?
    ]]
    local affectedRows = MySQL.Sync.execute(deleteQuery, {jobName, grade})
    if affectedRows > 0 then
        refreshEsxJob(jobName)
        TriggerEvent('d-jobcreator:gradeDeleted', jobName, grade)
        TriggerClientEvent('d-jobcreator:receiveJobGrades', -1, MySQL.query.await('SELECT * FROM job_grades WHERE job_name = ?', {jobName}))
    else
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_grade_deleted_failed'), 3000)
        print("ERROR: Failed to delete job grade for job: ", jobName, "and grade:", grade)
    end
end)



registerAdminEvent('d-jobcreator:deleteJob', function(jobName)
    local playerSource = source
    if not jobName then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('no_job_found'), 3000)
        return
    end
    local deleteJobGradesQuery = [[
        DELETE FROM job_grades 
        WHERE job_name = ?
    ]]
    local affectedRows1 = MySQL.Sync.execute(deleteJobGradesQuery, {jobName})

    if affectedRows1 < 1 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_grade_deleted_failed'), 3000)
    else
    end

    local deleteJobQuery = [[
        DELETE FROM jobs 
        WHERE name = ?
    ]]
    local affectedRows2 = MySQL.Sync.execute(deleteJobQuery, {jobName})

    if affectedRows2 < 1 then
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('job_deleted_failed'), 3000)
    else
        refreshEsxJob(jobName)
        TriggerEvent('d-jobcreator:loadJobMenus')
        TriggerEvent('d-jobcreator:jobDeleted', jobName)
        TriggerClientEvent('d-jobcreator:receiveJobsList', -1, MySQL.query.await('SELECT name FROM jobs'))

    end
    local deleteJobQuery = [[
        DELETE FROM d_garages 
        WHERE job = ?
    ]]
    local affectedRows2 = MySQL.Sync.execute(deleteJobQuery, {jobName})

    if affectedRows2 < 1 then
        TriggerClientEvent("sendNotificationClient", playerSource, 'error', locale("job_deleted_garages_failed"), 3000)
    else
        TriggerClientEvent("sendNotificationClient", playerSource, 'success', locale('job_deleted'), 3000)
        TriggerClientEvent('d-jobcreator:receiveJobsList', -1, MySQL.query.await('SELECT name FROM jobs'))

    end
end)

registerAdminEvent('garage:getGaragesForJob', function(job)
    local source = source
    local garages = {}

    MySQL.Async.fetchAll("SELECT * FROM d_garages WHERE job = @job", {
        ["@job"] = job
    }, function(result)
        print("Rezultat iz baze:", json.encode(result))  
        if result then
            for _, garage in ipairs(result) do
                table.insert(garages, {
                    id = garage.id,
                    name = garage.name,
                    location = garage.location,
                    spawn_location = garage.spawn_location,
                    vehicles = garage.vehicles,
                    type = garage.type,
                    blip = garage.blip,
                    job = garage.job
                })
            end
        end
        TriggerClientEvent('d-jobcreator:receiveGarages', source, garages)
    end)
end)

registerAdminEvent('garage:addNewGarage', function(addGarageData)
    local playerSource = source
    if not addGarageData then
        TriggerClientEvent("sendNotificationClient", playerSource, 'error', locale('no_data_received'), 3000)
        return
    end

    if not (addGarageData.location and addGarageData.spawn_location) then
        print(addGarageData.location, addGarageData.spawn_location)
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('locations_invalid'), 5000)
        return
    end

    local job = addGarageData.job
    local name = addGarageData.name
    local location = json.encode(addGarageData.location)
    local spawn_location = json.encode(addGarageData.spawn_location) 
    local vehicles = json.encode(addGarageData.vehicles) 
    local type = addGarageData.type
    local blip = addGarageData.blip


    MySQL.Async.execute('INSERT INTO d_garages (job, name, location, spawn_location, vehicles, type, blip) VALUES (@job, @name, @location, @spawn_location, @vehicles, @type, @blip)', {
        ['@job'] = job,
        ['@name'] = name,
        ['@location'] = location,
        ['@spawn_location'] = spawn_location,
        ['@vehicles'] = vehicles, 
        ['@type'] = type,
        ['@blip'] = blip
    }, function(affectedRows)
        if affectedRows > 0 then
            addGarageData.vehicles = json.decode(vehicles) 
            TriggerClientEvent("sendNotificationClient", playerSource, 'success', locale('garage_added'), 3000)
            TriggerClientEvent('d-jobcreator:receiveGarages', -1, MySQL.query.await('SELECT * FROM d_garages WHERE job = ?', {job}))
            print(job)
        else
            TriggerClientEvent("sendNotificationClient", playerSource, 'success', locale('garage_add_error'), 3000)
        end
    end)
end)


registerAdminEvent('d-jobcreator:updateGarage', function(updatedGarageData)
    local playerSource = source
    local id = updatedGarageData.id
    local name = updatedGarageData.name
    local location = json.encode(updatedGarageData.location)
    local spawn_location = json.encode(updatedGarageData.spawn_location)
    local vehicles = updatedGarageData.vehicles
    local type = updatedGarageData.type
    local blip = updatedGarageData.blip
    local job = updatedGarageData.job


    MySQL.Async.execute('UPDATE d_garages SET name = @name, location = @location, spawn_location = @spawn_location, vehicles = @vehicles, type = @type, blip = @blip WHERE id = @id', {
        ['@id'] = id,
        ['@name'] = name,
        ['@location'] = location,
        ['@spawn_location'] = spawn_location,
        ['@vehicles'] = vehicles,
        ['@type'] = type,
        ['@blip'] = blip
    }, function(affectedRows)
        if affectedRows > 0 then
            updatedGarageData.vehicles = json.decode(vehicles)
            TriggerClientEvent("sendNotificationClient", playerSource, 'success', locale('garage_add_error'), 3000)
            TriggerClientEvent('d-jobcreator:receiveGarages', -1, MySQL.query.await('SELECT * FROM d_garages WHERE job = ?', {job}))
        else
            TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('garage_update_error'), 3000)
        end
    end)
end)

registerAdminEvent('d-jobcreator:deleteGarage', function(id, job)
    local playerSource = source
    local deleteQuery = [[
        DELETE FROM d_garages WHERE id = ?
    ]]
    local affectedRows = MySQL.Sync.execute(deleteQuery, {id})
    if affectedRows > 0 then        
        TriggerClientEvent('sendNotificationClient', playerSource, 'success', locale('garage_deleted'), 3000)
        TriggerClientEvent('d-jobcreator:receiveGarages', -1, MySQL.query.await('SELECT * FROM d_garages WHERE job = ?', {job}))
    else
        TriggerClientEvent('sendNotificationClient', playerSource, 'error', locale('garage_deleted_error'), 3000)
    end
end)

RegisterServerEvent('reloadgarages')
AddEventHandler('reloadgarages', function()
    local src = source
    local results = readJobData("SELECT job, location, name, id FROM d_garages")
    if not results or #results == 0 then
        return
    end
    TriggerClientEvent("d-jobcreator:loadGarages", src, results)
end)

RegisterNetEvent("d-jobcreator:getVehiclesForJob")
AddEventHandler("d-jobcreator:getVehiclesForJob", function(job, id)
    local src = source

    if not job or not id then
        TriggerClientEvent('sendNotificationClient|', playerSource, 'error', locale('no_job_found'), 3000)
        return
    end

    MySQL.Async.fetchAll("SELECT job, vehicles, spawn_location FROM d_garages WHERE job = @job AND id = @id", {
        ['@job'] = job,
        ['@id'] = id
    }, function(results)
        if not results or #results == 0 then
            return
        end
        TriggerClientEvent('d-jobcreator:loadVehicles', src, results)
    end)
end)




registerAdminEvent("d-jobcreator:getStashLocation", function(job)
    print('Server vraca jobName kao', job)
    local src = source
    local result = MySQL.query.await("SELECT stash_location, stash_capacity, stash_slots FROM jobs WHERE `name` = ?", { job })
    if result and #result > 0 then
        local stashLocation = result[1].stash_location and json.decode(result[1].stash_location)
        local stashCapacity = tonumber(result[1].stash_capacity)
        local stashSlots = tonumber(result[1].stash_slots)
        print('Stash capacity is', stashCapacity)
        TriggerClientEvent("d-jobcreator:receiveStashLocation", src, stashLocation, tonumber(stashCapacity), tonumber(stashSlots))
    else
        TriggerClientEvent("d-jobcreator:receiveStashLocation", src, nil)
    end
end)


registerAdminEvent("d-jobcreator:updateStashLocation", function(updatedStashData)
    local jobName = updatedStashData.jobName
    local stashLocation = updatedStashData.stashLocation
    local stashCapacity = updatedStashData.stashCapacity
    local stashSlots = updatedStashData.stashSlots
    if stashLocation and type(stashLocation) == "table" then
        stashLocation = json.encode(stashLocation) 
    else
        print("ERROR: Invalid stashLocation format")
        TriggerClientEvent("d-jobcreator:stashLocationUpdated", source, false)
        return
    end
    MySQL.query("UPDATE jobs SET stash_location = ?, stash_capacity = ?, stash_slots = ? WHERE name = ?", {stashLocation, stashCapacity, stashSlots, jobName}, function(affectedRows)
        if affectedRows then
            TriggerEvent('d-jobcreator:loadjobstashes')
        else
        end
    end)
end)

registerAdminCallback('d-jobcreator:getJobMenu', function(_, jobName)
    local jobMenu = MySQL.scalar.await('SELECT job_menu FROM jobs WHERE name = ?', { jobName })
    return jobMenu and json.decode(jobMenu) or {}
end)

registerAdminCallback('d-jobcreator:updateJobMenu', function(src, jobName, types)
    local selected = {}
    for _, menu in ipairs(JobMenu.types) do
        if type(types) == 'table' and lib.table.contains(types, menu.id) then
            selected[#selected + 1] = menu.id
        end
    end

    if not MySQL.scalar.await('SELECT 1 FROM jobs WHERE name = ?', { jobName }) then
        TriggerClientEvent('sendNotificationClient', src, 'error', locale('no_job_found'), 3000)
        return false
    end

    MySQL.update.await('UPDATE jobs SET job_menu = ? WHERE name = ?', { json.encode(selected), jobName })
    TriggerEvent('d-jobcreator:loadJobMenus')
    TriggerClientEvent('sendNotificationClient', src, 'success', locale('job_menu_updated'), 3000)
    return true
end)
