--- Driven meters per plate in player_vehicles.drivingdistance

local TICK <const> = 2000
local SEND_EVERY <const> = 60000
local MAX_STEP <const> = 250.0 -- meters per tick, a longer jump is a teleport

-- the plate is read when sending: a car taken out gets its saved plate a moment after the player sits
local function send(vehicle, plate, meters)
    local exists = DoesEntityExist(vehicle)
    if exists then plate = utils.string.trim(GetVehicleNumberPlateText(vehicle)) end
    if meters >= 1 then
        TriggerServerEvent('mri_Qgarage:server:addMileage', plate, math.floor(meters), exists and VehToNet(vehicle) or 0)
    end
    return plate
end

-- a car without the state asks once per plate: the owner's plate may land after the player sits (admin spawn)
local function askState(vehicle, asked)
    if not DoesEntityExist(vehicle) or Entity(vehicle).state.mileage ~= nil then return asked end
    local plate = utils.string.trim(GetVehicleNumberPlateText(vehicle))
    if plate == asked then return asked end
    TriggerServerEvent('mri_Qgarage:server:mileageState', VehToNet(vehicle), plate)
    return plate
end

local function track(vehicle)
    CreateThread(function()
        local plate = utils.string.trim(GetVehicleNumberPlateText(vehicle))
        Wait(500)
        if not DoesEntityExist(vehicle) then return end
        local asked = askState(vehicle, nil)
        local last = GetEntityCoords(vehicle)
        local meters, lastSend = 0.0, GetGameTimer()
        while cache.vehicle == vehicle and cache.seat == -1 and DoesEntityExist(vehicle) do
            Wait(TICK)
            if not DoesEntityExist(vehicle) then break end
            asked = askState(vehicle, asked)
            local pos = GetEntityCoords(vehicle)
            local step = #(pos - last)
            if step <= MAX_STEP then
                meters += step
                -- live km for the driver only; the server sets the saved total on each report
                local state = Entity(vehicle).state
                if type(state.mileage) == 'number' then state:set('mileage', state.mileage + step / 1000, false) end
            end
            last = pos
            if GetGameTimer() - lastSend >= SEND_EVERY then
                plate = send(vehicle, plate, meters)
                meters, lastSend = 0.0, GetGameTimer()
            end
        end
        send(vehicle, plate, meters)
    end)
end

-- the seat handler runs before cache.seat changes, so the loop starts on the next tick with the new value
lib.onCache('seat', function(seat)
    if seat ~= -1 then return end
    SetTimeout(0, function()
        if cache.vehicle and cache.seat == -1 then track(cache.vehicle) end
    end)
end)
