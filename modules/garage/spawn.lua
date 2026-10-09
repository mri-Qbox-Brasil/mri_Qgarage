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
---@param data {model: string, plate: string?, coords: vector4, garage: string?}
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
        local vehEntity, info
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
            vehEntity = utils.createPlyVeh(data.model, data.coords, data.garage)
        end
        if not vehEntity then return end
        spawned = vehEntity
        if onArrive then onArrive(vehEntity) end

        if data.plate then
            utils.handVehicle(vehEntity, info)
        else
            SetVehicleOnGroundProperly(vehEntity)
            utils.setFuel(vehEntity, 100)
            TriggerEvent("vehiclekeys:client:SetOwner", utils.getPlate(vehEntity))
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
local function pickTakeoutCoords(model, plate)
    local coords = Ghost.placeVehicle({ model = model, props = plate and (vehCache:get(plate) or {}).mods, maxDistance = TAKEOUT_DISTANCE })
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
    -- A car stored with the key in the ignition brings it back inside (keysIn in the saved props)
    local saved = vehCache:get(data.plate)
    utils.giveKeys(data.plate, saved and saved.mods and saved.mods.keysIn == true, 1500)

    local stopWatch = Preview.watchSwap(data.plate)
    local veh = spawnvehicle({
        model = data.model,
        plate = data.plate,
        coords = spot,
        garage = currentGarageName(data),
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
    if not data or not data.plate then
        destroyPreview()
        return utils.notify(locale('garage.veh_data_invalid'), 'error')
    end

    if Config.TakeoutMode == 'walk' and takeOutWalkIn(data, depot) then return end
    destroyPreview()

    local coords = pickTakeoutCoords(data.model, data.plate)
    if coords then
        spawnvehicle({ model = data.model, plate = data.plate, coords = coords, garage = currentGarageName(data) }, depot)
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
