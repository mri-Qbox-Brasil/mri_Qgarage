if not lib.checkDependency('ox_lib', '3.23.1') then error('This resource requires ox_lib version 3.23.1') end

--- callback
lib.callback.register('mri_Qgarage:cb_server:removeMoney', function(src, type, amount)
    -- Never trust the client: only cash/bank, only positive amounts.
    if type ~= 'cash' and type ~= 'bank' then return false end
    amount = tonumber(amount)
    if not amount or amount <= 0 then return false end
    return fw.removeMoney(src, type, amount)
end)

--- Copy key: the price comes from the config and only the owner can pay for a copy
lib.callback.register('mri_Qgarage:cb_server:copyKey', function(src, plate)
    if not (Config.GiveKeys and Config.GiveKeys.enable) or type(plate) ~= 'string' then return false end
    if not Vehicles.getVehicleOwnerByPlate(src, plate, { onlyOwner = true }) then
        return false, locale('notify.error.not_owned')
    end
    local price = tonumber(Config.GiveKeys.price) or 0
    if price > 0 and not fw.removeMoney(src, 'cash', price) then
        return false, locale('garage.no_cash_wallet')
    end
    return true
end)

--- Checks the vehicle can be stored in this garage by this player
---@return number|false entity
---@return string? error
---@return string? plate
---@return boolean? service
local function getStorableVehicle(src, netId, garage, pleaseUpdate)
    local entity = tonumber(netId) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return false, locale('notify.error.not_veh_exist')
    end
    local gz = type(garage) == 'string' and GarageZone[garage]
    local vehCoords = GetEntityCoords(entity)

    -- next to the player, or at the garage itself (the valet drives it to the entrance first)
    local near = #(GetEntityCoords(GetPlayerPed(src)) - vehCoords) <= 15.0
    if not near and gz and gz.zones and type(gz.zones.points) == 'table' then
        for _, p in pairs(gz.zones.points) do
            if #(vehCoords - vec3(p.x, p.y, p.z)) <= 60.0 then near = true break end
        end
    end
    if not near then return false, locale('notify.error.not_veh_exist') end

    local plate = utils.getPlate(entity)

    if gz and gz.vehicles then
        if Vehicles.getVehicleOwnerByPlate(src, plate) then
            return false, locale('notify.error.is_service_garage')
        end
        return entity, nil, plate, true
    end

    -- shared garages take anyone's car, the rest only the owner's
    if not Vehicles.getVehicleOwnerByPlate(src, plate, { onlyOwner = not (gz and gz.shared) }, pleaseUpdate) then
        return false, locale('notify.error.not_owned')
    end
    return entity, nil, plate, false
end

lib.callback.register('mri_Qgarage:cb_server:canStoreVehicle', function (src, netId, garage)
    local entity, err = getStorableVehicle(src, netId, garage)
    return entity and true or false, err
end)

lib.callback.register('mri_Qgarage:cb_server:storeVehicle', function (src, netId, garage, pleaseUpdate)
    local entity, err, plate, service = getStorableVehicle(src, netId, garage, pleaseUpdate)
    if not entity then return false, err end

    -- server side delete works whoever is the network owner; the qbx export also drops persistence
    exports.qbx_core:DeleteVehicle(entity)
    if not service then Vehicles.updateVehicleState(plate, 1, garage) end
    return true
end)

--- Rename a vehicle (per-plate, ownership-checked, server-authoritative price).
lib.callback.register('mri_Qgarage:cb_server:renameVehicle', function (source, plate, newName)
    if not Config.ChangeVehName or not Config.ChangeVehName.enable then return false end
    if type(plate) ~= 'string' or type(newName) ~= 'string' then return false end
    plate = plate:gsub('^%s*(.-)%s*$', '%1')
    newName = newName:gsub('^%s*(.-)%s*$', '%1')
    if #newName < 1 or #newName > 32 then return false, 'Nome inválido (1-32 caracteres).' end

    if not Vehicles.getVehicleOwnerByPlate(source, plate, { onlyOwner = true }) then
        return false, locale('notify.error.not_owned')
    end

    local price = Config.ChangeVehName.price or 0
    if price > 0 and not fw.removeMoney(source, 'cash', price) then
        return false, locale('notify.error.need_money', lib.math.groupdigits(price, '.'))
    end

    CNV[plate] = { name = newName }
    storage.SaveVehicleName(CNV)
    return true
end)

