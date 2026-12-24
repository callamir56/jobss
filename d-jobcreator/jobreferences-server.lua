JobReferences = {}

local TEXT_TYPES = { char = true, varchar = true, tinytext = true, text = true, mediumtext = true, longtext = true }
local TRANSACTIONAL_ENGINES = { innodb = true, xtradb = true }
local JOB_COLUMNS = { '^job%d*$', '^job_?name$', '^job_?id$', '^society$', '^society_?name$', '^society_?id$' }
local OWN_TABLES = { jobs = true, job_grades = true, d_garages = true, d_outfits = true, d_duty = true }
local IGNORED_COLUMNS = { label = true, title = true, description = true }
local MAX_TABLE_ROWS = 200000
local MAX_TABLE_SIZE = 256 * 1024 * 1024

local NAMES = {
    job = { '%s' },
    society = { 'society_%s' },
    any = { '%s', 'society_%s' },
    stash = { 'stash_%s', 'society_%s' },
}

local EMPTY_STASH = [[(`data` IS NULL OR `data` IN ('', '{}', '[]', 'null', '''{}'''))]]

local KNOWN_FIELDS = {
    { table = 'jobs', column = 'name', kind = 'job' },
    { table = 'job_grades', column = 'job_name', kind = 'job' },
    { table = 'users', column = 'job', kind = 'job' },
    { table = 'd_garages', column = 'job', kind = 'job' },
    { table = 'd_outfits', column = 'job', kind = 'job' },
    { table = 'd_duty', column = 'job', kind = 'job' },
    { table = 'owned_vehicles', column = 'job', kind = 'job' },
    { table = 'addon_account', column = 'name', kind = 'society', empty = 'TRUE' },
    { table = 'addon_account_data', column = 'account_name', kind = 'society', empty = 'COALESCE(`money`, 0) = 0' },
    { table = 'addon_inventory', column = 'name', kind = 'society', empty = 'TRUE' },
    { table = 'addon_inventory_items', column = 'inventory_name', kind = 'society', empty = 'COALESCE(`count`, 0) = 0' },
    { table = 'datastore', column = 'name', kind = 'society', empty = 'TRUE' },
    { table = 'datastore_data', column = 'name', kind = 'society', empty = EMPTY_STASH },
    { table = 'billing', column = 'target', kind = 'society' },
    { table = 'billing_payments', column = 'target', kind = 'society' },
    { table = 'society_moneywash', column = 'society', kind = 'any' },
    { table = 'society_moneywash_operations', column = 'society', kind = 'any' },
    { table = 'ox_inventory', column = 'name', kind = 'stash', empty = EMPTY_STASH },
}

local function quote(name)
    return ('`%s`'):format(name:gsub('`', '``'))
end

local function sortedKeys(list)
    local keys = {}
    for key in pairs(list) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

local function getNames(kind, jobName)
    local names = {}
    for index, pattern in ipairs(NAMES[kind]) do
        names[index] = pattern:format(jobName)
    end
    return names
end

function JobReferences.readSchema()
    local schema = {}

    for _, row in ipairs(MySQL.query.await([[
        SELECT c.TABLE_NAME AS tableName, c.COLUMN_NAME AS columnName, c.DATA_TYPE AS dataType, c.EXTRA AS extra,
            c.CHARACTER_MAXIMUM_LENGTH AS maxLength, c.CHARACTER_SET_NAME AS charset,
            t.ENGINE AS engine, t.TABLE_ROWS AS tableRows, t.DATA_LENGTH AS dataLength
        FROM information_schema.COLUMNS c
        JOIN information_schema.TABLES t ON t.TABLE_SCHEMA = c.TABLE_SCHEMA AND t.TABLE_NAME = c.TABLE_NAME
        WHERE c.TABLE_SCHEMA = DATABASE() AND t.TABLE_TYPE = 'BASE TABLE'
            AND (c.CHARACTER_SET_NAME IS NOT NULL OR c.DATA_TYPE = 'json')
    ]])) do
        local extra = (row.extra or ''):upper()
        local entry = schema[row.tableName]
        if not entry then
            entry = {
                columns = {},
                isTransactional = TRANSACTIONAL_ENGINES[(row.engine or ''):lower()] == true,
                isLarge = (tonumber(row.tableRows) or 0) > MAX_TABLE_ROWS or (tonumber(row.dataLength) or 0) > MAX_TABLE_SIZE,
            }
            schema[row.tableName] = entry
        end

        if not extra:find('VIRTUAL', 1, true) and not extra:find('STORED', 1, true) and not extra:find('PERSISTENT', 1, true) then
            entry.columns[row.columnName] = {
                isText = TEXT_TYPES[row.dataType:lower()] == true,
                maxLength = tonumber(row.maxLength),
                isUnicode = (row.charset or ''):find('^utf8') ~= nil,
            }
        end
    end

    return schema
