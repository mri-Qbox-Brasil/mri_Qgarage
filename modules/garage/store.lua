--- Garage store: validates ownership, then either runs the valet (NPC/interior
--- garages) or stores on the spot. Exported as storeVehicle.
local Deformation = require 'modules.lib.deformation'
local Valet = require 'modules.interior.valet'

local Scene = lib.loadJson('data.scene')
local Store = {}

local FOB_DICT <const> = 'anim@mp_player_intmenu@key_fob@'
local FOB_PROP <const> = `p_car_keys_01`
local STORE_YAW <const> = 40.0
local storing = false

--- Alpha fade of the stored car for this client; resolves when invisible
local function dissolve(vehicle, ms)
    local start = GetGameTimer()
    while DoesEntityExist(vehicle) do
        local t = math.min((GetGameTimer() - start) / ms, 1.0)
        SetEntityAlpha(vehicle, math.floor(255 * (1.0 - t)), false)
        if t >= 1.0 then break end
        Wait(0)
    end
end

--- Key fob click, lock chirp and a double blink, the same lock the player knows from mri_Qcarkeys
local function lockWithFob(vehicle)
    local ped = cache.ped
    lib.requestAnimDict(FOB_DICT)
    lib.requestModel(FOB_PROP)
    local prop = CreateObject(FOB_PROP, GetEntityCoords(ped), false, false, false)
    SetEntityCollision(prop, false, false)
    AttachEntityToEntity(prop, ped, GetPedBoneIndex(ped, 57005), 0.10, 0.02, 0.0, 48.10, 23.14, 24.14, true, true, false, true, 1, true)
    SetModelAsNoLongerNeeded(FOB_PROP)
    TaskPlayAnim(ped, FOB_DICT, 'fob_click', 3.0, 3.0, -1, 49, 0, false, false, false)
    Wait(350)
    TriggerServerEvent('InteractSound_SV:PlayWithinDistance', 5, 'lock', 0.3)
    for _ = 1, 2 do
        SetVehicleIndicatorLights(vehicle, 0, true)
        SetVehicleIndicatorLights(vehicle, 1, true)
        Wait(180)
        SetVehicleIndicatorLights(vehicle, 0, false)
        SetVehicleIndicatorLights(vehicle, 1, false)
        Wait(140)
    end
    SetTimeout(700, function()
        StopAnimTask(ped, FOB_DICT, 'fob_click', 2.0)
        if DoesEntityExist(prop) then DeleteEntity(prop) end
        RemoveAnimDict(FOB_DICT)
    end)
end