lib.callback.register('mri_Qgarage:cb_server:getvehiclePropByPlate', function (_, plate)
    return Vehicles.getPlayerVehicleByPlate(plate)
end)

lib.callback.register('mri_Qgarage:cb_server:getVehicleList', function(src, garage, impound, shared)
    return Vehicles.getPlayerVehiclesByGarage(src, garage, {
        impound = impound,
        shared = shared
    })
end)

lib.callback.register("mri_Qgarage:cb_server:swapGarage", function (source, clientData)
    if not Config.SwapGarage or not Config.SwapGarage.enable then return false end
    if type(clientData) ~= "table" or not clientData.plate or not clientData.newgarage then return false end

    -- The sender must actually own the vehicle (never trust the client's plate).
    if not Vehicles.getVehicleOwnerByPlate(source, clientData.plate, { onlyOwner = true }) then return false end

    -- Destination must be a real public garage (not impound/job/gang).
    local g = GarageZone[clientData.newgarage]
    if not g or g.impound or g.job or g.gang then return false end

    -- Price is server-authoritative — charge before moving.
    local price = Config.SwapGarage.price or 0
    if price > 0 and not fw.removeMoney(source, "cash", price) then return false end

    return Vehicles.swapVehicleGarage(clientData.newgarage, clientData.plate)
end)

lib.callback.register("mri_Qgarage:cb_server:transferVehicle", function (src, clientData)
    if not Config.TransferVehicle or not Config.TransferVehicle.enable then return false end
    if type(clientData) ~= "table" or not clientData.plate then return false end
    if src == clientData.targetSrc then
        return false, locale("notify.error.cannot_transfer_to_myself")
    end

    local tid = clientData.targetSrc
    if not fw.getPlayer(tid) then
        return false, locale("notify.error.player_offline", tid)
    end

    -- Validate BEFORE charging so a forbidden/failed transfer never takes money:
    -- 1) price is server-authoritative (never trust the client),
    -- 2) the sender must actually own the plate.
    local price = Config.TransferVehicle.price or 0
    if not Vehicles.getVehicleOwnerByPlate(src, clientData.plate, { onlyOwner = true }) then
        return false, locale("notify.error.not_owned")
    end

    if not fw.removeMoney(src, "cash", price) then
        return false, locale("notify.error.need_money", lib.math.groupdigits(price, '.'))
    end

    local success = Vehicles.updateVehicleOwner(src, tid, clientData.plate)
    if success then
        utils.notify(tid, locale("notify.success.transferveh.target", fw.getName(src), clientData.garage), "success")
    end
    return success, locale("notify.success.transferveh.source", fw.getName(tid))
end)

lib.callback.register('mri_Qgarage:cb_server:getVehicleInfoByPlate', function (_, plate)
    return Vehicles.getPlayerVehicleByPlate(plate)
end)

--- Event

--- Admin check for garage-config writes. Accepts any of the ways the admin
--- panel is actually opened, so deletes/edits persist regardless of entry point:
---   - the ace that opens /admingarage (ox_lib gives command.admingarage to group.admin)
---   - the qbx `admin` ace and the mri_Qgarage.admin ace
---   - mri_Qadmin's permission (when opened as a plugin tab / god / master)
--- group.admin is a principal, not an ace: IsPlayerAceAllowed(src, 'group.admin') is always false.
function isGarageAdmin(src)
    if IsPlayerAceAllowed(src, 'command.admingarage') then return true end
    if IsPlayerAceAllowed(src, 'admin') then return true end
    if IsPlayerAceAllowed(src, 'mri_Qgarage.admin') then return true end
    if GetResourceState('mri_Qadmin') == 'started' then
        local ok, res = pcall(function()
            return exports['mri_Qadmin']:HasPerms(src, 'mri_Qgarage.admin')
        end)
        if ok and res then return true end
    end

    -- a silent refusal looked like "the panel doesn't save"
    lib.print.warn(('garage admin write refused for %s (%s)'):format(src, GetPlayerName(src)))
    utils.notify(src, locale('garage.no_admin_permission'), 'error')
    return false
