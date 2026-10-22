--- Garage per-vehicle NUI actions: transfer / swap / rename / copy-key / locate.
--- The garage screen asks for the input itself and stays open; each callback answers
--- { ok, msg } so the screen can show the result. Locate closes the screen (GPS).
local Preview = require 'modules.garage.preview'
local destroyPreview = Preview.destroy

local function currentGarageName(data)
    local currentGarage = QG.currentGarage
    return (currentGarage and currentGarage.garage) or (data and data.garage)
end

RegisterNUICallback('vehicleAction_transfer', function(data, cb)
    if not (Config.TransferVehicle and Config.TransferVehicle.enable) then
        return cb({ ok = false, msg = locale('garage.transfer_disabled') })
    end
    local target = tonumber(data and data.targetSrc)
    if not data or not data.plate or not target then
        return cb({ ok = false, msg = locale('garage.veh_data_invalid') })
    end

    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:transferVehicle', false, {
        plate = data.plate,
        targetSrc = math.floor(target),
        garage = currentGarageName(data),
    })
    cb({ ok = ok == true, msg = msg or (ok and locale('garage.transfer_ok') or locale('garage.transfer_fail')) })
end)

--- Players near enough to receive the car
RegisterNUICallback('garageTransferTargets', function(_, cb)
    cb({ players = lib.callback.await('mri_Qgarage:cb_server:transferTargets', false) or {} })
end)

--- Public garages the car can be moved to (not impound / job / gang, not the current one)
RegisterNUICallback('garageSwapTargets', function(data, cb)
    local from = currentGarageName(data)
    local list = {}
    for name, g in pairs(GarageZone) do
        if name ~= from and not g.impound and not g.job and not g.gang then
            list[#list + 1] = name
        end
    end
    table.sort(list)
    cb({ garages = list })
end)

RegisterNUICallback('vehicleAction_swap', function(data, cb)
    if not (Config.SwapGarage and Config.SwapGarage.enable) then
        return cb({ ok = false, msg = locale('garage.swap_disabled') })
    end
    if not data or not data.plate or type(data.newgarage) ~= 'string' then
        return cb({ ok = false, msg = locale('garage.no_dest') })
    end

    local ok = lib.callback.await('mri_Qgarage:cb_server:swapGarage', false, {
        plate = data.plate,
        newgarage = data.newgarage,
        garage = currentGarageName(data),
    })
    -- with VehiclesInAllGarages the car stays listed here, only its garage changes
    cb({ ok = ok == true, msg = ok and locale('garage.swap_ok') or locale('garage.swap_fail'), remove = ok and not Config.VehiclesInAllGarages })
end)

RegisterNUICallback('vehicleAction_rename', function(data, cb)
    if not (Config.ChangeVehName and Config.ChangeVehName.enable) then
        return cb({ ok = false, msg = locale('garage.rename_disabled') })
    end
    if not data or not data.plate or type(data.name) ~= 'string' then
        return cb({ ok = false, msg = locale('garage.rename_fail') })
    end

    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:renameVehicle', false, data.plate, data.name)
    cb({ ok = ok == true, msg = ok and locale('garage.rename_ok') or (msg or locale('garage.rename_fail')) })
end)

RegisterNUICallback('vehicleAction_copyKey', function(data, cb)
    if not data or not data.plate then return cb({ ok = false, msg = locale('garage.veh_data_invalid') }) end

    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:copyKey', false, data.plate)
    if not ok then return cb({ ok = false, msg = msg or locale('garage.no_cash_wallet') }) end

    exports.mri_Qcarkeys:GiveKeyItem(data.plate)
    cb({ ok = true, msg = locale('garage.key_copied') })
end)

RegisterNUICallback('vehicleAction_sell', function(data, cb)
    if not data or not data.plate then return cb({ ok = false, msg = locale('garage.veh_data_invalid') }) end
    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:sellVehicle', false, data.plate)
    cb({ ok = ok == true, msg = msg })
end)

--- Members of the job online, for a boss giving a car of the owned fleet
RegisterNUICallback('fleetMembers', function(data, cb)
    cb({ members = lib.callback.await('mri_Qgarage:cb_server:fleetMembers', false, currentGarageName(data)) or {} })
end)

--- A boss gives a car of the owned fleet to a member, or back to everyone (no citizenid)
RegisterNUICallback('fleetAssign', function(data, cb)
    if type(data) ~= 'table' or not tonumber(data.unit) then return cb({ ok = false, msg = locale('garage.veh_data_invalid') }) end
    local citizenid = type(data.citizenid) == 'string' and data.citizenid or nil
    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:fleetAssign', false, currentGarageName(data), tonumber(data.unit), citizenid)
    if ok and QG.fleetUnits and QG.fleetUnits[tonumber(data.unit)] then
        QG.fleetUnits[tonumber(data.unit)].citizenid = citizenid
    end
    cb({
        ok = ok == true,
        msg = ok and locale(citizenid and 'fleet.given' or 'fleet.taken_back') or msg,
        mine = citizenid ~= nil and citizenid == fw.player.citizenid,
    })
end)

--- NUI: mark an on-street vehicle on the player's GPS.
RegisterNUICallback('locateVehicle', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' })
    destroyPreview()
    cb({})

    if not data or not data.plate then return end
    if vehFunc.trackVehicleByPlate(data.plate, data.garage or currentGarageName(data), true) then
        utils.notify(locale('garage.veh_marked'), 'success')
    else
        utils.notify(locale('garage.veh_locate_fail'), 'error')
    end
end)
