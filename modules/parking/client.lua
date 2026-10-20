--- Street parking, player side: a radial item while driving, the car created when someone comes near after a restart
local Deformation = require 'modules.lib.deformation'

QG.parking = {}

local RADIAL_ID <const> = 'park_vehicle'
local NEAR_RANGE <const> = 150.0
local points = {} ---@type table<string, CPoint>

local function addSpot(spot)
    if points[spot.plate] then points[spot.plate]:remove() end
    points[spot.plate] = lib.points.new({
        coords = vec3(spot.x, spot.y, spot.z),
        distance = NEAR_RANGE,
        onEnter = function() TriggerServerEvent('mri_Qgarage:server:nearParked', spot.plate) end,
    })
end

RegisterNetEvent('mri_Qgarage:client:parkedSpot', function(plate, spot)
    if spot then return addSpot(spot) end
    if points[plate] then points[plate]:remove() end
    points[plate] = nil
end)

function QG.parking.park()
    local vehicle = cache.vehicle
    if not vehicle or cache.seat ~= -1 then return end
    if GetEntitySpeed(vehicle) > 1.0 then return utils.notify(locale('parking.stop_first'), 'error') end

    local prop = lib.getVehicleProperties(vehicle)
    if prop then prop.keysIn = Entity(vehicle).state.keysIn == true end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:park', false, NetworkGetNetworkIdFromEntity(vehicle), {
        mods = prop,
        deformation = Deformation.get(vehicle),
        fuel = utils.getFuel(vehicle),
        engine = GetVehicleEngineHealth(vehicle),
        body = GetVehicleBodyHealth(vehicle),
    })
    if not ok then return utils.notify(err or locale('parking.failed'), 'error') end

    SetVehicleEngineOn(vehicle, false, false, true)
    TaskLeaveVehicle(cache.ped, vehicle, 0)
    utils.notify(locale('parking.parked'), 'success')
end

---@param enabled boolean? the new value inside the state bag handler, where GlobalState still has the old one
local function updateRadial(seat, enabled)
    if enabled == nil then enabled = GlobalState['mri_Qgarage:parking'] end
    if seat == -1 and enabled then
        radFunc.create({ id = RADIAL_ID, label = locale('parking.radial'), icon = 'square-parking', event = 'mri_Qgarage:radial:park' })
    else
        radFunc.remove(RADIAL_ID)
    end
end

-- the handler runs before cache.seat changes, so the vehicle is read on the next tick
lib.onCache('seat', function(seat)
    updateRadial(seat)
    if seat ~= -1 then return end
    SetTimeout(0, function()
        local vehicle = cache.vehicle
        if vehicle and cache.seat == -1 and Entity(vehicle).state.mriParked then
            TriggerServerEvent('mri_Qgarage:server:unpark', NetworkGetNetworkIdFromEntity(vehicle))
        end
    end)
end)

CreateThread(function()
    while not fw.playerLoaded do Wait(500) end
    for _, spot in ipairs(lib.callback.await('mri_Qgarage:cb_server:parkedSpots', false) or {}) do addSpot(spot) end
    updateRadial(cache.seat)
end)

AddStateBagChangeHandler('mri_Qgarage:parking', 'global', function(_, _, enabled)
    updateRadial(cache.seat, enabled == true)
end)
