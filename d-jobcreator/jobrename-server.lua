local ox_inventory = exports.ox_inventory

local NAME_PATTERN = '^[a-z][a-z0-9_]+$'
local MAX_LABEL_LENGTH = 50
local UNEMPLOYED = 'unemployed'
local STASH_PREFIXES = { 'stash_', 'society_' }
local SOCIETY_TABLES = { 'addon_account', 'addon_inventory', 'datastore' }
local LOCKED_GROUP = 'd-jobcreator:locked'
local SAVE_TIMEOUT = 5000
local LATE_SAVE_DELAY = 5000
local RETRIES = 5
local RETRY_DELAY = 1000
local LOADING_TIME = 60000
local STASH_DELAY = 500

local confirmations = {}
local loadingPlayers = {}
local renamedJobs = {}
local wrongJobs = {}
local activeRenames = 0
local isSwitching = false

local function waitFor(timeout, condition)
    local startedAt = GetGameTimer()
    while not condition() do
        if GetGameTimer() - startedAt > timeout then
            return false
        end
        Wait(50)
    end
    return true
end

local function isStarted(resource)
    return GetResourceState(resource) == 'started'
end

local function attempt(step, ...)
    local success, result = pcall(step, ...)
    if not success then
        print(('^1Renaming a job: %s^0'):format(tostring(result)))
        return nil, true
    end
    return result
end

local function retry(step, ...)
    for index = 1, RETRIES do
        local result, hasFailed = attempt(step, ...)
        if not hasFailed then
            return result
        end
        if index < RETRIES then
            Wait(RETRY_DELAY)
        end
    end
end

local function decode(value)
    local success, result = pcall(json.decode, value or '')
    return success and type(result) == 'table' and result or nil
end

local function fail(field, key, ...)
    return { error = { field = field, message = locale(key, ...) } }
end

local function findJob(name)
    local rows = MySQL.query.await('SELECT name, label FROM jobs WHERE name = ?', { name })
    for _, row in ipairs(rows) do
        if row.name == name then
            return row
        end
    end
    return rows[1]
end

local function checkLabel(change)
    local column = change.schema.jobs.columns.label
    local maxLength = math.min(MAX_LABEL_LENGTH, column.maxLength or MAX_LABEL_LENGTH)

    if not change.label or change.label:find('[<>]') or utf8.len(change.label) > maxLength then
        return fail('label', 'rename_invalid_label', maxLength)
    end
    if not column.isUnicode and change.label:find('[\x80-\xFF]') then
        return fail('label', 'rename_label_charset')
    end
    if MySQL.scalar.await('SELECT 1 FROM jobs WHERE label = ? AND name <> ?', { change.label, change.old }) then
        return fail('label', 'rename_label_exists')
    end
end

local function checkUsage(change)
    local used, taken = JobReferences.count(change.fields, change.old, change.name)
    if #taken > 0 then
        return fail('name', 'rename_name_in_use', change.name, table.concat(taken, ', '))
    end
    change.used = used
end

local function checkName(change)
    if change.old == UNEMPLOYED or change.name == UNEMPLOYED then
        return fail('name', 'rename_reserved', UNEMPLOYED)
    end
    if not change.name or not change.name:find(NAME_PATTERN) then
        return fail('name', 'rename_invalid_name')
    end

    local maxLength = JobReferences.getMaxNameLength(change.fields)
    if #change.name > maxLength then
        return fail('name', 'rename_name_too_long', maxLength)
    end

    local existing = findJob(change.name)
    if existing and existing.name ~= change.old then
        return fail('name', 'rename_name_exists', change.name)
    end

    local blocking = JobReferences.getBlockingKeys(change.fields)
    if #blocking > 0 then
        return fail('name', 'rename_foreign_key', table.concat(blocking, ', '))
    end
    return checkUsage(change)
end

