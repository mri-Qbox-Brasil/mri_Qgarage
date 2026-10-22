--- Garage spawn / take-out flow: spawns a stored vehicle into the world and
--- handles the take-out and pay-impound NUI actions.
local vehCache = require 'modules.lib.veh_cache'
local Preview = require 'modules.garage.preview'
local Ghost = require 'modules.lib.ghost'
local destroyPreview = Preview.destroy

local Spawn = {}
local isSpawning = false
local TAKEOUT_DISTANCE <const> = 15.0

--- Spawn Vehicle
---@param data {model: string, plate: string?, coords: vector4, garage: string?, look: table?, unit: integer?}
---@param depot boolean? out of the garage and gone: pays the impound fee (charged only if the spawn works)
---@param walkIn boolean? scene take out: the server warps the player in, no parking progress bar
---@param onArrive fun(veh: number)? runs the moment the real car reaches this client
---@return number? vehicle
local function spawnvehicle(data, depot, walkIn, onArrive)
    if isSpawning then
        utils.notify(locale('garage.wait_spawning'), 'error')
        return
    end

    isSpawning = true
    QG.garageBusy = true

    local spawned
    local success, errorMsg = pcall(function()
        local vehEntity, info, fleetPlate, fleetPerf
        if data.plate then
            vehEntity, info = utils.takeOutVehicle({
                plate = data.plate,
                garage = data.garage,
                coords = data.coords,
                depot = depot,
                vehClass = depot and GetVehicleClassFromName(data.model) or nil,
                warp = walkIn or Config.SpawnInVehicle,
            })
        else
            vehEntity, fleetPlate, fleetPerf = utils.createPlyVeh(data.model, data.coords, data.garage, walkIn or Config.SpawnInVehicle, data.look, data.unit)
        end
        if not vehEntity then return end
        spawned = vehEntity
        if onArrive then onArrive(vehEntity) end

        if data.plate then
            utils.handVehicle(vehEntity, info)
        else
            -- fleet car: the server already gave the key, announced again once the fleet plate lands
            -- a car of an owned fleet comes back with the fuel and dents it was stored with
            local unit = data.unit and QG.fleetUnits and QG.fleetUnits[data.unit]
            SetVehicleOnGroundProperly(vehEntity)
            utils.setFuel(vehEntity, unit and tonumber(unit.fuel) or 100)
            if unit and unit.deformation then (require 'modules.lib.deformation').set(vehEntity, unit.deformation) end
            utils.syncFleetKeys(vehEntity, fleetPlate, fleetPerf)
        end

        if walkIn then return end
        lib.progressCircle({
            duration = 3000,
            position = 'bottom',
            label = locale('garage.parking'),
            useWhileDead = false,
            canCancel = false,
            disable = {
                move = false,
                car = false,
                combat = true,
                sprint = true,
            }
        })
    end)

    isSpawning = false
    QG.garageBusy = false
    if not success then
        utils.notify(locale('garage.spawn_error', errorMsg or locale('garage.unknown')), 'error')
    end
    return spawned
end
Spawn.spawnvehicle = spawnvehicle

--- Player picks the spot with a ghost of the car (green when free, red when blocked)
---@param model string
---@param plate string? to show the ghost with the car's own paint
---@return vector4?
---@param props table? a fleet car's look
local function pickTakeoutCoords(model, plate, props)
    local coords = Ghost.placeVehicle({ model = model, props = props or plate and (vehCache:get(plate) or {}).mods, maxDistance = TAKEOUT_DISTANCE })
    if not coords then utils.notify(locale('garage.takeout_cancelled'), 'inform') end
    return coords
end

local function currentGarageName(data)
    return (QG.currentGarage and QG.currentGarage.garage) or data.garage
end

--- Walk-in take out, all under the showroom camera: the character gets into the preview car (local,
--- the scene), then the server creates the real car on that spot with the player warped in (the
--- requester owns it at once, the fast path on a full server) and the preview gives way to it
---@return boolean handled
local function takeOutWalkIn(data, depot)
    local spot = Preview.spot()
    if not spot or not Preview.board() then return false end

    local ped = cache.ped
    -- mri_Qcarkeys checks the key when the player sits: the key must be there before the swap.
    -- A car stored with the key in the ignition brings it back inside (keysIn in the saved props);
    -- a fleet car gets its key from the server before it is created
    if data.plate then
        local saved = vehCache:get(data.plate)
        utils.giveKeys(data.plate, saved and saved.mods and saved.mods.keysIn == true, 1500)
    end

    local stopWatch = Preview.watchSwap(data.plate)
    local veh = spawnvehicle({
        model = data.model,
        plate = data.plate,
        coords = spot,
        garage = currentGarageName(data),
        look = data.look,
        unit = data.unit,
    }, depot, true, function(v) Preview.swapTo(v, data.plate) end)
    stopWatch()

    if veh then
        -- the server warp moves the player from the preview to the real car
        local deadline = GetGameTimer() + 5000 -- the swap may wait up to 3 s for the plate
        while GetVehiclePedIsIn(ped, false) ~= veh and GetGameTimer() < deadline do Wait(0) end
        if GetVehiclePedIsIn(ped, false) ~= veh then TaskWarpPedIntoVehicle(ped, veh, -1) end
    else
        TaskLeaveVehicle(ped, GetVehiclePedIsIn(ped, false), 16)
    end
    destroyPreview(veh ~= nil)
    vehCache:clear()
    return true
end

--- Take out or pay the impound: walk into the preview car, or place a ghost of it
---@param depot boolean
local function takeOut(data, depot)
    -- a stored car comes by its plate, a fleet car of a job garage by its model; everything else is the same path
    local fleet = type(data) == 'table' and data.fleet == true and type(data.model) == 'string'
    if not data or (not fleet and not data.plate) then
        destroyPreview()
        return utils.notify(locale('garage.veh_data_invalid'), 'error')
    end
    if fleet then data.plate = nil end
    if type(data.look) ~= 'table' then data.look = nil end
    -- a garage with spots hands cars out only on them (the screen already greys the button out)
    if Preview.spotsFull() then
        destroyPreview()
        return utils.notify(locale('garage.spots_full'), 'error')
    end

    local mode = Config.TakeoutMode
    local fleetMode = Config.FleetTakeoutMode
    if fleet and (fleetMode == 'walk' or fleetMode == 'ghost') then mode = fleetMode end
    if mode == 'walk' and takeOutWalkIn(data, depot) then return end
    -- the garage's spot the preview stood on: the car comes out there, the ghost is for garages without spots
    local spot = Preview.onGarageSpot() and Preview.spot()
    destroyPreview()

    local coords = spot or pickTakeoutCoords(data.model, data.plate, fleet and Preview.fleetProps(currentGarageName(data), data.model, data.look, data.unit) or nil)
    if coords then
        spawnvehicle({ model = data.model, plate = data.plate, coords = coords, garage = currentGarageName(data), look = data.look, unit = data.unit }, depot)
    end
    vehCache:clear()
end

RegisterNUICallback('takeOutVehicle', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' })
    QG.garageBusy = false
    -- answer the NUI now: picking the spot waits on the player
    cb({})
    takeOut(data, false)
end)

--- The garage screen already confirmed the fee with the player
RegisterNUICallback('vehicleAction_payImpound', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' })
    cb({})
    takeOut(data, true)
end)

return Spawn
