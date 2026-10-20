--- Mileage reported by the driver, capped by the time since the last report
local MAX_SPEED <const> = 120 -- meters per second, faster than any land car
local lastReport = {}

AddEventHandler('playerDropped', function()
    lastReport[source] = nil
end)

RegisterNetEvent('mri_Qgarage:server:addMileage', function(plate, meters)
    local src = source
    if GetResourceState('qbx_mechanicjob') == 'started' then return end
    meters = math.floor(tonumber(meters) or 0)
    if type(plate) ~= 'string' or meters < 1 then return end

    local now = os.time()
    local elapsed = now - (lastReport[src] or (now - 60))
    lastReport[src] = now
    meters = math.min(meters, math.max(elapsed, 1) * MAX_SPEED)

    MySQL.update('UPDATE player_vehicles SET drivingdistance = COALESCE(drivingdistance, 0) + ? WHERE plate = ? OR fakeplate = ?', { meters, plate, plate })
end)
