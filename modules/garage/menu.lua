--- Garage menu: builds the vehicle list and opens the NUI, plus the i18n and
--- live-name-sync glue. openMenu is exported by client.lua.
local Menu = {}
local Scene = lib.loadJson('data.scene')
local Preview = require 'modules.garage.preview'

--- Cars of an owned fleet for the garage screen: each one with its plate, how it was stored and who holds it
---@return table[] list
---@return boolean boss gives cars to members
---@return boolean buy can buy cars with the job's money
local function ownedList(data)
    local res = lib.callback.await('mri_Qgarage:cb_server:fleetUnits', false, data.garage) or {}
    local lookChoice = GarageZone[data.garage] and GarageZone[data.garage].fleetLook == true
    local list = {}
    QG.fleetUnits = {}
    for _, u in ipairs(res.units or {}) do
        local vehicleType = utils.getCategoryByClass(GetVehicleClassFromName(u.model))
        if lib.table.contains(data.type, vehicleType) then
            QG.fleetUnits[u.unit] = u
            local brand, name = fw.getVehicleNameParts(u.model)
            list[#list + 1] = {
                model = u.model,
                plate = u.plate,
                unit = u.unit,
                fleet = true,
                owned = true,
                lookChoice = lookChoice,
                owner = u.owner,
                mine = u.mine,
                vehicle_name = fw.getVehicleName(u.model),
                brand = brand,
                model_name = name,
                -- given to someone else or already on the street: shown, not taken
                state = (u.out or (u.owner and not u.mine)) and 0 or 1,
                onStreet = u.out,
                engine = u.engine or 1000,
                body = u.body or 1000,
                fuel = u.fuel or 100,
                depotprice = 0,
                impound = false
            }
        end
    end
    -- the car given to this player comes first
    table.sort(list, function(a, b)
        if a.mine ~= b.mine then return a.mine == true end
        return a.plate < b.plate
    end)
    return list, res.boss == true, res.buy == true
end

--- Open Garage
---@param data GarageVehicleData
local function openMenu(data)
    if QG.garageBusy or QG.placingVehicle then return end
    if not data then return end

    -- Walk-in interior: if this garage has an interior assigned, enter the
    -- instanced interior instead of opening the NUI list. Impound/service
    -- (admin test-vehicle) garages keep the normal menu.
    if Config.Interior and Config.Interior.enable and data.garage
        and not data.impound and not data.vehicles then
        local gdata = GarageZone[data.garage]
        if gdata and type(gdata.interiors) == 'table' and #gdata.interiors > 0 then
            -- owns interior -> walk in; not owned/declined -> fall through to NUI
            if QG.interior.handle(data.garage) then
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

    QG.fleetUnits = nil
    local fleetBoss, fleetBuy = false, false
    if data.vehicles and utils.fleetOwned(GarageZone[data.garage]) then
        vehicleList, fleetBoss, fleetBuy = ownedList(data)
    elseif data.vehicles then
        -- fleet of a job garage: only what the player's grade reaches and the garage's vehicle types
        local grade = data.job and utils.fleetGrade(data.job, fw.player.job) or math.huge
        local lookChoice = GarageZone[data.garage] and GarageZone[data.garage].fleetLook == true
        for _, e in ipairs(utils.fleetOf(data.vehicles)) do
            local vehicleType = utils.getCategoryByClass(GetVehicleClassFromName(e.model))
            if grade >= e.grade and lib.table.contains(data.type, vehicleType) then
                local brand, name = fw.getVehicleNameParts(e.model)
                vehicleList[#vehicleList + 1] = {
                    model = e.model,
                    fleet = true,
                    lookChoice = lookChoice,
                    vehicle_name = fw.getVehicleName(e.model),
                    brand = brand,
                    model_name = name,
                    state = 1,
                    engine = 1000,
                    body = 1000,
                    fuel = 100,
                    depotprice = 0,
                    impound = false
                }
            end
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

                local vehlabel = (vd.vehicle_name ~= '' and vd.vehicle_name) or fw.getVehicleName(vehModel)

                local vehicleClass = GetVehicleClassFromName(vehModel)
                local vehicleType = utils.getCategoryByClass(vehicleClass)

                plate = fakeplate or plate

                if lib.table.contains(data.type, vehicleType) then
                    local ImpoundPrice = dp > 0 and dp or Config.ImpoundPrice[vehicleClass]
                    -- out of the garage and nowhere in the world: back only through the impound fee
                    local impound = gState == 0 and not vd.onStreet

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
        fleetBoss = fleetBoss,
        fleetBuy = fleetBuy,
        scene = Scene,
        isAdmin = false
    })

    QG.currentGarage = data
end
Menu.openMenu = openMenu

--- NUI: models the boss can buy for the owned fleet, their prices and the job's balance
RegisterNUICallback('fleetShop', function(_, cb)
    local garage = QG.currentGarage and QG.currentGarage.garage
    local shop = garage and lib.callback.await('mri_Qgarage:cb_server:fleetShop', false, garage)
    if shop then
        for _, m in ipairs(shop.models) do m.name = fw.getVehicleName(m.model) end
    end
    cb(shop or false)
end)

--- NUI: the boss buys one more car; the list comes back with it
RegisterNUICallback('fleetBuy', function(data, cb)
    local current = QG.currentGarage
    if not current or type(data) ~= 'table' or type(data.model) ~= 'string' then return cb({ ok = false }) end
    local ok, msg = lib.callback.await('mri_Qgarage:cb_server:fleetBuy', false, current.garage, data.model)
    if ok then
        local list = ownedList(current)
        SendNUIMessage({ action = 'setVehicles', data = list })
    end
    cb({ ok = ok == true, msg = msg })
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
