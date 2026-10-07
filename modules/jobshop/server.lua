--- Job shop entry for this player's job and model, from the server config only
---@return table? entry
---@return boolean? rankOk
function getJobShopEntry(src, model)
    if not Config.UseJobVechileShop then return end
    local player = fw.getPlayer(src)
    if not player then return end
    local jobName = player.job and player.job.name
    local grade = player.job and (player.job.grade and player.job.grade.level or player.job.grade) or 0

    for i = 1, #Config.JobVehicleShop do
        local shop = Config.JobVehicleShop[i]
        if shop.job == jobName and shop.vehicle and shop.vehicle[model] then
            local entry = shop.vehicle[model]
            return entry, entry.forRank and entry.forRank[grade] and true or false
        end
    end
end

RegisterNetEvent('mri_Qgarage:server:buyVehicle', function(vehData)
    if GetInvokingResource() then return end
    local src = source
    if type(vehData) ~= 'table' or type(vehData.model) ~= 'string' then return end

    -- Price, job and rank are ALL taken from the server config, never from the client.
    local entry, rankOk = getJobShopEntry(src, vehData.model)
    if not entry then
        return utils.notify(src, locale('garage.job_veh_unavailable'), 'error', 8000)
    end
    if not rankOk then
        return utils.notify(src, locale('garage.job_veh_rank'), 'error', 8000)
    end

    local price = tonumber(entry.price) or 0
    local citizenid, license = fw.getIdentifier(src, true)
    if not citizenid then return end

    if not fw.removeMoney(src, 'bank', price) then
        return utils.notify(src, locale('garage.no_bank'), 'error', 8000)
    end

    Vehicles.insertVehicle({
        citizenid = citizenid,
        license = license,
        model = vehData.model,
        props = vehData.props,
        plate = vehData.plate,
    })
    utils.notify(src, locale('notify.success.vehicleshop.buyVehicle', entry.label, price), 'success', 8000)
end)