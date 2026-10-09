if not Config.UseJobVechileShop then return end

local ped = {}
local vehPreview = nil

local function getRankVehicles(vehicle)
    local myRank = fw.player.job.grade
    local list = vehicle

    local index = 1
    local results = {}
    for model, data in pairs(list) do
        if data.forRank[myRank] and IsModelValid(model) then
            results[index] = {model = model, label = data.label, price = data.price, prefixPlate = data.prefixPlate}
            index += 1
        end
    end

    return results
end

local function destroyPreviewVehicle()
    if DoesEntityExist(vehPreview) then
        utils.destroyPreviewCam(vehPreview)
        SetEntityAsMissionEntity(vehPreview, true, true)
        DeleteEntity(vehPreview)
    end
end

local function previwVehicle(veh, coords, label)
    local model = veh.model
    local price = veh.price
    local vehLabel = veh.label
    
    lib.requestModel(model, 150000)
    vehPreview = utils.createPreviewVeh(model, coords, nil, false)
    utils.createPreviewCam(vehPreview)

    lib.registerContext({
        id = 'mri_Qgarage:jobvehshopAction',
        title = label,
        onBack = destroyPreviewVehicle,
        onExit = destroyPreviewVehicle,
        menu = 'mri_Qgarage:jobvehshopMenu',
        options = {
            {
                title = vehLabel,
                description = locale('context.vehicleshop.menu_description_buy'),
                onSelect = function()
                    destroyPreviewVehicle()
                    -- the server charges, registers and spawns it with the player inside
                    local netId, plate = lib.callback.await('mri_Qgarage:cb_server:buyJobVehicle', false, model)
                    if not netId then return utils.notify(plate or locale('garage.spawn_failed'), 'error', 8000) end
                    local newVeh = utils.awaitNetVehicle(netId)
                    if not newVeh then return end
                    utils.setFuel(newVeh, 100)
                    TriggerEvent('vehiclekeys:client:SetOwner', plate)
                end,
                metadata = {
                    Price = '$' .. lib.math.groupdigits(price, '.')
                }
            },
        },
    })
    lib.showContext('mri_Qgarage:jobvehshopAction')
end

local function showMenu(data)
    local filteredVehicles = getRankVehicles(data.vehicle)
    if not filteredVehicles[1] then return
        utils.notify(locale('notify.error.vehicleshop.no_vehicle_available'), 'error', 8000)
    end

    local context = {
        id = 'mri_Qgarage:jobvehshopMenu',
        title = data.label,
        options = {}
    }

    for i=1, #filteredVehicles do
        local veh = filteredVehicles[i]
        local class = GetVehicleClassFromName(veh.model)
        context.options[#context.options+1] = {
            title = veh.label,
            icon = Config.Icons[class] or 'car',
            description = locale('context.vehicleshop.menu_description_preview'),
            onSelect = function ()
                return previwVehicle(veh, data.spawn, data.label)
            end
        }
    end

    lib.registerContext(context)
    lib.showContext('mri_Qgarage:jobvehshopMenu')
end

CreateThread(function ()
    local vehShopConfig = Config.JobVehicleShop
    for i=1, #vehShopConfig do
        local data = vehShopConfig[i]
        local pedModel = joaat(data.ped.model)
        local pedCoords = data.ped.coords
        local groups = data.job

        ped[i] = utils.createTargetPed(pedModel, pedCoords, {
            {
                label = "Open Shops",
                icon = "fas fa-warehouse",
                action = function ()
                    showMenu(data)
                end,
                groups = groups,
                distance = 1.5
            }
        })
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then
        if DoesEntityExist(vehPreview) then
            DeleteEntity(vehPreview)
        end
    end
end)