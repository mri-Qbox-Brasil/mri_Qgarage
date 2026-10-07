--- Garage spawn / take-out flow: spawns a stored vehicle into the world and
--- handles the take-out and pay-impound NUI actions.
local Deformation = require 'modules.lib.deformation'
local vehCache = require 'modules.lib.veh_cache'
local Preview = require 'modules.garage.preview'
local Ghost = require 'modules.lib.ghost'
local destroyPreview = Preview.destroy

local Spawn = {}
local isSpawning = false
local TAKEOUT_DISTANCE <const> = 15.0

--- Spawn Vehicle
---@param data GarageVehicleData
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
    LocalPlayer.state:set('garageBusy', true)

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
        info = info or {}

        -- plate, engine and body come in the server props; fuel scripts keep their own state
        SetVehicleOnGroundProperly(vehEntity)
        utils.setFuel(vehEntity, info.fuel or data.fuel or 100)

        local deformation = info.deformation or data.deformation
        if deformation then
            Deformation.set(vehEntity, deformation)
        end

        Entity(vehEntity).state:set('vehlabel', info.vehicle_name or data.vehicle_name)

        -- Restore the "key in the ignition" state saved on store (mri_Qcarkeys keysIn).
        if info.keysIn ~= nil then
            Entity(vehEntity).state:set('keysIn', info.keysIn == true, true)
        end

        local plate = info.plate or data.plate or GetVehicleNumberPlateText(vehEntity)
        plate = utils.string.trim(plate)

        -- give keys once: mri_Qcarkeys also hooks vehiclekeys:client:SetOwner
        if not data.plate then
            TriggerEvent("vehiclekeys:client:SetOwner", plate)
        elseif GetResourceState('mri_Qcarkeys') == 'started' then
            -- stored with the key in the ignition: the key comes back inside the car, not in the pocket
            if Config.GiveKeys.onspawn and info.keysIn ~= true and not exports.mri_Qcarkeys:HavePermanentKey(plate) then
                exports.mri_Qcarkeys:GiveKeyItem(plate)
            end
        elseif Config.GiveKeys.tempkeys then
            TriggerEvent("vehiclekeys:client:SetOwner", plate)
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
    LocalPlayer.state:set('garageBusy', false)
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

--- Walk-in take out, all under the showroom camera: the character gets into the preview car (local,
--- the scene), then the server creates the real car on that spot with the player warped in (the
--- requester owns it at once, the fast path on a full server) and the preview gives way to it
---@return boolean handled
local function takeOutWalkIn(data, depot)
    local spot = Preview.spot()
    if not spot or not Preview.board() then return false end

    local ped = cache.ped
    local currentGarage = LocalPlayer.state.currentGarage
    -- mri_Qcarkeys checks the key when the player sits: the key must be there before the swap,
    -- and the spawn below skips its own GiveKeyItem once the key exists (no duplicate).
    -- A car stored with the key in the ignition brings it back inside (keysIn in the saved props)
    local saved = vehCache:get(data.plate)
    local keyInside = saved and saved.mods and saved.mods.keysIn == true
    if GetResourceState('mri_Qcarkeys') == 'started' and Config.GiveKeys.onspawn and not keyInside
        and not exports.mri_Qcarkeys:HavePermanentKey(data.plate) then
        exports.mri_Qcarkeys:GiveKeyItem(data.plate)
        local deadline = GetGameTimer() + 1500
        while not exports.mri_Qcarkeys:HavePermanentKey(data.plate) and GetGameTimer() < deadline do Wait(50) end
    end
    local stopWatch = Preview.watchSwap(data.plate)
    local veh = spawnvehicle({
        model = data.model,
        plate = data.plate,
        engine = data.engine,
        fuel = data.fuel,
        body = data.body,
        coords = spot,
        garage = (currentGarage and currentGarage.garage) or data.garage,
        vehicle_name = data.vehicle_name or data.model,
        deformation = data.deformation,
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

RegisterNUICallback('takeOutVehicle', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' }) -- tell the web panel to hide (not just drop focus)
    LocalPlayer.state:set('garageBusy', false)
    -- answer the NUI now: picking the spot waits on the player
    cb({})

    if not data or not data.plate then
        destroyPreview()
        return utils.notify(locale('garage.veh_data_invalid'), 'error')
    end

    if Config.TakeoutMode == 'walk' and takeOutWalkIn(data, false) then return end
    destroyPreview()

    local coords = pickTakeoutCoords(data.model, data.plate)
    if not coords then return end

    local currentGarage = LocalPlayer.state.currentGarage
    spawnvehicle({
        model = data.model,
        plate = data.plate,
        engine = data.engine,
        fuel = data.fuel,
        body = data.body,
        coords = coords,
        garage = currentGarage and currentGarage.garage or data.garage,
        vehicle_name = data.vehicle_name or data.model,
        deformation = data.deformation
    })
    vehCache:clear()
end)

RegisterNUICallback('vehicleAction_payImpound', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' }) -- tell the web panel to hide (not just drop focus)
    cb({})

    -- the garage screen already confirmed the fee with the player
    if not data or not data.plate then return destroyPreview() end
    if Config.TakeoutMode == 'walk' and takeOutWalkIn(data, true) then return end
    destroyPreview()

    local coords = pickTakeoutCoords(data.model, data.plate)
    if not coords then return end

    local currentGarage = LocalPlayer.state.currentGarage
    spawnvehicle({
        model = data.model,
        plate = data.plate,
        engine = data.engine,
        fuel = data.fuel,
        body = data.body,
        coords = coords,
        garage = (currentGarage and currentGarage.garage) or data.garage,
        vehicle_name = data.vehicle_name or data.model,
        deformation = data.deformation,
    }, true)
end)

return Spawn
