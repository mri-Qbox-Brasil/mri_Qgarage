--- Driven meters per plate in player_vehicles.drivingdistance; qbx_mechanicjob already counts them when started

local TICK <const> = 2000
local SEND_EVERY <const> = 60000
local MAX_STEP <const> = 250.0 -- meters per tick, a longer jump is a teleport

local function send(plate, meters)
    if meters >= 1 then TriggerServerEvent('mri_Qgarage:server:addMileage', plate, math.floor(meters)) end
end

local function track(vehicle)
    CreateThread(function()
        local plate = utils.string.trim(GetVehicleNumberPlateText(vehicle))
        local last = GetEntityCoords(vehicle)
        local meters, lastSend = 0.0, GetGameTimer()
        while cache.vehicle == vehicle and cache.seat == -1 and DoesEntityExist(vehicle) do
            Wait(TICK)
            if not DoesEntityExist(vehicle) then break end
            local pos = GetEntityCoords(vehicle)
            local step = #(pos - last)
            if step <= MAX_STEP then meters += step end
            last = pos
            if GetGameTimer() - lastSend >= SEND_EVERY then
                send(plate, meters)
                meters, lastSend = 0.0, GetGameTimer()
            end
        end
        send(plate, meters)
    end)
end

-- the seat handler runs before cache.seat changes, so the loop starts on the next tick with the new value
lib.onCache('seat', function(seat)
    if seat ~= -1 or GetResourceState('qbx_mechanicjob') == 'started' then return end
    SetTimeout(0, function()
        if cache.vehicle and cache.seat == -1 then track(cache.vehicle) end
    end)
end)