end

RegisterNetEvent("mri_Qgarage:server:saveGarage", function(label, data, oldLabel)
    if GetInvokingResource() then return end
    -- Admin-only: this persists data/garages.json for everyone.
    if not isGarageAdmin(source) then return end
    if type(label) ~= "string" or (data ~= nil and type(data) ~= "table") then return end
    if oldLabel ~= nil and type(oldLabel) ~= "string" then return end
    storage.SaveGarage(label, data, oldLabel)
end)

RegisterNetEvent("mri_Qgarage:server:saveCustomVehicleName", function (fileData)
    if GetInvokingResource() then return end
    -- Admin-only: this REPLACES data/vehiclesname.json for everyone. The player
    -- rename flow uses cb_server:renameVehicle (per-plate, ownership-checked).
    if not isGarageAdmin(source) then return end
    if type(fileData) ~= "table" then return end
    return storage.SaveVehicleName(fileData)
end)

local SPAWN_DISTANCE <const> = 100.0
local spawnCooldown = {}

AddEventHandler('playerDropped', function()
    spawnCooldown[source] = nil
end)

--- Spawn coords from the client, accepted only near the player or the garage
---@return vector4?
local function getSpawnCoords(src, coords, gz)
    if type(coords) ~= 'vector4' then
        if type(coords) ~= 'table' or not tonumber(coords.x) or not tonumber(coords.y) or not tonumber(coords.z) then return end
        coords = vec4(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0, (tonumber(coords.w) or 0) + 0.0)
    end

    if #(GetEntityCoords(GetPlayerPed(src)) - coords.xyz) <= SPAWN_DISTANCE then return coords end

    -- leaving an interior teleports the player right before asking, the server may still have the old position
    local points = gz and gz.zones and gz.zones.points
    if type(points) == 'table' then
        for _, p in pairs(points) do
            if #(coords.xyz - vec3(p.x, p.y, p.z)) <= SPAWN_DISTANCE then return coords end
        end
    end
end

--- Spawn through qbx, which errors when no client takes the entity in time (common on a full server)
---@return number? netId
---@return number|string vehicle or error locale key
local function spawnFor(src, model, coords, props, warp)
    if spawnCooldown[src] then return nil, 'garage.spawn_cooldown' end
    spawnCooldown[src] = true

    local ok, netId, veh = pcall(qbx.spawnVehicle, {
        model = model,
        spawnSource = coords,
        warp = warp and GetPlayerPed(src) or false,
        props = props
    })

    SetTimeout(3000, function()
        spawnCooldown[src] = nil
    end)

    if not ok then
        lib.print.warn(('spawnVehicle failed for %s (%s): %s'):format(src, model, netId))
        return nil, 'garage.spawn_failed'
    end
    return netId, veh
end

--- Same rule as the client zone authorize: job and gang lists are {name = minGrade} or a single name
local function canUseGarage(src, gz)
    if gz.impound then return true end
    local player = fw.getPlayer(src)
    if not player then return false end

    local function allowed(rule, group)
        if not rule then return true end
        if not group then return false end
        if type(rule) == 'table' then
            local minGrade = rule[group.name]
            local grade = type(group.grade) == 'table' and group.grade.level or group.grade or 0
            return minGrade ~= nil and grade >= minGrade
        end
        return group.name == rule
    end

    return allowed(gz.job, player.job) and allowed(gz.gang, player.gang)
end

--- Impound fee: the stored depotprice, else the configured price for the vehicle class
local function getImpoundFee(row, vehClass)
    local price = tonumber(row.depotprice) or 0
    if price > 0 then return price end
    -- the vehicle class has no server native, so it comes from the client
    local class = math.tointeger(tonumber(vehClass))
    return (class and Config.ImpoundPrice[class]) or Config.ImpoundPrice[0] or 0
