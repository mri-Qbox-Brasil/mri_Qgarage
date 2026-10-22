--- Tables and columns this resource owns, created on boot when missing. QG.dbReady flips once done.

-- columns other scripts own (finance, qbx base) are left to them
local COLUMNS <const> = {
    { 'player_vehicles', 'vehicle_name', 'longtext DEFAULT NULL' },
    { 'player_vehicles', 'deformation', 'longtext DEFAULT NULL' },
    { 'police_impound', 'deformation', 'longtext DEFAULT NULL' },
}

-- every plate lookup is "plate = ? OR fakeplate = ?", without these it scans the whole table
local INDEXES <const> = {
    { 'player_vehicles', 'fakeplate' },
    { 'police_impound', 'plate' },
}

QG.dbReady = false

CreateThread(function()
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `mri_garage_interiors` (
          `id` INT AUTO_INCREMENT PRIMARY KEY,
          `citizenid` VARCHAR(64) NOT NULL,
          `garage_label` VARCHAR(128) NOT NULL,
          `interior_key` VARCHAR(64) NOT NULL,
          `tier` VARCHAR(48) NOT NULL DEFAULT 'basic',
          `price_paid` INT NOT NULL DEFAULT 0,
          `purchased_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          UNIQUE KEY `player_garage` (`citizenid`, `garage_label`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    ]])

    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `police_impound` (
          `citizenid` varchar(50) NOT NULL,
          `plate` varchar(50) DEFAULT NULL,
          `vehicle` longtext DEFAULT NULL,
          `props` longtext DEFAULT NULL,
          `deformation` longtext DEFAULT NULL,
          `owner` longtext DEFAULT NULL,
          `officer` longtext DEFAULT NULL,
          `date` longtext NOT NULL,
          `fine` bigint(20) DEFAULT 0,
          `paid` tinyint(4) DEFAULT 0,
          `garage` longtext NOT NULL,
          KEY `plate` (`plate`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8 COLLATE=utf8_general_ci;
    ]])

    -- cars of an owned fleet (fleetMode 'owned'): each one keeps its plate, tuning and damage
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `mri_qgarage_fleet` (
          `id` INT AUTO_INCREMENT PRIMARY KEY,
          `garage` VARCHAR(128) NOT NULL,
          `model` VARCHAR(64) NOT NULL,
          `plate` VARCHAR(8) NOT NULL,
          `mods` LONGTEXT DEFAULT NULL,
          `deformation` LONGTEXT DEFAULT NULL,
          `fuel` INT NOT NULL DEFAULT 100,
          `engine` INT NOT NULL DEFAULT 1000,
          `body` INT NOT NULL DEFAULT 1000,
          `citizenid` VARCHAR(64) DEFAULT NULL,
          UNIQUE KEY `plate` (`plate`),
          KEY `garage` (`garage`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    ]])

    for _, c in ipairs(COLUMNS) do
        local exists = MySQL.scalar.await('SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?', { c[1], c[2] })
        if not exists then MySQL.query.await(('ALTER TABLE `%s` ADD `%s` %s'):format(c[1], c[2], c[3])) end
    end

    for _, i in ipairs(INDEXES) do
        local exists = MySQL.scalar.await('SELECT 1 FROM information_schema.STATISTICS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ? LIMIT 1', { i[1], i[2] })
        if not exists then MySQL.query.await(('ALTER TABLE `%s` ADD INDEX `%s` (`%s`)'):format(i[1], i[2], i[2])) end
    end

    QG.dbReady = true
end)
