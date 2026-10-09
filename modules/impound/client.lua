if not Config.UsePoliceImpound then return end

local VehicleShow = nil
local Deformation = require 'modules.lib.deformation'

local function deletePreviewVehicle ()
    if VehicleShow and DoesEntityExist(VehicleShow) then
        SetEntityAsMissionEntity(VehicleShow, true, true)
        DeleteVehicle(VehicleShow)
    end
end

---@param data GarageVehicleData
local function spawnvehicle ( data )
    -- the server checks the officer, spawns from the database and clears the impound state
    local vehEntity, info = utils.takeOutVehicle({ plate = data.plate, coords = data.coords, police = true, warp = Config.SpawnInVehicle })
    if not vehEntity then return end
    SetVehicleOnGroundProperly(vehEntity)
    utils.setFuel(vehEntity, info.fuel or 100)
    local deformation = info.deformation or data.deformation
    if deformation then Deformation.set(vehEntity, deformation) end
    TriggerEvent("vehiclekeys:client:SetOwner", utils.string.trim(info.plate or data.plate))
end

---@param garage table
local function openpoliceImpound ( garage )
    local garageLabel = garage.label

    local vehicle = lib.callback.await("mri_Qgarage:cb_server:policeImpound.getVehicle", false, garageLabel)

    SetNuiFocus(true, true)
    SendNUIMessage({
        action = "openUI",
        tab = "police-impound",
        garage = garageLabel,
        data = type(vehicle) == 'table' and vehicle or {},
        isAdmin = false
    })
end

RegisterNUICallback('policeImpoundPreview', function(data, cb)
    if not data or not data.plate or type(data.props) ~= 'table' then return cb({}) end

    local coords = vec(GetOffsetFromEntityInWorldCoords(cache.ped, 0.0, 2.0, 0.5), GetEntityHeading(cache.ped)+90)

    deletePreviewVehicle()

    local vehInArea = lib.getClosestVehicle(coords.xyz)
    if DoesEntityExist(vehInArea) then
        utils.notify(locale('notify.error.no_parking_spot'), 'error')
        return cb({})
    end

    -- local preview only, a networked server car just to look at it is wasted
    VehicleShow = utils.createPreviewVeh(data.props.model, coords)
    if VehicleShow then
        FreezeEntityPosition(VehicleShow, true)
        SetVehicleDoorsLocked(VehicleShow, 2)
        if next(data.props) then
            lib.setVehicleProperties(VehicleShow, data.props)
        end
    end

    cb({})
end)

RegisterNUICallback('policeImpoundSendBill', function(data, cb)
    deletePreviewVehicle()
    if data and type(data.plate) == 'string' then
        TriggerServerEvent("mri_Qgarage:server:policeImpound.sendBill", data.plate)
    end
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    cb({})
end)

RegisterNUICallback('policeImpoundTakeOut', function(data, cb)
    deletePreviewVehicle()
    cb({})
    if not data or type(data.plate) ~= 'string' then return end

    local released, day = lib.callback.await("mri_Qgarage:cb_server:policeImpound.cekDate", false, data.plate)
    if not released then
        local alert = lib.alertDialog({
            header = locale('garage.early_release_title'),
            content = locale('garage.early_release_content', day),
            centered = true,
            cancel = true,
            labels = {
                confirm = locale('garage.release_veh'),
                cancel = locale('garage.keep_impound')
            }
        })
        if alert ~= "confirm" then return end
    end

    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    spawnvehicle({
        coords = vec4(GetEntityCoords(cache.ped), GetEntityHeading(cache.ped)),
        plate = data.plate,
        deformation = data.deformation
    })
end)

local function checkAvailableGarage ()
    local AvailableGarage = {}

    for k,v in pairs(Config.PoliceImpound.location) do
        AvailableGarage[#AvailableGarage+1] = {
            value = v.label
        }
    end

    return AvailableGarage
end

local function impoundVehicle (vehicle)
    local garageList = checkAvailableGarage()
    if #garageList < 1 then return
        utils.notify(locale('notify.error.no_available_policeimpound_location'), 'error', 12000)
    end

    local netId = NetworkGetNetworkIdFromEntity(vehicle)
    local info, err = lib.callback.await('mri_Qgarage:cb_server:policeImpound.lookup', false, netId)
    if not info then return utils.notify(err or locale('notify.error.not_veh_exist'), 'error') end

    local input = lib.inputDialog(("%s [%s]"):format(info.label, info.plate:upper()), {
        { type = 'input', label = locale('input.police_impound.veh_owner'), placeholder = info.owner:upper(), disabled = true },
        { type = 'number', label = locale('input.police_impound.veh_fine'), required = true, default = 10000, min = 1, max = Config.PoliceImpound.maxFine or 1000000 },
        { type = 'select', label = locale('input.police_impound.confiscate_garage_loc'), options = garageList, default = garageList[1] },
        { type = 'date', label = locale('input.police_impound.confiscate_until'), icon = {'far', 'calendar'}, default = true, format = "DD/MM/YYYY" }
    })
    if not input then return end

    local done = lib.progressBar({
        duration = 5000,
        label = locale('progressbar.confiscate_vehicle'),
        useWhileDead = false,
        canCancel = true,
        disable = {
            move = true,
            car = true,
            combat = true,
            mouse = false,
        },
        anim = {
            dict = 'missheistdockssetup1clipboard@base',
            clip = 'base',
            flags = 1
        },
        prop = {
            {
                model = 'prop_notepad_01',
                bone = 18905,
                pos = { x = 0.1, y = 0.02, z = 0.05 },
                rot = { x = 10.0, y = 0.0, z = 0.0 },
            },
            {
                model = 'prop_pencil_01',
                bone = 58866,
                pos = { x = 0.11, y = -0.02, z = 0.001 },
                rot = { x = -120.0, y = 0.0, z = 0.0 },
            },
        },
    })
    ClearPedTasks(cache.ped)
    if not done then return end

    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:policeImpound.impoundveh', false, {
        netId = netId,
        fine = input[2],
        garage = input[3],
        date = math.floor(input[4] / 1000),
        deformation = Deformation.get(vehicle),
    })
    utils.notify(msg or locale('notify.error.not_veh_exist'), ok and 'success' or 'error')
