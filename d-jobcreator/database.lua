-- Creates the table and the `jobs` columns this resource needs when they are missing,
-- so d_garages.sql doesn't have to be imported by hand. Existing data is not touched.
local jobColumns = {
    { name = 'whitelisted', definition = 'TINYINT(1) NOT NULL DEFAULT 0' }, -- not in ESX's es_extended.sql, only in legacy.sql
    { name = 'stash_location', definition = 'TEXT DEFAULT NULL' },
    { name = 'stash_capacity', definition = 'INT(11) DEFAULT 0' },
    { name = 'stash_slots', definition = 'INT(11) DEFAULT 0' },
}

MySQL.ready(function()
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `d_garages` (
            `id` int(11) NOT NULL AUTO_INCREMENT,
            `name` varchar(50) NOT NULL,
            `location` varchar(100) NOT NULL,
            `spawn_location` varchar(100) NOT NULL,
            `vehicles` text NOT NULL,
            `type` enum('car','helicopter','boat') NOT NULL,
            `blip` tinyint(1) NOT NULL DEFAULT 1,
            `job` varchar(50) NOT NULL,
            PRIMARY KEY (`id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=latin1 COLLATE=latin1_swedish_ci
    ]])

    local rows = MySQL.query.await([[
        SELECT COLUMN_NAME AS name FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'jobs'
    ]])

    local existing = {}
    for _, row in ipairs(rows) do
        existing[row.name] = true
    end

    for _, column in ipairs(jobColumns) do
        if not existing[column.name] then
            MySQL.query.await(('ALTER TABLE `jobs` ADD COLUMN `%s` %s'):format(column.name, column.definition))
            print(('Added missing column `%s` to the `jobs` table.'):format(column.name))
        end
    end

    TriggerEvent('d-jobcreator:databaseReady')
end)