local function prepare(jobName, data)
    local job = type(jobName) == 'string' and type(data) == 'table' and findJob(jobName)
    if not job or job.name ~= jobName then
        return nil, fail(nil, 'no_job_found')
    end
    if not ESX.RefreshJobs and not ESX.RefreshJob then
        return nil, fail(nil, 'rename_esx_version')
    end

    local change = {
        old = job.name,
        oldLabel = job.label or job.name,
        name = type(data.name) == 'string' and data.name:match('^%s*(.-)%s*$') or nil,
        label = data.label == job.label and job.label or JobSettings.toText(data.label, 1000),
    }
    change.isRenamed = change.name ~= change.old
    change.isRelabeled = change.label ~= change.oldLabel

    if not change.isRenamed and not change.isRelabeled then
        return nil, fail(nil, 'rename_unchanged')
    end

    change.schema = JobReferences.readSchema()
    change.fields = JobReferences.getFields(change.schema)

    local problem = change.isRenamed and checkName(change)
        or change.isRelabeled and checkLabel(change)
    if problem then
        return nil, problem
    end
    return change
end

local function getMembers(jobName)
    local online = 0
    for _, xPlayer in pairs(ESX.GetExtendedPlayers()) do
        if xPlayer.job.name == jobName then
            online = online + 1
        end
    end
    return tonumber(MySQL.scalar.await('SELECT COUNT(*) FROM users WHERE job = ?', { jobName })) or 0, online
end

registerAdminCallback('d-jobcreator:rename:list', function()
    local members, grades, jobs = {}, {}, {}
    for _, row in ipairs(MySQL.query.await('SELECT job, COUNT(*) AS total FROM users GROUP BY job')) do
        members[row.job or ''] = tonumber(row.total)
    end
    for _, row in ipairs(MySQL.query.await('SELECT job_name, COUNT(*) AS total FROM job_grades GROUP BY job_name')) do
        grades[row.job_name] = tonumber(row.total)
    end

    for index, row in ipairs(MySQL.query.await('SELECT name, label FROM jobs')) do
        jobs[index] = {
            name = row.name,
            label = row.label or row.name,
            grades = grades[row.name] or 0,
            members = members[row.name] or 0,
            isFixed = row.name == UNEMPLOYED,
        }
    end
    table.sort(jobs, function(first, second)
        return first.label:lower() < second.label:lower()
    end)

    return {
        jobs = jobs,
        maxName = JobReferences.getMaxNameLength(JobReferences.getFields(JobReferences.readSchema())),
        maxLabel = MAX_LABEL_LENGTH,
    }
end)

