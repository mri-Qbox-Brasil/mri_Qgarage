--- Mileage reported by the driver, capped by the time since the last report
--- The database keeps meters; the vehicle state `mileage` is in km, the unit mri_mechanic and mri_Qhud read
local MAX_SPEED <const> = 120 -- meters per second, faster than any land car
local lastReport, asked = {}, {}

AddEventHandler('playerDropped', function()
    lastReport[source], asked[source] = nil, nil
end)

local function savedMeters(plate)
    return MySQL.scalar.await('SELECT COALESCE(drivingdistance, 0) FROM player_vehicles WHERE plate = ? OR fakeplate = ? LIMIT 1', { plate, plate })
end

-- A car that did not leave a garage (dealership, admin) gets its state once per plate the driver sees;
-- the client's plate is used because a plate set on the client reaches the server a moment later
RegisterNetEvent('mri_Qgarage:server:mileageState', function(netId, plate)
    local src = source
    if type(plate) ~= 'string' or plate == '' or #plate > 8 then return end
    -- the client asks only when the plate changes, so more than 5 in 10 s is abuse
    local now, a = GetGameTimer(), asked[src]
    if not a or now - a.at > 10000 then a = { at = now, n = 0 }; asked[src] = a end
    a.n += 1
    if a.n > 5 then return end
    local entity = NetworkGetEntityFromNetworkId(tonumber(netId) or 0)
    if entity == 0 or not DoesEntityExist(entity) or Entity(entity).state.mileage ~= nil then return end
    local meters = tonumber(savedMeters(plate))
    if meters and DoesEntityExist(entity) then Entity(entity).state:set('mileage', meters / 1000, true) end
end)

RegisterNetEvent('mri_Qgarage:server:addMileage', function(plate, meters, netId)
    local src = source
    meters = math.floor(tonumber(meters) or 0)
    if type(plate) ~= 'string' or meters < 1 then return end

    local now = os.time()
    local elapsed = now - (lastReport[src] or (now - 60))
    lastReport[src] = now
    meters = math.min(meters, math.max(elapsed, 1) * MAX_SPEED)

    local changed = MySQL.update.await('UPDATE player_vehicles SET drivingdistance = COALESCE(drivingdistance, 0) + ? WHERE plate = ? OR fakeplate = ?', { meters, plate, plate })
    if not changed or changed < 1 then return end

    -- the state follows the saved value; a car without it reads the total once
    local entity = NetworkGetEntityFromNetworkId(tonumber(netId) or 0)
    if entity == 0 or not DoesEntityExist(entity) or utils.getPlate(entity) ~= plate then return end
    local state = Entity(entity).state
    local total = tonumber(state.mileage)
    total = total and total + meters / 1000 or (tonumber(savedMeters(plate)) or meters) / 1000
    state:set('mileage', total, true)
end)
