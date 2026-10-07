--- Garage menu: builds the vehicle list and opens the NUI, plus the i18n and
--- live-name-sync glue. openMenu is exported by client.lua.
local Menu = {}
local Scene = lib.loadJson('data.scene')
local Preview = require 'modules.garage.preview'

--- Open Garage
---@param data GarageVehicleData
local function openMenu(data)
    if LocalPlayer.state.garageBusy or QG.placingVehicle then return end
    if not data then return end

    -- Walk-in interior: if this garage has an interior assigned, enter the
    -- instanced interior instead of opening the NUI list. Impound/service
    -- (admin test-vehicle) garages keep the normal menu.
    if Config.Interior and Config.Interior.enable and data.garage
        and not data.impound and not data.vehicles then
        local gdata = GarageZone[data.garage]
        if gdata and type(gdata.interiors) == 'table' and #gdata.interiors > 0 then
            -- owns interior -> walk in; not owned/declined -> fall through to NUI
            if exports.mri_Qgarage:handleGarageInterior(data.garage) then
                return
            end
            -- Gated garage (requireInterior): with no interior owned/bought, don't
            -- open the normal menu — the interior IS the way in.
            if gdata.requireInterior then
                utils.notify(locale('garage.need_interior'), 'error')
                return
            end
        end
    end

    data.type = data.type or "car"

    local vehicleList = {}

    if data.vehicles then
        -- Admin tested vehicles
        for i = 1, #data.vehicles do
            local v = data.vehicles[i]
            local vehModel = v
            local vehName = GetLabelText(GetDisplayNameFromVehicleModel(v))

            vehicleList[#vehicleList + 1] = {
                model = vehModel,
                vehicle_name = vehName,
                plate = nil,
                state = 1,
                engine = 1000,
                body = 1000,
                fuel = 100,
                depotprice = 0,
                impound = false
            }
        end
    else
        local vehData = lib.callback.await('mri_Qgarage:cb_server:getVehicleList', false, data.garage, data.impound, data.shared)

        if vehData then
            for i = 1, #vehData do
                local vd = vehData[i]
                local vehModel = vd.model
                local plate = utils.string.trim(vd.plate)
                local fakeplate = vd.fakeplate and utils.string.trim(vd.fakeplate)
                local gState = vd.state
                local dp = vd.depotprice

                local vehName = vd.vehicle_name or fw.getVehicleName(vehModel)
                local customvehName = CNV[plate] and CNV[plate].name
                local vehlabel = customvehName or vehName

                local vehicleClass = GetVehicleClassFromName(vehModel)
                local vehicleType = utils.getCategoryByClass(vehicleClass)

                plate = fakeplate or plate

                if lib.table.contains(data.type, vehicleType) then
                    local ImpoundPrice = dp > 0 and dp or Config.ImpoundPrice[vehicleClass]
                    local impound = false

                    if gState == 0 then
                        if Config.VehiclesInAllGarages then
                            if not vehFunc.getOutsideVehicleByPlate(plate) and not vehFunc.trackVehicleByPlate(plate, nil) then
                                impound = true
                            end
                        else
                            if not vehFunc.trackVehicleByPlate(plate, data.garage) then
                                impound = true
                            end
                        end
                    end

                    -- Inject specific fields needed by the UI
                    vd.vehicle_name = vehlabel
                    vd.brand, vd.model_name = fw.getVehicleNameParts(vehModel)
                    vd.plate = plate
                    vd.impound = impound
                    vd.depotprice = ImpoundPrice

                    vehicleList[#vehicleList + 1] = vd
                end
            end
        end
    end

    local garageConfig = {
        transferEnabled = Config.TransferVehicle and Config.TransferVehicle.enable,
        transferPrice = Config.TransferVehicle and Config.TransferVehicle.price or 0,
        swapEnabled = Config.SwapGarage and Config.SwapGarage.enable,
        swapPrice = Config.SwapGarage and Config.SwapGarage.price or 0,
        renameEnabled = Config.ChangeVehName and Config.ChangeVehName.enable,
        renamePrice = Config.ChangeVehName and Config.ChangeVehName.price or 0,
        keysEnabled = Config.GiveKeys and Config.GiveKeys.enable and GetResourceState('mri_Qcarkeys') == 'started',
        keysPrice = Config.GiveKeys and Config.GiveKeys.price or 0
    }

    -- the first preview glides the camera from the gameplay camera to the car
    Preview.open(#vehicleList > 0)
    SetNuiFocus(true, true)
    SendNUIMessage({
        action = "openUI",
        garage = data.garage,
        data = vehicleList,
        config = garageConfig,
        scene = Scene,
        isAdmin = false
    })

    -- Cache current garage data for NUI callbacks
    LocalPlayer.state:set('currentGarage', data)
end
Menu.openMenu = openMenu

--- Live-sync custom vehicle names after an admin bulk save or a player rename,
--- so the new name shows without a resource restart.
RegisterNetEvent('mri_Qgarage:client:syncVehicleNames', function(names)
    if type(names) == 'table' then CNV = names end
end)

--- NUI: native frontend sound for a UI moment (kinds in data/sounds.json)
RegisterNUICallback('uiSound', function(data, cb)
    cb({})
    if data and type(data.kind) == 'string' then utils.uiSound(data.kind) end
end)

--- NUI: load translations for i18n
RegisterNUICallback('getTranslations', function(data, cb)
    local locale = (data and data.locale) or GetConvar('ox_locale', 'pt-br')
    local path = ('locales/%s.json'):format(locale)
    local raw = LoadResourceFile(GetCurrentResourceName(), path)
    if raw then
        local ok, tbl = pcall(json.decode, raw)
        if ok and tbl then
            cb({ translations = tbl, locale = locale })
            return
        end
    end
    cb(nil)
end)

return Menu