local function check(src, jobName, data)
    local change, problem = prepare(jobName, data)
    if not change then
        return problem
    end

    local result = {
        old = change.old,
        oldLabel = change.oldLabel,
        name = change.name,
        label = change.label,
        isRenamed = change.isRenamed,
        isRelabeled = change.isRelabeled,
        tables = {},
    }

    result.members, result.online = getMembers(change.old)

    if change.isRenamed then
        for _, field in ipairs(change.used) do
            result.tables[#result.tables + 1] = { name = ('%s.%s'):format(field.table, field.column), rows = field.rows, detected = field.detected }
        end
        result.records, result.skipped = JobReferences.findOtherRecords(change.schema, change.fields, change.old)
        result.scripts = JobReferences.scanScripts(change.old)
    end

    confirmations[src] = { old = change.old, name = change.name, label = change.label, report = result }
    return result
end

registerAdminCallback('d-jobcreator:rename:check', function(src, jobName, data)
    confirmations[src] = nil
    return attempt(check, src, jobName, data) or fail(nil, 'rename_check_failed')
end)

local function getSocietyAccount(name)
    if not isStarted('esx_addonaccount') then
        return
    end

    local account
    TriggerEvent('esx_addonaccount:getSharedAccount', name, function(result)
        account = result
    end)
    return account
end

local function getSocietyStore(name)
    if not isStarted('esx_datastore') then
        return
    end

    local store
    TriggerEvent('esx_datastore:getSharedDataStore', name, function(result)
        store = result
    end)
    return store
end

local function saveSociety(change, queries)
    local name = 'society_' .. change.old
    local account = getSocietyAccount(name)

    if account and account.isDirty and account.isDirty() then
        account.save()
        waitFor(SAVE_TIMEOUT, function() return not account.isDirty() end)
        account = getSocietyAccount(name)
    end
    if account and (not account.isDirty or account.isDirty()) and tonumber(account.money) then
        queries[#queries + 1] = { query = 'UPDATE addon_account_data SET money = ? WHERE account_name = ? AND owner IS NULL', values = { account.money, name } }
    end

    local store = getSocietyStore(name)
    if store and store.flush then
        return store.flush() ~= false
    elseif store and type(store.data) == 'table' and next(store.data) then
        queries[#queries + 1] = { query = 'UPDATE datastore_data SET data = ? WHERE name = ?', values = { json.encode(store.data), name } }
    end
    return true
end

local function saveStash(id, inventory)
    local items = {}
    for slot, item in pairs(inventory.items) do
        items[#items + 1] = {
            name = item.name,
            count = item.count,
            slot = slot,
            metadata = item.metadata and next(item.metadata) and item.metadata or nil,
        }
    end

    MySQL.update.await([[
        INSERT INTO ox_inventory (data, owner, name) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE data = VALUES(data)
    ]], { json.encode(items), inventory.owner and tostring(inventory.owner) or '', id })
end

local function registerStash(id, stash, groups)
    ox_inventory:RegisterStash(id, stash.label, stash.slots, stash.maxWeight, stash.owner, groups, stash.coords)
end

local function lockStash(id, stashes)
    local success, inventory = pcall(function()
        return ox_inventory:GetInventory(id)
    end)
    if not success or type(inventory) ~= 'table' or not inventory.slots then
        return
    end

    stashes[id] = {
        label = inventory.label,
        slots = inventory.slots,
        maxWeight = inventory.maxWeight,
        owner = inventory.owner or false,
        groups = inventory.groups,
        coords = inventory.coords,
    }

    registerStash(id, stashes[id], { [LOCKED_GROUP] = 0 })
end

local function closeStashes(change, stashes)
    for _, prefix in ipairs(STASH_PREFIXES) do
        lockStash(prefix .. change.old, stashes)
        lockStash(prefix .. change.name, stashes)
    end
    if not next(stashes) then
        return
    end
    Wait(STASH_DELAY)

    for id in pairs(stashes) do
        local inventory = ox_inventory:GetInventory(id)
        if inventory and inventory.changed then
            saveStash(id, inventory)
        end
        ox_inventory:RemoveInventory(id)
    end
end

local function renameGroups(groups, change)
    if groups == change.old then
        return change.name
    elseif type(groups) ~= 'table' then
        return groups
    end

    local renamed = {}
    for key, value in pairs(groups) do
        renamed[key == change.old and change.name or key] = value == change.old and change.name or value
    end
    return renamed
end

local function reopenStashes(stashes)
    for id, stash in pairs(stashes) do
        registerStash(id, stash, stash.groups)
    end
end

local function moveStashes(change, stashes)
    for _, prefix in ipairs(STASH_PREFIXES) do
        local id = prefix .. change.name
        local stash = stashes[prefix .. change.old] or stashes[id]
        if stash then
            stash.label = stash.label == change.oldLabel and change.label or stash.label
            registerStash(id, stash, renameGroups(stash.groups, change))
        end
    end
end

local function addViewerQueries(change, queries)
    for _, row in ipairs(MySQL.query.await('SELECT name, job_blip FROM jobs WHERE job_blip IS NOT NULL')) do
        local blip = decode(row.job_blip)
        if blip and type(blip.viewers) == 'table' and blip.viewers[change.old] ~= nil then
            local viewers = blip.viewers
            viewers[change.name], viewers[change.old] = viewers[change.old], nil
            queries[#queries + 1] = { query = 'UPDATE jobs SET job_blip = ? WHERE name = ?', values = { json.encode(blip), row.name } }
        end
    end
end

local function addLabelQueries(change, queries)
    queries[#queries + 1] = { query = 'UPDATE jobs SET label = ? WHERE name = ?', values = { change.label, change.old } }

    for _, tableName in ipairs(SOCIETY_TABLES) do
        local entry = change.schema[tableName]
        local column = entry and entry.columns.label
        if column and entry.columns.name and utf8.len(change.label) <= (column.maxLength or MAX_LABEL_LENGTH)
            and (column.isUnicode or not change.label:find('[\x80-\xFF]')) then
            queries[#queries + 1] = {
                query = ('UPDATE `%s` SET label = ? WHERE name = ? AND label = ?'):format(tableName),
                values = { change.label, 'society_' .. change.old, change.oldLabel },
            }
        end
    end
end

local function addNameQueries(change, queries)
    local fields = {}
    for _, field in ipairs(change.fields) do
        if (field.rows or 0) > 0 or (field.leftover or 0) > 0 then
            fields[#fields + 1] = field
        end
    end

    for _, isTransactional in ipairs({ true, false }) do
        for _, field in ipairs(fields) do
            if field.isTransactional == isTransactional then
                for _, update in ipairs(JobReferences.getUpdates(field, change.old, change.name)) do
                    queries[#queries + 1] = update
                end
            end
        end
    end
end

local function isStored(change)
    local job = findJob(change.name)
    return job ~= nil and job.name == change.name and (job.label or job.name) == change.label
end

local function revertPlainTables(change)
    for _, field in ipairs(change.used or {}) do
        if not field.isTransactional then
            for _, update in ipairs(JobReferences.getUpdates({ table = field.table, column = field.column, kind = field.kind }, change.name, change.old)) do
                pcall(MySQL.update.await, update.query, update.values)
            end
        end
    end
end

local function commit(change, queries)
    local isAnswered, isCommitted = pcall(MySQL.transaction.await, queries)
    if isAnswered and isCommitted == true then
        return true
    end

    local isChecked, wasStored = pcall(isStored, change)
    if isChecked and wasStored then
        return true
    end

    revertPlainTables(change)
    print(('^1Renaming the job "%s" to "%s" failed: %s^0'):format(change.old, change.name, tostring(isCommitted)))
    return false
end

local function saveAndCommit(change, stashes)
    local queries = {}

    if change.isRenamed then
        if not saveSociety(change, queries) then
            return fail(nil, 'rename_not_saved')
        end
        closeStashes(change, stashes)

        local problem = checkUsage(change)
        if problem then
            return problem
        end
        addViewerQueries(change, queries)
    end
    if change.isRelabeled then
        addLabelQueries(change, queries)
    end
    if change.isRenamed then
        addNameQueries(change, queries)
    end

    if not commit(change, queries) then
        return fail(nil, 'rename_failed')
    end
end

local function migrate(change)
    local stashes = {}
    local problem, hasFailed = attempt(saveAndCommit, change, stashes)

    if problem or hasFailed then
        attempt(reopenStashes, stashes)
        return problem or fail(nil, 'rename_failed')
    end

    attempt(moveStashes, change, stashes)
    JobSettings.rename(change.old, change.name, change.label)
    JobDuty.rename(change.old, change.name)
end

local function rememberRename(change)
    for oldName, newName in pairs(renamedJobs) do
        if newName == change.old then
            renamedJobs[oldName] = change.name
        end
    end
    renamedJobs[change.old] = change.name
    renamedJobs[change.name] = nil

    for _, playerId in ipairs(GetPlayers()) do
        playerId = tonumber(playerId)
        if not ESX.GetPlayerFromId(playerId) then
            loadingPlayers[playerId] = GetGameTimer() + LOADING_TIME
        end
    end
end

local function hasLoadingPlayers()
    for playerId, expiresAt in pairs(loadingPlayers) do
        if GetGameTimer() < expiresAt then
            return true
        end
        loadingPlayers[playerId] = nil
    end
    return false
end

function moveLoadedPlayer(playerId)
    local xPlayer = ESX.GetPlayerFromId(playerId)
    local job = xPlayer and xPlayer.job
    if job and renamedJobs[job.name] then
        loadingPlayers[playerId] = nil
        xPlayer.setJob(renamedJobs[job.name], job.grade, job.onDuty)
    end
end

local function isNewName(name)
    for _, newName in pairs(renamedJobs) do
        if newName == name then
            return true
        end
    end
    return false
end

local function restoreJobs()
    for identifier, saved in pairs(wrongJobs) do
        local name = renamedJobs[saved.job] or saved.job
        local xPlayer = ESX.GetPlayerFromIdentifier(identifier)

        if not isNewName(name) or (xPlayer and xPlayer.job.name ~= UNEMPLOYED) then
            wrongJobs[identifier] = nil
        elseif xPlayer then
            xPlayer.setJob(name, saved.grade)
        else
            MySQL.update.await('UPDATE users SET job = ?, job_grade = ? WHERE identifier = ? AND job = ?', { name, saved.grade, identifier, UNEMPLOYED })
        end
    end
end

AddEventHandler('esx:playerLoaded', function(playerId)
    moveLoadedPlayer(playerId)
    loadingPlayers[playerId] = nil

    local xPlayer = activeRenames > 0 and ESX.GetPlayerFromId(playerId)
    if not xPlayer or xPlayer.job.name ~= UNEMPLOYED then
        return
    end

    local identifier = xPlayer.identifier
    local row = MySQL.single.await('SELECT job, job_grade FROM users WHERE identifier = ?', { identifier })
    if row and row.job ~= UNEMPLOYED then
        wrongJobs[identifier] = { job = row.job, grade = tonumber(row.job_grade) or 0 }
        if not isSwitching then
            restoreJobs()
        end
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    confirmations[src] = nil
    loadingPlayers[src] = nil
end)

local function movePlayers(change)
    local missing = 0
    for _, listed in pairs(ESX.GetExtendedPlayers()) do
        local xPlayer = ESX.GetPlayerFromId(listed.source)
        local job = xPlayer and xPlayer.job

        if job and job.name == change.old then
            xPlayer.setJob(change.name, job.grade, job.onDuty)
            xPlayer = ESX.GetPlayerFromId(listed.source)
            if xPlayer and xPlayer.job.name ~= change.name then
                missing = missing + 1
            end
        end
    end
    return missing
end

local function updateLabels(change)
    for _, listed in pairs(ESX.GetExtendedPlayers()) do
        local job = listed.job
        if job.name == change.name and job.label ~= change.label then
            listed.setJob(job.name, job.grade, job.onDuty)
        end
    end
end

local function reloadSociety(change, restarts)
    local oldName, newName = 'society_' .. change.old, 'society_' .. change.name
    local hasTable = {}
    for _, field in ipairs(change.used) do
        hasTable[field.table] = true
    end

    local function isAccountLoaded()
        return not hasTable.addon_account or not isStarted('esx_addonaccount') or getSocietyAccount(newName) ~= nil
    end

    local function isStoreLoaded()
        return not hasTable.datastore or not isStarted('esx_datastore') or getSocietyStore(newName) ~= nil
    end

    for _ = 1, RETRIES do
        TriggerEvent('esx_addonaccount:refreshAccounts')
        TriggerEvent('esx:sqlCatalogReady', { datastore = true, addon_inventory = true })

        if waitFor(RETRY_DELAY, function() return isAccountLoaded() and isStoreLoaded() end) then
            break
        end
    end

    if not isAccountLoaded() then
        restarts[#restarts + 1] = 'esx_addonaccount'
    end
    if not isStoreLoaded() then
        restarts[#restarts + 1] = 'esx_datastore'
    end

    if isStarted('esx_society') then
        local society, renamed
        TriggerEvent('esx_society:getSociety', change.old, function(result)
            society = result
        end)
        TriggerEvent('esx_society:getSociety', change.name, function(result)
            renamed = result
        end)
        if society and not renamed then
            local function rename(value)
                return value == oldName and newName or value
            end
            TriggerEvent('esx_society:registerSociety', change.name, change.label, rename(society.account), rename(society.datastore), rename(society.inventory), society.data)
        end
    end
end

local function copySociety(change)
    local oldName, newName = 'society_' .. change.old, 'society_' .. change.name

    local account, newAccount = getSocietyAccount(oldName), getSocietyAccount(newName)
    if account and newAccount and newAccount.money ~= account.money then
        newAccount.setMoney(account.money)
    end

    local store, newStore = getSocietyStore(oldName), getSocietyStore(newName)
    local data, newData = store and store.data, newStore and newStore.data
    if type(data) ~= 'table' or type(newData) ~= 'table' or json.encode(data) == json.encode(newData) then
        return
    end

    for key in pairs(newData) do
        if data[key] == nil then
            newStore.set(key, nil)
        end
    end
    for key, value in pairs(data) do
        newStore.set(key, value)
    end
end

local function hasJob(name)
    local job = findJob(name)
    return job ~= nil and job.name == name
end

local function finishRename(change)
    local newName = renamedJobs[change.old]
    if newName and hasJob(newName) and not hasJob(change.old) then
        movePlayers({ old = change.old, name = newName })
        restoreJobs()
        for _, field in ipairs(JobReferences.updateRemaining(change.fields, change.old, newName)) do
            print(('^3%d rows in %s still use the old job name "%s"^0'):format(field.rows, field.name, change.old))
        end

        if ESX.RefreshJob and change.old:lower() ~= newName:lower() then
            ESX.RefreshJob(change.old)
        else
            ESX.RefreshJobs()
        end
    end
    renamedJobs[change.old] = nil
end

local function endRename()
    activeRenames = activeRenames - 1
    if activeRenames == 0 then
        wrongJobs = {}
    end
end

local function finishRenameLater(change)
    SetTimeout(LATE_SAVE_DELAY, function()
        waitFor(LOADING_TIME, function() return not hasLoadingPlayers() end)

        for _ = 1, RETRIES do
            local isFinished = lockJobData(function()
                local _, hasFailed = attempt(finishRename, change)
                return not hasFailed
            end)
            if isFinished then
                break
            end
            Wait(RETRY_DELAY)
        end
        endRename()
    end)
end

local function updateServer(change)
    local restarts, missing, remaining = {}, 0, {}

    if change.isRenamed then
        TriggerEvent('d-jobcreator:jobRenamed', change.old, change.name)
        rememberRename(change)
        retry(ESX.RefreshJob or ESX.RefreshJobs, change.name)
        isSwitching = false
        attempt(restoreJobs)
        attempt(reloadSociety, change, restarts)
        missing = attempt(movePlayers, change) or 0
        attempt(copySociety, change)
        remaining = retry(JobReferences.updateRemaining, change.fields, change.old, change.name) or {}
        TriggerEvent('d-jobcreator:jobChanged', change.name)

        finishRenameLater(change)
    else
        retry(refreshEsxJob, change.name)
        endRename()
    end
    attempt(updateLabels, change)

    TriggerEvent('d-jobcreator:loadjobstashes')
    TriggerClientEvent('d-jobcreator:jobRenamed', -1, change.old, change.name)
    local jobs = retry(MySQL.query.await, 'SELECT name FROM jobs')
    if jobs then
        TriggerClientEvent('d-jobcreator:receiveJobsList', -1, jobs)
    end

    return { restarts = restarts, missing = missing, remaining = remaining }
end

local function printReport(change, report, outcome)
    print(('^2The job "%s" (%s) is now "%s" (%s)^0'):format(change.old, change.oldLabel, change.name, change.label))
    if not change.isRenamed then
        return
    end

    for _, entry in ipairs(report.tables) do
        print(('  updated %s: %d'):format(entry.name, entry.rows))
    end
    for _, entry in ipairs(report.records) do
        print(('^3  not changed, check by hand: %s (%d rows)^0'):format(entry.name, entry.rows))
    end
    for _, entry in ipairs(report.scripts.lines) do
        print(('^3  not changed, check by hand: %s/%s%s  %s^0'):format(entry.resource, entry.file, entry.line and ':' .. entry.line or '', entry.text))
    end
    if report.scripts.total > #report.scripts.lines then
        print(('^3  and %d more lines in these scripts^0'):format(report.scripts.total - #report.scripts.lines))
    end
    for _, resource in ipairs(report.scripts.seededBy) do
        print(('^3  %s adds the default job "%s" again when the server starts^0'):format(resource, change.old))
    end
    for _, resource in ipairs(outcome.restarts) do
        print(('^3  restart %s to load the new name^0'):format(resource))
    end
end

registerAdminCallback('d-jobcreator:rename:apply', function(src, jobName, data)
    local confirmed = confirmations[src]
    confirmations[src] = nil

    if not confirmed or type(data) ~= 'table' or confirmed.old ~= jobName or confirmed.name ~= data.name or confirmed.label ~= data.label then
        return fail(nil, 'rename_not_confirmed')
    end

    local result = lockJobData(function()
        local change, problem
        JobSettings.exclusive(function()
            local isPrepared, first, second = pcall(prepare, jobName, confirmed)
            if not isPrepared then
                print(('^1Renaming a job: %s^0'):format(tostring(first)))
                problem = fail(nil, 'rename_failed')
                return
            end
            change, problem = first, second
            if not problem then
                activeRenames, isSwitching = activeRenames + 1, change.isRenamed
                problem = migrate(change)
                if problem then
                    isSwitching = false
                    endRename()
                end
            end
        end)
        if problem then
            return problem
        end

        local outcome = updateServer(change)
        printReport(change, confirmed.report, outcome)
        TriggerClientEvent('sendNotificationClient', src, 'success', locale('rename_done', change.label), 4000)

        local report = confirmed.report
        report.isDone = true
        report.restarts, report.missing, report.remaining = outcome.restarts, outcome.missing, outcome.remaining
        return report
    end)

    return result or fail(nil, 'rename_busy')
end, true)