end

local function setUpTarget ( )
    local bones = {
        'door_dside_f',
        'seat_dside_f',
        'door_pside_f',
        'seat_pside_f',
        'door_dside_r',
        'seat_dside_r',
        'door_pside_r',
        'seat_pside_r',
        'bonnet',
        'boot'
    }

    local TargetData = Config.PoliceImpound.Target
    local TargetLable = locale('target.confiscate_veh')

    if Config.Target == "ox" then
        exports.ox_target:addGlobalVehicle({
            {
                label = TargetLable,
                icon = 'fas fa-car',
                groups = TargetData.groups,
                onSelect = function (data)
                    impoundVehicle(data.entity)
                end,
                distance = 2.5
            }
        })
    elseif Config.Target == "qb" then
        exports['qb-target']:AddTargetBone(bones, {
            options = {
                [TargetLable] = {
                    icon = 'fas fa-car',
                    label = TargetLable,
                    action = function(veh)
                        impoundVehicle(veh)
                    end,
                    job = TargetData.groups,
                    distance = 1.5
                }
            }
        })
    end
end

--- The owner picks how to pay the fine; the server charges it
lib.callback.register("mri_Qgarage:cb_client:sendFine", function ( fine )
    local alert = lib.alertDialog({
        header = locale('input.police_impound.fine_header', fw.getName()),
        content = locale('input.police_impound.fine_content', lib.math.groupdigits(fine, '.')),
        centered = true,
        cancel = true,
        labels = {
            confirm = locale('input.police_impound.fine_pay'),
            cancel = locale('input.police_impound.fine_ignore')
        }
    })
    if alert ~= "confirm" then return false end

    local method = promise.new()
    local function pick(value) return function() method:resolve(value) end end
    utils.createMenu({
        id = 'mri_Qgarage:policeImpound.payoptions',
        title = locale('context.insurance.pay_methode_header'):upper(),
        onExit = pick(false),
        options = {
            {
                title = locale('context.insurance.pay_methode_cash_title'):upper(),
                icon = 'dollar-sign',
                iconAnimation = Config.IconAnimation,
                description = locale('context.insurance.pay_methode_cash_desc'),
                onSelect = pick('cash')
            },
            {
                title = locale('context.insurance.pay_methode_bank_title'):upper(),
                icon = 'fab fa-cc-mastercard',
                iconAnimation = Config.IconAnimation,
                description = locale('context.insurance.pay_methode_bank_desc'),
                onSelect = pick('bank')
            }
        },
    })
    return Citizen.Await(method)
end)

CreateThread(function()
    local Location = Config.PoliceImpound.location
    local Target = Config.PoliceImpound.Target
    if not next(Location) then return end

    setUpTarget()

    for _, v in pairs(Location) do
        if v.blip and v.blip.enable then
            local coords = v.zones.points[1]
            local piBlip = AddBlipForCoord(coords.x, coords.y, coords.z)
            SetBlipSprite(piBlip, v.blip.sprite or 473)
            SetBlipScale(piBlip, 0.7)
            SetBlipColour(piBlip, v.blip.colour or 40)
            SetBlipDisplay(piBlip, 4)
            SetBlipAsShortRange(piBlip, true)
            BeginTextCommandSetBlipName("STRING")
            AddTextComponentString(v.label)
            EndTextCommandSetBlipName(piBlip)
        end

        lib.zones.poly({
            points  = v.zones.points,
            thickness = v.zones.thickness,
            onEnter = function ()
                if not utils.JobCheck({ job = Target.groups }) then return end
                utils.drawtext('show', v.label:upper(), 'warehouse')
                radFunc.create({
                    id = "open_garage_pi",
                    label = locale("garage.open"),
                    icon = "warehouse",
                    event = "mri_Qgarage:radial:open_policeimpound",
                    args = {
                        label = v.label,
                    }
                })
            end,
            onExit = function ()
                utils.drawtext('hide')
                radFunc.remove("open_garage_pi")
            end
        })
    end
end)

QG.impound = { open = openpoliceImpound, closePreview = deletePreviewVehicle }
exports('openpoliceImpound', openpoliceImpound)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        deletePreviewVehicle()
    end
end)