--- Store as a scene: the camera glides to the car, the player switches it off and steps out, walks
--- off a few steps, locks it with the fob and the car dissolves before the server removes it
---@param finalize fun(): boolean
---@param ejectPassengers fun()
local function storeScene(vehicle, finalize, ejectPassengers)
    local ped = cache.ped
    local busy = true
    storing = true
    utils.drawtextSuspend()
    CreateThread(function()
        while busy do
            DisableAllControlActions(0)
            Wait(0)
        end
    end)

    -- an error mid-scene must still give the camera and the controls back
    local ok, err = pcall(function()
        -- front 3/4 on the driver side (positive yaw turns to the car's left): the player stays in the shot
        utils.createPreviewCam(vehicle, { yaw = STORE_YAW, glideIn = Scene.storeGlideIn or 1100 })
        ejectPassengers()

        if GetVehiclePedIsIn(ped, false) == vehicle then
            SetVehicleEngineOn(vehicle, false, false, true)
            TaskLeaveVehicle(ped, vehicle, 0)
            local deadline = GetGameTimer() + 4000
            while IsPedInAnyVehicle(ped, false) and GetGameTimer() < deadline do Wait(0) end
            Wait(450) -- the door closes
        end

        -- a few steps away from the driver door, then face the car
        local min = GetModelDimensions(GetEntityModel(vehicle))
        local away = GetOffsetFromEntityInWorldCoords(vehicle, min.x - 1.8, 0.4, 0.0)
        TaskGoStraightToCoord(ped, away.x, away.y, away.z, 1.0, 2500, GetEntityHeading(vehicle) - 90.0, 0.4)
        Wait(1300)
        TaskTurnPedToFaceEntity(ped, vehicle, 700)
        Wait(600)

        lockWithFob(vehicle)
        dissolve(vehicle, Scene.storeFade or 700)
        if not finalize() and DoesEntityExist(vehicle) then ResetEntityAlpha(vehicle) end
    end)
    if not ok then
        lib.print.error(('store scene failed: %s'):format(err))
        if DoesEntityExist(vehicle) then ResetEntityAlpha(vehicle) end
    end

    utils.destroyPreviewCam(nil, false, Scene.camGlideOut or 900, true)
    busy = false
    storing = false
    utils.drawtextResume()
end

--- Store Vehicle To Garage
---@param data GarageVehicleData
local function storeVeh(data)
    if QG.placingVehicle or storing then return end
    local myCoords = GetEntityCoords(cache.ped)
    local vehicle = cache.vehicle or lib.getClosestVehicle(myCoords)

    local vehicleClass = GetVehicleClass(vehicle)
    local vehicleType = utils.getCategoryByClass(vehicleClass)

    if not vehicle then return
        utils.notify(locale('notify.error.not_veh_exist'), 'error')
    end

    if not lib.table.contains(data.type, vehicleType) then return
        utils.notify(locale('notify.info.invalid_veh_classs', data.garage))
    end

    if data.impound then return
        utils.notify(locale('garage.cant_store_impound'), 'error')
    end

    if not QG.interior.canUseGated(data.garage) then return
        utils.notify(locale('garage.need_interior'), 'error')
    end

    if not NetworkGetEntityIsNetworked(vehicle) then return
        utils.notify(locale('notify.error.not_owned'), 'error')
    end

    local prop = lib.getVehicleProperties(vehicle)
    -- Persist whether the key was left in the ignition (mri_Qcarkeys `keysIn` statebag)
    -- inside the saved props, so the car comes back the same way (spawn/interior restore).
    if prop then prop.keysIn = Entity(vehicle).state.keysIn == true end
    local plate = prop and utils.string.trim(prop.plate) or data.plate
    local netId = NetworkGetNetworkIdFromEntity(vehicle)

    -- owner, shared and service garage rules are checked on the server
    local canStore, reason = lib.callback.await('mri_Qgarage:cb_server:canStoreVehicle', false, netId, data.garage)
    if not canStore then return
        utils.notify(reason or locale('notify.error.not_owned'), 'error')
    end

    local vehicleData = {
        mods = prop,
        deformation = Deformation.get(vehicle),
        fuel = utils.getFuel(vehicle),
        engine = GetVehicleEngineHealth(vehicle),
        body = GetVehicleBodyHealth(vehicle),
    }

    -- The actual store: the server deletes the vehicle (works whoever owns it on the
    -- network) and persists the state. The valet calls this while the screen is faded
    -- out; the normal path calls it right after the player steps out.
    local function ejectPassengers()
        TriggerServerEvent('mri_Qgarage:server:ejectPassengers', netId, data.garage)
    end

    local function finalizeStore()
        local stored, err = lib.callback.await('mri_Qgarage:cb_server:storeVehicle', false, netId, data.garage, vehicleData)
        if not stored then
            utils.notify(err or locale('notify.error.not_owned'), 'error')
            return false
        end
        if GetResourceState('mri_Qcarkeys') == 'started' and Config.GiveKeys.onspawn then
            exports.mri_Qcarkeys:RemoveKeyItem(plate)
        end
        utils.notify(locale('notify.success.store_veh'), 'success')
        return true
    end

    -- NPC garage with interiors: the valet walks over, drives the car in (with a
    -- cinematic if an enter point is set) and stores it. Otherwise the player just
    -- steps out and it's stored on the spot.
    local gdata = GarageZone[data.garage]
    local usedValet = false
    if gdata and Config.Interior and Config.Interior.enable and type(gdata.interaction) == 'table'
        and type(gdata.interiors) == 'table' and #gdata.interiors > 0 then
        ejectPassengers()
        usedValet = Valet.store(vehicle, data.garage, finalizeStore)
    end
    if not usedValet and Scene.storeScene ~= false and not Config.DisableVehicleCamera then
        storeScene(vehicle, finalizeStore, ejectPassengers)
    elseif not usedValet then
        ejectPassengers()
        if cache.vehicle and cache.seat == -1 then
            TaskLeaveAnyVehicle(cache.ped, true, 0)
            Wait(1000)
        end
        finalizeStore()
    end
end
Store.storeVeh = storeVeh

--- Passenger side: the server asks this player to step out of a car being stored
RegisterNetEvent('mri_Qgarage:client:leaveVehicle', function(netId)
    local vehicle = NetworkDoesNetworkIdExist(netId) and NetToVeh(netId)
    if vehicle and vehicle ~= 0 and cache.vehicle == vehicle then TaskLeaveVehicle(cache.ped, vehicle, 0) end
end)

return Store