end

--- Take a stored vehicle out. Model, props and state come from the database, the client only picks the spot.
---@param req {plate: string, garage: string?, coords: vector4, depot: boolean?, vehClass: number?, warp: boolean?, police: boolean?}
lib.callback.register('mri_Qgarage:cb_server:takeOutVehicle', function(source, req)
    if type(req) ~= 'table' or type(req.plate) ~= 'string' then return false, locale('garage.veh_data_invalid') end

    local row = Vehicles.getPlayerVehicleByPlate(req.plate)
    if not row.owner then return false, locale('garage.veh_data_invalid') end

    local garage = type(req.garage) == 'string' and req.garage or row.garage
    local gz = GarageZone[garage]

    local coords = getSpawnCoords(source, req.coords, gz)
    if not coords then return false, locale('notify.error.no_parking_spot') end

    if vehFuncS.getOutsideVehicleByPlate(row.plate) or (row.fakeplate and vehFuncS.getOutsideVehicleByPlate(row.fakeplate)) then
        return false, locale('garage.already_out')
    end

    local fee = 0
    if req.police then
        if not (isImpoundOfficer and isImpoundOfficer(source)) or row.state ~= 2 then return false end
    else
        local isOwner = row.owner.citizenid == fw.getIdentifier(source)
        local sharedHere = gz and gz.shared and row.garage == garage and canUseGarage(source, gz)
        if not isOwner and not sharedHere then return false, locale('notify.error.not_owned') end

        if row.state == 2 then
            return false, locale('status.confiscated')
        elseif row.state == 0 then
            -- out of the garage and gone from the world: only back through the impound fee
            if not req.depot then return false, locale('status.insurance') end
            fee = getImpoundFee(row, req.vehClass)
            local player = fw.getPlayer(source)
            if not player or (player.money.cash or 0) < fee then
                return false, locale('notify.error.need_money', lib.math.groupdigits(fee, '.'))
            end
        elseif not Config.VehiclesInAllGarages and row.garage ~= garage then
            return false, locale('notify.error.not_owned')
        end
    end

    local props = type(row.mods) == 'table' and row.mods or {}
    props.plate = props.plate or row.fakeplate or row.plate
    props.engineHealth = (tonumber(row.engine) or 1000) + 0.0
    props.bodyHealth = (tonumber(row.body) or 1000) + 0.0
    props.fuelLevel = (tonumber(row.fuel) or 100) + 0.0

    local netId, veh = spawnFor(source, row.vehicle, coords, props, req.warp)
    if not netId then return false, locale(veh) end

    if fee > 0 and not fw.removeMoney(source, 'cash', fee) then
        exports.qbx_core:DeleteVehicle(veh)
        return false, locale('notify.error.need_money', lib.math.groupdigits(fee, '.'))
    end

    if req.police then
        Vehicles.updateVehicleStateImpound(row.plate, 0)
    else
        Vehicles.updateVehicleState(row.plate, 0, garage)
    end

    return netId, {
        plate = props.plate,
        fuel = row.fuel,
        deformation = row.deformation,
        vehicle_name = row.vehicle_name,
        keysIn = props.keysIn,
    }
end)

--- Plateless vehicles: models listed by a service garage the player can use, or the job shop
lib.callback.register('mri_Qgarage:server:spawnVehicle', function(source, model, coords, garage)
    if type(model) ~= 'string' then return false end

    local gz = type(garage) == 'string' and GarageZone[garage] or nil
    local fromGarage = gz and type(gz.vehicles) == 'table' and lib.table.contains(gz.vehicles, model) and canUseGarage(source, gz)
    local fromShop = not fromGarage and getJobShopEntry and select(2, getJobShopEntry(source, model))
    if not fromGarage and not fromShop then return false end

    coords = getSpawnCoords(source, coords, gz)
    if not coords then return false, locale('notify.error.no_parking_spot') end

    local netId, err = spawnFor(source, model, coords, nil, false)
    if not netId then return false, locale(err) end
    return netId
end)

--- exports
exports("Garage", function ()
    return GarageZone
end)
