local ox_inventory = exports.ox_inventory

local KINDS = { boss = true, clothing = true, shop = true }
local GENDERS = { male = true, female = true }
local SHOP_ACCOUNTS = { money = true, bank = true }
local INTERACT_RANGE = 4.0
local HIRE_RANGE = 10.0
local MAX_PRICE = 10000000
local MAX_AMOUNT = 1000000000

local jobPoints = {}
local hasIdentity = false
local hasLastSeen = false

local function notify(src, kind, key, ...)
    TriggerClientEvent('sendNotificationClient', src, kind, locale(key, ...), 3000)
end

local function toInteger(value, min, max)
    value = tonumber(value)
    if value and value == math.floor(value) and value >= min and value <= max then
        return math.floor(value)
    end
end

local function loadJobPoints()
    local loaded = {}
    local rows = readJobData('SELECT name, job_points FROM jobs WHERE job_points IS NOT NULL')

    for _, row in ipairs(rows) do
        loaded[row.name] = json.decode(row.job_points) or {}
    end

    jobPoints = loaded
    TriggerClientEvent('d-jobcreator:jobPoints:refresh', -1)
end

AddEventHandler('d-jobcreator:databaseReady', function()
    local columns = {}
    for _, row in ipairs(MySQL.query.await([[
        SELECT COLUMN_NAME AS name FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
    ]])) do
        columns[row.name] = true
    end

    hasIdentity = columns.firstname and columns.lastname
    hasLastSeen = columns.last_seen
    loadJobPoints()
end)

AddEventHandler('d-jobcreator:jobDeleted', function(jobName)
    MySQL.update.await('DELETE FROM d_outfits WHERE job = ?', { jobName })
    loadJobPoints()
end)

AddEventHandler('d-jobcreator:jobRenamed', function(oldName, newName)
    jobPoints[oldName], jobPoints[newName] = nil, jobPoints[oldName]
    loadJobPoints()
end)

AddEventHandler('d-jobcreator:gradeDeleted', function(jobName, grade)
    MySQL.update.await('DELETE FROM d_outfits WHERE job = ? AND grade = ?', { jobName, grade })
end)

local function getGrades(jobName)
    return MySQL.query.await('SELECT grade, name, label, salary FROM job_grades WHERE job_name = ? ORDER BY grade ASC', { jobName })
end

local function hasGrade(jobName, grade)
    return MySQL.scalar.await('SELECT 1 FROM job_grades WHERE job_name = ? AND grade = ?', { jobName, grade }) ~= nil
end