end

local function isJobColumn(columnName)
    local name = columnName:lower()
    for _, pattern in ipairs(JOB_COLUMNS) do
        if name:find(pattern) then
            return true
        end
    end
    return false
end

local function addField(fields, schema, field)
    local entry = schema[field.table]
    local column = entry and entry.columns[field.column]
    if column and column.isText then
        fields[#fields + 1] = {
            table = field.table,
            column = field.column,
            kind = field.kind,
            empty = field.empty,
            detected = field.detected,
            maxLength = column.maxLength,
            isTransactional = entry.isTransactional,
            isLarge = entry.isLarge,
        }
    end
end

function JobReferences.getFields(schema)
    local fields, known = {}, {}

    for _, field in ipairs(KNOWN_FIELDS) do
        known[field.table .. '.' .. field.column] = true
        addField(fields, schema, field)
    end

    for _, tableName in ipairs(sortedKeys(schema)) do
        if not OWN_TABLES[tableName] then
            for _, columnName in ipairs(sortedKeys(schema[tableName].columns)) do
                if isJobColumn(columnName) and not known[tableName .. '.' .. columnName] then
                    addField(fields, schema, { table = tableName, column = columnName, kind = 'any', detected = true })
                end
            end
        end
    end

    return fields
end

function JobReferences.getMaxNameLength(fields)
    local length = 50
    for _, field in ipairs(fields) do
        for _, name in ipairs(getNames(field.kind, '')) do
            length = math.min(length, (field.maxLength or length) - #name)
        end
    end
    return length
end

local function countReferences(field, oldName, newName)
    local oldNames, newNames = getNames(field.kind, oldName), getNames(field.kind, newName)
    local column, marks = quote(field.column), ('?, '):rep(#oldNames):sub(1, -3)
    local empty = field.empty or 'FALSE'
    local values = {}

    for _, names in ipairs({ oldNames, newNames, newNames }) do
        for _, name in ipairs(names) do
            values[#values + 1] = name
        end
    end

    local row = MySQL.single.await(([[
        SELECT COUNT(CASE WHEN %s IN (%s) THEN 1 END) AS found,
            COUNT(CASE WHEN %s IN (%s) AND NOT (%s) THEN 1 END) AS taken,
            COUNT(CASE WHEN %s IN (%s) AND (%s) THEN 1 END) AS leftover
        FROM %s
    ]]):format(column, marks, column, marks, empty, column, marks, empty, quote(field.table)), values)

    return tonumber(row.found), tonumber(row.taken), tonumber(row.leftover)
end

function JobReferences.count(fields, oldName, newName)
    local isSameName = oldName:lower() == newName:lower()
    local used, taken = {}, {}

    for _, field in ipairs(fields) do
        if not (field.detected and field.isLarge) then
            local found, inUse, leftover = countReferences(field, oldName, newName)
            if not field.isTransactional then
                inUse, leftover = inUse + leftover, 0
            end
            field.rows = found
            field.leftover = isSameName and 0 or leftover
            if found > 0 then
                used[#used + 1] = field
            end
            if inUse > 0 and not isSameName then
                taken[#taken + 1] = ('%s.%s (%d)'):format(field.table, field.column, inUse)
            end
        end
    end

    return used, taken
end

function JobReferences.getBlockingKeys(fields)
    local columns = {}
    for _, field in ipairs(fields) do
        columns[field.table:lower() .. '.' .. field.column:lower()] = true
    end

    local blocking = {}
    for _, row in ipairs(MySQL.query.await([[
        SELECT k.TABLE_NAME AS tableName, k.COLUMN_NAME AS columnName, k.REFERENCED_TABLE_NAME AS parentTable,
            k.REFERENCED_COLUMN_NAME AS parentColumn, r.UPDATE_RULE AS updateRule
        FROM information_schema.KEY_COLUMN_USAGE k
        JOIN information_schema.REFERENTIAL_CONSTRAINTS r
            ON r.CONSTRAINT_SCHEMA = k.CONSTRAINT_SCHEMA AND r.CONSTRAINT_NAME = k.CONSTRAINT_NAME AND r.TABLE_NAME = k.TABLE_NAME
        WHERE k.TABLE_SCHEMA = DATABASE() AND k.REFERENCED_TABLE_NAME IS NOT NULL
    ]])) do
        if columns[row.parentTable:lower() .. '.' .. row.parentColumn:lower()] and row.updateRule:upper() ~= 'CASCADE' then
            blocking[#blocking + 1] = ('%s.%s -> %s.%s'):format(row.tableName, row.columnName, row.parentTable, row.parentColumn)
        end
    end
    return blocking
end

function JobReferences.getUpdates(field, oldName, newName)
    local updates = {}
    local oldNames, newNames = getNames(field.kind, oldName), getNames(field.kind, newName)
    local tableName, column = quote(field.table), quote(field.column)

    if (field.leftover or 0) > 0 then
        for _, name in ipairs(newNames) do
            updates[#updates + 1] = { query = ('DELETE FROM %s WHERE %s = ? AND %s'):format(tableName, column, field.empty), values = { name } }
        end
    end
    for index, name in ipairs(oldNames) do
        updates[#updates + 1] = { query = ('UPDATE %s SET %s = ? WHERE %s = ?'):format(tableName, column, column), values = { newNames[index], name } }
    end
    return updates
end

function JobReferences.updateRemaining(fields, oldName, newName)
    local remaining = {}

    for _, field in ipairs(fields) do
        if not (field.detected and field.isLarge) then
            local tableName, column = quote(field.table), quote(field.column)
            local newNames = getNames(field.kind, newName)

            for index, name in ipairs(getNames(field.kind, oldName)) do
                local isUsed = ('SELECT COUNT(*) FROM %s WHERE %s = ? AND CAST(%s AS BINARY) = ?'):format(tableName, column, column)
                if MySQL.scalar.await(isUsed, { name, name }) > 0 then
                    pcall(MySQL.update.await, ('UPDATE %s SET %s = ? WHERE %s = ?'):format(tableName, column, column), { newNames[index], name })
                    local rows = MySQL.scalar.await(isUsed, { name, name })
                    if rows > 0 then
                        remaining[#remaining + 1] = { name = ('%s.%s'):format(field.table, field.column), rows = rows }
                    end
                end
            end
        end
    end

    return remaining
end

function JobReferences.findOtherRecords(schema, fields, jobName)
    local known, found, skipped = {}, {}, {}
    for _, field in ipairs(fields) do
        known[field.table .. '.' .. field.column] = true
    end

    local names = getNames('any', jobName)
    local patterns = {}
    for index, name in ipairs(names) do
        patterns[index] = ('%%"%s"%%'):format(name:gsub('[!%%_]', '!%0'))
    end

    for _, tableName in ipairs(sortedKeys(schema)) do
        local entry = schema[tableName]
        local columns, selects, values = {}, {}, {}

        if not OWN_TABLES[tableName] then
            for _, columnName in ipairs(sortedKeys(entry.columns)) do
                if not known[tableName .. '.' .. columnName] and not IGNORED_COLUMNS[columnName:lower()] then
                    local column = ('CAST(%s AS BINARY)'):format(quote(columnName))
                    columns[#columns + 1] = columnName
                    selects[#selects + 1] = ("COUNT(CASE WHEN %s IN (?, ?) OR %s LIKE ? ESCAPE '!' OR %s LIKE ? ESCAPE '!' THEN 1 END) AS c%d"):format(column, column, column, #columns)
                    for _, value in ipairs({ names[1], names[2], patterns[1], patterns[2] }) do
                        values[#values + 1] = value
                    end
                end
            end
        end

        if entry.isLarge and (#columns > 0 or not OWN_TABLES[tableName]) then
            skipped[#skipped + 1] = tableName
        elseif #columns > 0 then
            local success, row = pcall(MySQL.single.await, ('SELECT %s FROM %s'):format(table.concat(selects, ', '), quote(tableName)), values)
            if not success or not row then
                skipped[#skipped + 1] = tableName
            else
                for index, columnName in ipairs(columns) do
                    local rows = tonumber(row['c' .. index]) or 0
                    if rows > 0 then
                        found[#found + 1] = { name = ('%s.%s'):format(tableName, columnName), rows = rows }
                    end
                end
            end
        end
    end

    return found, skipped
end

local FILE_TYPES = { lua = true, js = true, json = true, cfg = true }
local SKIPPED_FOLDERS = { node_modules = true, stream = true, html = true, web = true, nui = true, ui = true, locale = true, locales = true, translations = true }
local MANIFEST_KEYS = { 'shared_script', 'server_script', 'client_script', 'file' }
local CATALOG_RESOURCE, CATALOG_FILE = 'esx_lib', 'imports/catalog/data.json'
local MAX_DEPTH = 8
local MAX_FILES = 800
local MAX_FILE_SIZE = 512 * 1024
local MAX_LINES_PER_RESOURCE = 30
local MAX_LINES = 300
local MAX_LINE_LENGTH = 140
local TIME_SLICE = 8

local pausedAt = 0

local function pause()
    if GetGameTimer() - pausedAt >= TIME_SLICE then
        Wait(0)
        pausedAt = GetGameTimer()
    end
end

local function getExtension(name)
    return (name:match('%.([%w_]+)$') or ''):lower()
end

local function listFolder(path)
    local names = {}
    local isOpen, folder = pcall(io.readdir, path)
    if isOpen and folder then
        pcall(function()
            for name in folder:lines() do
                names[#names + 1] = name
            end
        end)
        pcall(folder.close, folder)
    end
    return names
end

local function collectFiles(root, folder, files, depth)
    for _, name in ipairs(listFolder(root .. '/' .. folder)) do
        if #files >= MAX_FILES then
            return
        end
        pause()

        if name:find('.', 1, true) then
            if FILE_TYPES[getExtension(name)] then
                files[#files + 1] = folder .. name
            end
        elseif depth < MAX_DEPTH and not SKIPPED_FOLDERS[name:lower()] then
            collectFiles(root, folder .. name .. '/', files, depth + 1)
        end
    end
end

local function collectManifestFiles(resource)
    local files, isComplete = {}, true
    for _, key in ipairs(MANIFEST_KEYS) do
        for index = 0, GetNumResourceMetadata(resource, key) - 1 do
            local path = GetResourceMetadata(resource, key, index)
            if path:find('*', 1, true) then
                isComplete = false
            elseif path:sub(1, 1) ~= '@' and FILE_TYPES[getExtension(path)] then
                files[#files + 1] = path
            end
        end
    end
    return files, isComplete
end

local function getFiles(resource)
    if not io or not io.readdir then
        return collectManifestFiles(resource)
    end

    local files = {}
    collectFiles(GetResourcePath(resource), '', files, 0)
    if #files == 0 then
        return collectManifestFiles(resource)
    end
    return files, #files < MAX_FILES
end

local function buildPatterns(jobName)
    local name = jobName:gsub('%W', '%%%0')
    return {
        '["\'`]' .. name .. '["\'`]',
        '%f[%w_]society_' .. name .. '%f[^%w_]',
        '%f[%w_]' .. name .. '%f[^%w_]%s*=[^=]',
        '[%w_%]]%.' .. name .. '%f[^%w_]',
    }
end

local function findInLine(line, patterns)
    if line:find('^%s*%-%-') or line:find('^%s*//') then
        return
    end
    for _, pattern in ipairs(patterns) do
        local position = line:find(pattern)
        if position then
            return position
        end
    end
end

local function shorten(line, position)
    if #line > MAX_LINE_LENGTH then
        local start = math.max(1, position - MAX_LINE_LENGTH // 2)
        line = line:sub(start, start + MAX_LINE_LENGTH - 1)
    end
    return (line:gsub('[^%g ]', ' '):match('^%s*(.-)%s*$'))
end

local function getSeededBy(jobName)
    local content = GetResourceState(CATALOG_RESOURCE) == 'started' and LoadResourceFile(CATALOG_RESOURCE, CATALOG_FILE)
    local isValid, catalog = pcall(json.decode, content or '')
    if not isValid or type(catalog) ~= 'table' or type(catalog.resources) ~= 'table' then
        return {}
    end

    local resources = {}
    for resource, definition in pairs(catalog.resources) do
        local lists = { definition.seeds }
        for _, seeds in pairs(type(definition.locales) == 'table' and definition.locales or {}) do
            lists[#lists + 1] = seeds
        end

        for _, seeds in pairs(lists) do
            for _, seed in ipairs(type(seeds) == 'table' and seeds or {}) do
                if seed.table == 'jobs' and seed.row and seed.row.name == jobName and GetResourceState(resource) == 'started' then
                    resources[resource] = true
                end
            end
        end
    end
    return sortedKeys(resources)
end

function JobReferences.scanScripts(jobName)
    local result = { lines = {}, total = 0, unchecked = {}, seededBy = getSeededBy(jobName) }
    local patterns = buildPatterns(jobName)
    local own = GetCurrentResourceName()

    local function add(resource, file, line, text, count)
        result.total = result.total + 1
        if count <= MAX_LINES_PER_RESOURCE and #result.lines < MAX_LINES then
            result.lines[#result.lines + 1] = { resource = resource, file = file, line = line, text = text }
        end
    end

    local function scanFile(resource, file, count)
        local content = LoadResourceFile(resource, file)
        if not content or #content > MAX_FILE_SIZE then
            return count, content == nil
        end
        if content:sub(1, 4) == 'FXAP' then
            return count, true
        end
        if not content:find(jobName, 1, true) then
            return count
        end

        local number = 0
        for line in (content .. '\n'):gmatch('([^\n]*)\n') do
            number = number + 1
            local position = line:find(jobName, 1, true) and findInLine(line .. ' ', patterns)
            if position then
                count = count + 1
                add(resource, file, number, shorten(line, position), count)
            end
        end
        return count
    end

    for index = 0, GetNumResources() - 1 do
        local resource = GetResourceByFindIndex(index)
        if resource and resource ~= own and GetResourceState(resource) == 'started' then
            local files, isComplete = getFiles(resource)
            local count, isUnreadable = 0, false

            for _, file in ipairs(files) do
                if resource ~= CATALOG_RESOURCE or file ~= CATALOG_FILE then
                    local isHidden
                    count, isHidden = scanFile(resource, file, count)
                    isUnreadable = isUnreadable or isHidden
                    pause()
                end
            end

            if not isComplete or isUnreadable then
                result.unchecked[#result.unchecked + 1] = resource
            end
        end
    end

    local policeJobs = GetConvar('inventory:police', '["police", "sheriff"]')
    if GetResourceState('ox_inventory') == 'started' and policeJobs:find(('"%s"'):format(jobName), 1, true) then
        add('ox_inventory', 'server.cfg', nil, ('setr inventory:police %s'):format(policeJobs), 1)
    end

    table.sort(result.unchecked)
    return result
end
