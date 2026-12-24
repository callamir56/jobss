local jobColumns = {
    { name = 'whitelisted', definition = 'TINYINT(1) NOT NULL DEFAULT 0' },
    { name = 'stash_location', definition = 'TEXT DEFAULT NULL' },
    { name = 'stash_capacity', definition = 'INT(11) DEFAULT 0' },
    { name = 'stash_slots', definition = 'INT(11) DEFAULT 0' },
    { name = 'job_menu', definition = 'TEXT DEFAULT NULL' },
    { name = 'job_points', definition = 'TEXT DEFAULT NULL' },
    { name = 'job_blip', definition = 'TEXT DEFAULT NULL' },
    { name = 'job_duty', definition = 'TEXT DEFAULT NULL' },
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

    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `d_outfits` (
            `job` varchar(50) NOT NULL,
            `grade` int(11) NOT NULL,
            `gender` varchar(6) NOT NULL,
            `outfit` text NOT NULL,
            PRIMARY KEY (`job`, `grade`, `gender`)
        ) ENGINE=InnoDB
    ]])

    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `d_duty` (
            `identifier` varchar(100) NOT NULL,
            `job` varchar(50) NOT NULL,
            `on_duty` tinyint(1) NOT NULL,
            PRIMARY KEY (`identifier`)
        ) ENGINE=InnoDB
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
