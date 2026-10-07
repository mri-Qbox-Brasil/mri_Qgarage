if not Config.UsePoliceImpound then return end

local VehicleShow = nil
local Deformation = require 'modules.lib.deformation'

PoliceImpound = {}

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

    local vehList = {}
    if vehicle and type(vehicle) == "table" then
        for k,v in pairs(vehicle) do
            vehList[#vehList+1] = {
                citizenid = v.citizenid,
                props = v.props,
                deformation = v.deformation,
                plate = v.plate,
                vehicle = v.vehicle,
                owner = v.owner,
                officer = v.officer,
                fine = v.fine,
                paid = v.paid,
                date = v.date
            }
        end
    end

    SetNuiFocus(true, true)
    SendNUIMessage({
        action = "openUI",
        tab = "police-impound",
        garage = garageLabel,
        data = vehList,
        isAdmin = false
    })
    
    LocalPlayer.state:set('currentImpoundGarage', garageLabel)
end

RegisterNUICallback('policeImpoundPreview', function(data, cb)
    if not data or not data.plate then return cb({}) end
    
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
        if data.props and next(data.props) then
            vehFunc.setVehicleProperties(VehicleShow, data.props)
        end
    end
    
    cb({})
end)

RegisterNUICallback('policeImpoundSendBill', function(data, cb)
    deletePreviewVehicle()
    TriggerServerEvent("mri_Qgarage:server:policeImpound.sendBill", data.citizenid, data.fine, data.plate)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    cb({})
end)

RegisterNUICallback('policeImpoundTakeOut', function(data, cb)
    deletePreviewVehicle()
    local checkkDate, day = lib.callback.await("mri_Qgarage:cb_server:policeImpound.cekDate", false, data.date)

    local continue, takeout = false, false

    if not checkkDate then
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

        if alert == "confirm" then
            continue = true takeout = true
        else
            continue = true
        end
    else
        continue = true takeout = true
    end

    while not continue do
        Wait(1000)
    end

    if takeout then
        local spawnData = {
            props = data.props,
            coords = vec4(GetEntityCoords(cache.ped), GetEntityHeading(cache.ped)),
            plate = data.plate,
            deformation = data.deformation
        }
        spawnvehicle(spawnData)
        SetNuiFocus(false, false)
        SendNUIMessage({ action = "closeUI" })
    end
    
    cb({})
end)

RegisterNUICallback('closeUI', function(data, cb)
    deletePreviewVehicle()
    cb({})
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
    local vehprop = vehFunc.getVehicleProperties(vehicle)
    local plate = utils.string.trim(vehprop.plate)
    local vehdata = vehFunc.getVehicleInfoByPlate(plate)
    local garageList = checkAvailableGarage()

    if not vehdata then return
        utils.notify(locale('notify.error.npc_vehicle'), 'error')
    end

    if #garageList < 1 then return
        utils.notify(locale('no_available_policeimpound_location'), 'error', 12000)
    end

    local vehName = vehdata.vehicle_name or fw.getVehicleName(vehdata.vehicle)
    local customvehName = CNV[plate] and CNV[plate].name
    local vehlabel = customvehName or vehName

    local owner = vehdata.owner
    local ownerName = owner.name
    local ownerCitizenid = owner.citizenid
    local officerName = fw.getName()

    local input = lib.inputDialog(("%s [%s]"):format(vehlabel, plate:upper()), {
        { type = 'input', label = locale('input.police_impound.veh_owner'), placeholder = ownerName:upper(), disabled = true },
        { type = 'number', label = locale('input.police_impound.fine'), required = true, default = 10000, min = 1, max = 1000000 },
        { type = 'select', label = locale('input.police_impound.confiscate_garage_loc'), options = garageList, default = garageList[1] },
        { type = 'date', label = locale('input.police_impound.confiscate_until'), icon = {'far', 'calendar'}, default = true, format = "DD/MM/YYYY" }
    })

    if input then
        local sendToServer = {
            citizenid = ownerCitizenid,
            owner = ownerName,
            officer = officerName,
            fine = input[2],
            garage = input[3],
            prop = vehprop,
            plate = plate,
            vehicle = vehlabel,
            date =  math.floor(input[4] / 1000),
            deformation = Deformation.get(vehicle)
        }

        if lib.progressBar({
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
        then
            sendToServer.netId = NetworkGetNetworkIdFromEntity(vehicle)
            lib.callback('mri_Qgarage:cb_server:policeImpound.impoundveh', false, function ( success )
                if not success then return utils.notify(locale('notify.error.not_veh_exist'), 'error') end
                utils.notify(locale('notify.success.confiscate_vehicle', ownerName, input[3]), "success")
            end, sendToServer)

            ClearPedTasks(cache.ped)
        else
            ClearPedTasks(cache.ped)
        end
    end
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
                -- bones = bones,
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

--- Client Callback
lib.callback.register("mri_Qgarage:cb_client:sendFine", function ( fine )
    local paid, continue = false, false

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

    if alert == "confirm" then
        utils.createMenu({
            id = 'mri_Qgarage:policeImpound.payoptions',
            title = locale('context.insurance.pay_methode_header'):upper(),
            onExit = function ()
                continue = true
            end,
            options = {
                {
                    title = locale('context.insurance.pay_methode_cash_title'):upper(),
                    icon = 'dollar-sign',
                    iconAnimation = Config.IconAnimation,
                    description = locale('context.insurance.pay_methode_cash_title_desc'),
                    onSelect = function ()

                        if fw.getMoney('cash') < fine then
                            continue = true
                            utils.notify(locale('notify.error.not_enough_cash'), 'error')
                            return
                        end

                        local success = lib.callback.await('mri_Qgarage:cb_server:removeMoney', false, 'cash', fine)

                        if success then
                            paid = true
                            continue = true
                            utils.notify(locale('garage.success_pay_impound'), "success")
                        else
                            continue = true
                        end
                    end
                },
                {
                    title = locale('context.insurance.pay_methode_bank_title'):upper(),
                    icon = 'fab fa-cc-mastercard',
                    iconAnimation = Config.IconAnimation,
                    description = locale('context.insurance.pay_methode_bank_title_desc'),
                    onSelect = function ()
                        if fw.getMoney('bank') < fine then
                            continue = true
                            utils.notify(locale('notify.error.not_enough_bank'), 'error')
                            return
                        end

                        local success = lib.callback.await('mri_Qgarage:cb_server:removeMoney', false, 'bank', fine)

                        if success then
                            paid = true
                            continue = true
                            utils.notify(locale('garage.success_pay_impound'), "success")
                        else
                            continue = true
                        end
                    end
                }
            },
        })
    else
        continue = true
    end

    while not continue do
        Wait(1000)
    end

    return paid
end)

CreateThread(function()
    local Location = Config.PoliceImpound.location
    local Target = Config.PoliceImpound.Target
    if Config.UsePoliceImpound and next(Location) then

        setUpTarget()

        for k, v in pairs(Location) do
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
                    if utils.JobCheck({ job = Target.groups}) then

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

                    end
                end,
                onExit = function ()
                    utils.drawtext('hide')

                    -- Must match the id created in onEnter ("open_garage_pi"); the old
                    -- code removed "open_garage"/"store_veh", so this item got stuck.
                    radFunc.remove("open_garage_pi")
                end
            })
        end
    end
end)

exports('openpoliceImpound', openpoliceImpound)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        if VehicleShow and DoesEntityExist(VehicleShow) then
            SetEntityAsMissionEntity(VehicleShow, true, true)
            DeleteVehicle(VehicleShow)
        end
    end
end)