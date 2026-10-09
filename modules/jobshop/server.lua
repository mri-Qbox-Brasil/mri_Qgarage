if not Config.UseJobVechileShop then return end

--- Shop and entry for this player's job and model, from the server config only
---@return table? shop
---@return table? entry
local function getJobShopEntry(src, model)
    local player = fw.getPlayer(src)
    if not player then return end
    local jobName = player.job and player.job.name
    local grade = player.job and (player.job.grade and player.job.grade.level or player.job.grade) or 0

    for i = 1, #Config.JobVehicleShop do
        local shop = Config.JobVehicleShop[i]
        local entry = shop.job == jobName and shop.vehicle and shop.vehicle[model]
        if entry and entry.forRank and entry.forRank[grade] then
            return shop, entry
        end
    end
end

local function newPlate(prefix)
    for _ = 1, 20 do
        local plate = ('%s %s'):format(prefix, lib.string.random('1111'))
        if not MySQL.scalar.await('SELECT 1 FROM player_vehicles WHERE plate = ? OR fakeplate = ? LIMIT 1', { plate, plate }) then
            return plate
        end
    end
end

local buying = {}

--- Price, rank, plate and spot all come from the server: charge, register, then spawn with the player inside
lib.callback.register('mri_Qgarage:cb_server:buyJobVehicle', function(src, model)
    if type(model) ~= 'string' or buying[src] then return false end
    local shop, entry = getJobShopEntry(src, model)
    if not shop then return false, locale('garage.job_veh_unavailable') end

    local citizenid, license = fw.getIdentifier(src, true)
    if not citizenid then return false end
    if #(GetEntityCoords(GetPlayerPed(src)) - shop.ped.coords.xyz) > 15.0 then return false end

    buying[src] = true
    local ok, netId, plate = pcall(function()
        local plate = newPlate(entry.prefixPlate or 'JOB')
        if not plate then return false, locale('garage.spawn_failed') end

        local price = tonumber(entry.price) or 0
        if price > 0 and not fw.removeMoney(src, 'bank', price) then return false, locale('garage.no_bank') end

        local props = { model = joaat(model), plate = plate }
        Vehicles.insertVehicle({ citizenid = citizenid, license = license, model = model, props = props, plate = plate })

        local spawned, spawnedNetId = pcall(qbx.spawnVehicle, { model = model, spawnSource = shop.spawn, warp = GetPlayerPed(src), props = props })
        if not spawned then
            -- bought and registered: it waits in the impound like any lost car
            lib.print.warn(('job shop spawn failed for %s (%s): %s'):format(src, model, spawnedNetId))
            return false, locale('garage.spawn_failed')
        end
        utils.notify(src, locale('notify.success.vehicleshop.buyVehicle', entry.label, lib.math.groupdigits(price, '.')), 'success', 8000)
        return spawnedNetId, plate
    end)
    buying[src] = nil
    if not ok then lib.print.error(netId) return false end
    return netId, plate
end)

AddEventHandler('playerDropped', function()
    buying[source] = nil
end)