local function getItemList()
    local items = {}
    for name, item in pairs(ox_inventory:Items()) do
        items[#items + 1] = { name = name, label = item.label or name }
    end
    table.sort(items, function(first, second)
        return first.label:lower() < second.label:lower()
    end)
    return items
end

local function parsePoint(jobName, kind, data)
    local point = {}
    for _, axis in ipairs({ 'x', 'y', 'z' }) do
        local value = tonumber(data[axis])
        if not value or value ~= value or math.abs(value) > 20000 then
            return nil, 'locations_invalid'
        end
        point[axis] = value + 0.0
    end

    if kind == 'boss' then
        point.grade = toInteger(data.grade, 0, 1000000)
        if not point.grade or not hasGrade(jobName, point.grade) then
            return nil, 'point_no_rank'
        end
    elseif kind == 'shop' then
        point.items = {}
        local added = {}
        for _, item in ipairs(type(data.items) == 'table' and data.items or {}) do
            local price = toInteger(item.price, 0, MAX_PRICE)
            if type(item.name) ~= 'string' or added[item.name] or not ox_inventory:Items(item.name) then
                return nil, 'point_invalid_item'
            end
            if not price then
                return nil, 'point_invalid_price'
            end
            added[item.name] = true
            point.items[#point.items + 1] = { name = item.name, price = price }
        end
        if #point.items == 0 then
            return nil, 'point_no_items'
        end
    end

    return point
end

registerAdminCallback('d-jobcreator:getJobPoint', function(_, jobName, kind)
    if not KINDS[kind] then
        return false
    end

    local point = jobPoints[jobName] and jobPoints[jobName][kind]
    local result = { point = point or false }

    if kind == 'boss' then
        result.grades = getGrades(jobName)
    elseif kind == 'shop' then
        result.items = getItemList()
    end
    return result
end)

registerAdminCallback('d-jobcreator:saveJobPoint', function(src, jobName, kind, data)
    if not KINDS[kind] then
        return false
    end

    if not MySQL.scalar.await('SELECT 1 FROM jobs WHERE name = ?', { jobName }) then
        notify(src, 'error', 'no_job_found')
        return false
    end

    local point, err
    if data then
        point, err = parsePoint(jobName, kind, data)
        if not point then
            notify(src, 'error', err)
            return false
        end
    end

    local points = {}
    for savedKind, savedPoint in pairs(jobPoints[jobName] or {}) do
        points[savedKind] = savedPoint
    end
    points[kind] = point

    MySQL.update.await('UPDATE jobs SET job_points = ? WHERE name = ?', { json.encode(points), jobName })
    loadJobPoints()
    notify(src, 'success', point and 'point_saved' or 'point_removed')
    return true
end)

local function getPoint(xPlayer, kind)
    local job = xPlayer.job
    local point = jobPoints[job.name] and jobPoints[job.name][kind]
    if point and (kind ~= 'boss' or job.grade >= point.grade) then
        return point
    end
end

local function getAccess(src, kind)
    local xPlayer = ESX.GetPlayerFromId(src)
    local point = xPlayer and getPoint(xPlayer, kind)
    if point and #(GetEntityCoords(GetPlayerPed(src)) - vector3(point.x, point.y, point.z)) <= INTERACT_RANGE then
        return xPlayer, point
    end
end

lib.callback.register('d-jobcreator:jobPoints:get', function(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    local points = {}

    if xPlayer then
        for kind in pairs(KINDS) do
            local point = getPoint(xPlayer, kind)
            if point then
                points[#points + 1] = { kind = kind, x = point.x, y = point.y, z = point.z }
            end
        end
    end
    return points
end)

local function getSocietyAccount(job)
    if GetResourceState('esx_addonaccount') ~= 'started' then
        return
    end

    local name = 'society_' .. job.name
    local account
    TriggerEvent('esx_addonaccount:getSharedAccount', name, function(result)
        account = result
    end)

    if not account then
        local success, result = pcall(function()
            return exports.esx_addonaccount:AddSharedAccount({ name = name, label = job.label }, 0)
        end)
        account = success and result or nil
    end
    return account
end

local function getMembers(jobName)
    local members, listed = {}, {}

    for _, xMember in pairs(ESX.GetExtendedPlayers('job', jobName)) do
        listed[xMember.identifier] = true
        members[#members + 1] = {
            identifier = xMember.identifier,
            name = xMember.getName(),
            grade = xMember.job.grade,
            online = true,
            id = xMember.source,
        }
    end

    local columns = 'identifier, job_grade'
    if hasIdentity then
        columns = columns .. ', firstname, lastname'
    end
    if hasLastSeen then
        columns = columns .. ', TIMESTAMPDIFF(SECOND, last_seen, CURRENT_TIMESTAMP) AS last_seen'
    end

    local rows = MySQL.query.await(('SELECT %s FROM users WHERE job = ? LIMIT 500'):format(columns), { jobName })
    for _, row in ipairs(rows) do
        if not listed[row.identifier] and not ESX.GetPlayerFromIdentifier(row.identifier) then
            members[#members + 1] = {
                identifier = row.identifier,
                name = row.firstname and ('%s %s'):format(row.firstname, row.lastname or '') or row.identifier,
                grade = row.job_grade,
                online = false,
                lastSeen = row.last_seen,
            }
        end
    end

    table.sort(members, function(first, second)
        if first.grade == second.grade then
            return first.name < second.name
        end
        return first.grade > second.grade
    end)
    return members
end

local function getCandidates(xPlayer)
    local coords = GetEntityCoords(GetPlayerPed(xPlayer.source))
    local candidates = {}

    for _, xTarget in pairs(ESX.GetExtendedPlayers()) do
        local distance = #(GetEntityCoords(GetPlayerPed(xTarget.source)) - coords)
        if xTarget.source ~= xPlayer.source and xTarget.job.name ~= xPlayer.job.name and distance <= HIRE_RANGE then
            candidates[#candidates + 1] = {
                id = xTarget.source,
                name = xTarget.getName(),
                job = xTarget.job.label,
                distance = math.floor(distance + 0.5),
            }
        end
    end

    table.sort(candidates, function(first, second)
        return first.distance < second.distance
    end)
    return candidates
end

local function getBossData(src)
    local xPlayer = ESX.GetPlayerFromId(src)
    local job = xPlayer.job
    local account = getSocietyAccount(job)
    local grades = getGrades(job.name)
    local outfits = {}

    for _, row in ipairs(MySQL.query.await('SELECT grade, gender FROM d_outfits WHERE job = ?', { job.name })) do
        outfits[row.grade] = outfits[row.grade] or {}
        outfits[row.grade][row.gender] = true
    end

    for _, grade in ipairs(grades) do
        local outfit = outfits[grade.grade] or {}
        grade.male = outfit.male == true
        grade.female = outfit.female == true
    end

    return {
        label = job.label,
        grade = job.grade,
        gradeLabel = job.grade_label,
        name = xPlayer.getName(),
        identifier = xPlayer.identifier,
        grades = grades,
        members = getMembers(job.name),
        candidates = getCandidates(xPlayer),
        balance = account and account.money or false,
        cash = xPlayer.getMoney(),
    }
end

local function applyJob(xTarget, jobName, grade)
    xTarget.setJob(jobName, grade)
    local job = ESX.GetPlayerFromId(xTarget.source).job
    return job.name == jobName and job.grade == grade
end

local bossActions = {}

function bossActions.refresh()
end

function bossActions.hire(xPlayer, targetId)
    local xTarget = ESX.GetPlayerFromId(tonumber(targetId))
    if not xTarget or xTarget.source == xPlayer.source then
        return 'boss_target_missing'
    end
    if #(GetEntityCoords(GetPlayerPed(xTarget.source)) - GetEntityCoords(GetPlayerPed(xPlayer.source))) > HIRE_RANGE then
        return 'boss_target_missing'
    end

    local job = xPlayer.job
    if xTarget.job.name == job.name then
        return 'boss_already_member'
    end

    local lowest = getGrades(job.name)[1]
    if not lowest then
        return 'point_no_rank'
    end

    if not applyJob(xTarget, job.name, lowest.grade) then
        return 'menu_failed'
    end

    notify(xTarget.source, 'success', 'boss_you_hired', job.label)
    return nil, 'boss_hired', xTarget.getName()
end

local function changeMember(xPlayer, identifier, newJob, newGrade)
    local job = xPlayer.job
    if type(identifier) ~= 'string' or identifier == xPlayer.identifier then
        return 'boss_not_yourself'
    end

    local xTarget = ESX.GetPlayerFromIdentifier(identifier)
    if xTarget then
        if xTarget.job.name ~= job.name then
            return 'boss_not_member'
        end
        if xTarget.job.grade >= job.grade then
            return 'boss_higher_rank'
        end
        if not applyJob(xTarget, newJob, newGrade) then
            return 'menu_failed'
        end
        return nil, xTarget
    end

    local row = MySQL.single.await('SELECT job, job_grade FROM users WHERE identifier = ?', { identifier })
    if not row or row.job ~= job.name then
        return 'boss_not_member'
    end
    if row.job_grade >= job.grade then
        return 'boss_higher_rank'
    end
    local lastSeen = hasLastSeen and ', last_seen = last_seen' or ''
    MySQL.update.await(('UPDATE users SET job = ?, job_grade = ?%s WHERE identifier = ? AND job = ?'):format(lastSeen), { newJob, newGrade, identifier, job.name })
end

function bossActions.setGrade(xPlayer, identifier, grade)
    grade = toInteger(grade, 0, 1000000)
    if not grade or not hasGrade(xPlayer.job.name, grade) then
        return 'boss_rank_missing'
    end
    if grade > xPlayer.job.grade then
        return 'boss_higher_rank'
    end

    local err, xTarget = changeMember(xPlayer, identifier, xPlayer.job.name, grade)
    if err then
        return err
    end
    if xTarget then
        notify(xTarget.source, 'success', 'boss_your_rank', ESX.GetPlayerFromId(xTarget.source).job.grade_label)
    end
    return nil, 'boss_rank_changed'
end

function bossActions.fire(xPlayer, identifier)
    local err, xTarget = changeMember(xPlayer, identifier, 'unemployed', 0)
    if err then
        return err
    end
    if xTarget then
        notify(xTarget.source, 'error', 'boss_you_fired', xPlayer.job.label)
    end
    return nil, 'boss_fired'
end

function bossActions.deposit(xPlayer, amount)
    amount = toInteger(amount, 1, MAX_AMOUNT)
    if not amount then
        return 'boss_invalid_amount'
    end

    local account = getSocietyAccount(xPlayer.job)
    if not account then
        return 'boss_no_account'
    end
    if xPlayer.getMoney() < amount then
        return 'not_enough_money'
    end

    xPlayer.removeMoney(amount, 'Society deposit')
    if account.addMoney(amount) == false then
        xPlayer.addMoney(amount, 'Society refund')
        return 'menu_failed'
    end
    return nil, 'boss_deposited', amount
end

function bossActions.withdraw(xPlayer, amount)
    amount = toInteger(amount, 1, MAX_AMOUNT)
    if not amount then
        return 'boss_invalid_amount'
    end

    local account = getSocietyAccount(xPlayer.job)
    if not account then
        return 'boss_no_account'
    end
    if account.money < amount then
        return 'boss_not_enough_society'
    end

    if account.removeMoney(amount) == false then
        return 'menu_failed'
    end
    xPlayer.addMoney(amount, 'Society withdraw')
    return nil, 'boss_withdrawn', amount
end

local function parseOutfitParts(parts, minDrawable)
    local result = {}
    if type(parts) ~= 'table' or #parts == 0 or #parts > 12 then
        return
    end

    for _, part in ipairs(parts) do
        local id = toInteger(part.id, 0, 11)
        local drawable = toInteger(part.drawable, minDrawable, 100000)
        local texture = toInteger(part.texture, -1, 1000)
        if not id or not drawable or not texture then
            return
        end
        result[#result + 1] = { id = id, drawable = drawable, texture = math.max(texture, 0) }
    end
    return result
end

function bossActions.saveOutfit(xPlayer, grade, gender, outfit)
    grade = toInteger(grade, 0, 1000000)
    if not grade or not hasGrade(xPlayer.job.name, grade) then
        return 'boss_rank_missing'
    end
    if not GENDERS[gender] then
        return 'clothing_wrong_model'
    end

    local components = type(outfit) == 'table' and parseOutfitParts(outfit.components, 0)
    local props = type(outfit) == 'table' and parseOutfitParts(outfit.props, -1)
    if not components or not props then
        return 'menu_failed'
    end

    MySQL.update.await([[
        INSERT INTO d_outfits (job, grade, gender, outfit) VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE outfit = VALUES(outfit)
    ]], { xPlayer.job.name, grade, gender, json.encode({ components = components, props = props }) })
    return nil, 'boss_outfit_saved'
end

function bossActions.clearOutfit(xPlayer, grade)
    MySQL.update.await('DELETE FROM d_outfits WHERE job = ? AND grade = ?', { xPlayer.job.name, toInteger(grade, 0, 1000000) or -1 })
    return nil, 'boss_outfit_cleared'
end

lib.callback.register('d-jobcreator:boss:get', function(src)
    return getAccess(src, 'boss') and getBossData(src) or false
end)

lib.callback.register('d-jobcreator:boss:action', function(src, action, ...)
    local xPlayer = getAccess(src, 'boss')
    if not xPlayer or not bossActions[action] then
        notify(src, 'error', 'point_no_access')
        return false
    end

    local err, message, arg = bossActions[action](xPlayer, ...)
    if err then
        notify(src, 'error', err)
    elseif message then
        notify(src, 'success', message, arg)
    end
    return getAccess(src, 'boss') and getBossData(src) or false
end)

lib.callback.register('d-jobcreator:clothing:get', function(src, gender)
    local xPlayer = getAccess(src, 'clothing')
    if not xPlayer or not GENDERS[gender] then
        return false, 'point_no_access'
    end

    local outfit = MySQL.scalar.await('SELECT outfit FROM d_outfits WHERE job = ? AND grade = ? AND gender = ?', { xPlayer.job.name, xPlayer.job.grade, gender })
    if not outfit then
        return false, 'clothing_not_set'
    end
    return json.decode(outfit)
end)

local function getShopData(xPlayer, point)
    local items = {}
    for _, item in ipairs(point.items) do
        local definition = ox_inventory:Items(item.name)
        if definition then
            items[#items + 1] = { name = item.name, label = definition.label, price = item.price }
        end
    end

    return {
        label = xPlayer.job.label,
        items = items,
        money = xPlayer.getMoney(),
        bank = xPlayer.getAccount('bank').money,
    }
end

lib.callback.register('d-jobcreator:shop:get', function(src)
    local xPlayer, point = getAccess(src, 'shop')
    return xPlayer and getShopData(xPlayer, point) or false
end)

local function buyItem(src, xPlayer, point, name, count, account)
    local price
    for _, item in ipairs(point.items) do
        if item.name == name then
            price = item.price
            break
        end
    end

    count = toInteger(count, 1, 1000)
    if not price or not count or not SHOP_ACCOUNTS[account] then
        return 'menu_failed'
    end

    local total = price * count
    if xPlayer.getAccount(account).money < total then
        return 'not_enough_money'
    end
    if not ox_inventory:CanCarryItem(src, name, count) then
        return 'shop_cannot_carry'
    end

    if total > 0 then
        xPlayer.removeAccountMoney(account, total, 'Job shop')
    end
    if not ox_inventory:AddItem(src, name, count) then
        if total > 0 then
            xPlayer.addAccountMoney(account, total, 'Job shop refund')
        end
        return 'menu_failed'
    end
end

lib.callback.register('d-jobcreator:shop:buy', function(src, name, count, account)
    local xPlayer, point = getAccess(src, 'shop')
    if not xPlayer then
        notify(src, 'error', 'point_no_access')
        return false
    end

    local err = buyItem(src, xPlayer, point, name, count, account)
    if err then
        notify(src, 'error', err)
    else
        notify(src, 'success', 'shop_bought')
    end
    return getShopData(ESX.GetPlayerFromId(src), point)
end)
