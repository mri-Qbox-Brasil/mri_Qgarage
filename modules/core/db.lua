local UPDATE_SQL = {
    ADD_COLUMN_BALANCE = 'ALTER TABLE player_vehicles ADD balance int(11) NOT NULL DEFAULT 0;',
    ADD_COLUMN_PAYMENTAMOUNT = 'ALTER TABLE player_vehicles ADD paymentamount int(11) NOT NULL DEFAULT 0;',
    ADD_COLUMN_PAYMENTSLEFT = 'ALTER TABLE player_vehicles ADD paymentsleft int(11) NOT NULL DEFAULT 0;',
    ADD_COLUMN_FINANCETIME = 'ALTER TABLE player_vehicles ADD financetime int(11) NOT NULL DEFAULT 0;',
    -- police_impound stores vehicle deformation; older installs lack this column.
    ADD_COLUMN_DEFORMATION_IMPOUND = 'ALTER TABLE police_impound ADD deformation longtext DEFAULT NULL;',
    -- every plate lookup is "plate = ? OR fakeplate = ?", without this index it scans the whole table
    ADD_INDEX_FAKEPLATE = 'ALTER TABLE player_vehicles ADD INDEX fakeplate (fakeplate);',
    ADD_INDEX_IMPOUND_PLATE = 'ALTER TABLE police_impound ADD INDEX plate (plate);',
}

AddEventHandler('onResourceStart', function(resource)
    if resource == GetCurrentResourceName() then
        -- Ownership table for purchasable garage interiors (Phase 2).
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

        -- Police impound (also shipped as sql/policeimpound.sql). Created
        -- here too so a fresh install works without importing that file by hand.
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

        local results = {}
        for k, v in pairs(UPDATE_SQL) do
            local status, err = pcall(function()
                MySQL.Sync.execute(v, {})
            end)
            if not status and not string.find(string.lower(err), 'duplicate') then
                results[#results + 1] = {
                    script = k,
                    error = err
                }
            end
        end
        if #results > 0 then
            print(string.format('^1Errors: %s^0', json.encode(results)))
        end
    end
end)
