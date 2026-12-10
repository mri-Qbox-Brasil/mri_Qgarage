if not lib.checkDependency('ox_lib', '3.23.1') then error('This resource requires ox_lib version 3.23.1') end

--- Same rule as the client zone authorize: job and gang lists are {name = minGrade} or a single name
local function canUseGarage(src, gz)
    if gz.impound then return true end
    local player = fw.getPlayer(src)
    if not player then return false end
    if type(gz.owners) == 'table' and not gz.owners[fw.getIdentifier(src)] then return false end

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

    -- jobs and gangs are one list: any listed group opens the garage
    if not gz.job and not gz.gang then return true end
    return (gz.job and allowed(gz.job, player.job)) or (gz.gang and allowed(gz.gang, player.gang)) or false
end

--- Owner, or a car parked in a shared garage this player can use
local function canSeeVehicle(src, row)
    if not row.owner then return false end
    if row.owner.citizenid == fw.getIdentifier(src) then return true end
    local gz = GarageZone[row.garage]
    return gz and gz.shared and row.state == 1 and canUseGarage(src, gz) or false
end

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
    QG.log('economy', 'copy_key', src, { { 'plate', plate }, { 'price', price } })
    return true
end)

--- Players other than src sitting in the vehicle (NPCs never count)
function QG.otherOccupants(src, entity)
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        local player = tonumber(id)
        if player ~= src and GetVehiclePedIsIn(GetPlayerPed(player), false) == entity then list[#list + 1] = player end
    end
    return list
end

--- Checks the vehicle can be stored in this garage by this player
---@return number|false entity
---@return string? error
---@return string? plate
---@return boolean? service
local function getStorableVehicle(src, netId, garage)
    local entity = tonumber(netId) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return false, locale('notify.error.not_veh_exist')
    end
    local gz = type(garage) == 'string' and GarageZone[garage]
    if gz and not canUseGarage(src, gz) then return false, locale('notify.error.not_owned') end
    local vehCoords = GetEntityCoords(entity)

    -- next to the player, or at the garage itself (the valet drives it to the entrance first)
    local near = #(GetEntityCoords(GetPlayerPed(src)) - vehCoords) <= 15.0
    if not near and gz and gz.zones and type(gz.zones.points) == 'table' then
        for _, p in pairs(gz.zones.points) do
            if #(vehCoords - vec3(p.x, p.y, p.z)) <= 60.0 then near = true break end
        end
    end
    if not near then return false, locale('notify.error.not_veh_exist') end
    if QG.settings.get('store').blockOccupied and #QG.otherOccupants(src, entity) > 0 then
        return false, locale('notify.error.passengers_inside')
    end

    local plate = utils.getPlate(entity)

    if gz and gz.vehicles then
        if Vehicles.getVehicleOwnerByPlate(src, plate) then
            return false, locale('notify.error.is_service_garage')
        end
        -- only cars this garage handed out go back, never a random car of the street
        if Entity(entity).state.mriFleet ~= garage then return false, locale('notify.error.not_fleet') end
        return entity, nil, plate, true
    end

    -- shared garages take anyone's car, the rest only the owner's
    if not Vehicles.getVehicleOwnerByPlate(src, plate, { onlyOwner = not (gz and gz.shared) }) then
        return false, locale('notify.error.not_owned')
    end
    return entity, nil, plate, false
end

lib.callback.register('mri_Qgarage:cb_server:canStoreVehicle', function (src, netId, garage)
    local entity, err = getStorableVehicle(src, netId, garage)
    return entity and true or false, err
end)

--- The other players step out together with the driver of a car being stored
RegisterNetEvent('mri_Qgarage:server:ejectPassengers', function(netId, garage)
    local src = source
    local entity = getStorableVehicle(src, netId, garage)
    if not entity then return end
    for _, player in ipairs(QG.otherOccupants(src, entity)) do
        TriggerClientEvent('mri_Qgarage:client:leaveVehicle', player, netId)
    end
end)

lib.callback.register('mri_Qgarage:cb_server:storeVehicle', function (src, netId, garage, condition)
    local entity, err, plate, service = getStorableVehicle(src, netId, garage)
    if not entity then return false, err end
    if not service and type(condition) == 'table' then Vehicles.saveCondition(plate, condition) end

    local parked = Entity(entity).state.mriParked
    if parked then QG.parking.forget(parked) end
    if service then QG.fleet.returned(entity, condition) end
    -- server side delete works whoever is the network owner; the qbx export also drops persistence
    exports.qbx_core:DeleteVehicle(entity)
    if not service then
        Vehicles.updateVehicleState(plate, 1, garage)
        QG.log('garage', 'store', src, { { 'plate', plate }, { 'garage', garage } })
        TriggerEvent('mri_Qgarage:server:vehicleStored', src, plate, garage)
    end
    return true
end)

--- Rename a vehicle (per-plate, ownership-checked, server-authoritative price).
lib.callback.register('mri_Qgarage:cb_server:renameVehicle', function (source, plate, newName)
    if not Config.ChangeVehName or not Config.ChangeVehName.enable then return false end
    if type(plate) ~= 'string' or type(newName) ~= 'string' then return false end
    plate = plate:gsub('^%s*(.-)%s*$', '%1')
    newName = newName:gsub('^%s*(.-)%s*$', '%1')
    if #newName < 1 or #newName > 32 then return false, locale('garage.rename_invalid') end

    if not Vehicles.getVehicleOwnerByPlate(source, plate, { onlyOwner = true }) then
        return false, locale('notify.error.not_owned')
    end

    local price = Config.ChangeVehName.price or 0
    if price > 0 and not fw.removeMoney(source, 'cash', price) then
        return false, locale('notify.error.need_money', lib.math.groupdigits(price, '.'))
    end

    local renamed = Vehicles.setName(plate, newName)
    if renamed then QG.log('economy', 'rename', source, { { 'plate', plate }, { 'name', newName }, { 'price', price } }) end
    return renamed
end)

--- Saved look of a car for the preview: only what the stage needs, only for who may see it
lib.callback.register('mri_Qgarage:cb_server:getvehiclePropByPlate', function (src, plate)
    if type(plate) ~= 'string' then return false end
    local row = Vehicles.getPlayerVehicleByPlate(plate)
    if not canSeeVehicle(src, row) then return false end
    return { mods = row.mods, engine = row.engine, body = row.body, fuel = row.fuel, deformation = row.deformation }
end)

--- Impound and shared come from the garage itself, never from the client
lib.callback.register('mri_Qgarage:cb_server:getVehicleList', function(src, garage)
    if type(garage) ~= 'string' then return {} end
    local gz = GarageZone[garage]
    if gz and not canUseGarage(src, gz) then return {} end
    return Vehicles.getPlayerVehiclesByGarage(src, garage, {
        impound = gz and gz.impound or false,
        shared = gz and gz.shared or false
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

    local swapped = Vehicles.swapVehicleGarage(clientData.newgarage, clientData.plate)
    if swapped then QG.log('economy', 'swap', source, { { 'plate', clientData.plate }, { 'garage', clientData.newgarage }, { 'price', price } }) end
    return swapped
end)

local TRANSFER_RANGE <const> = 10.0

--- Players near enough to receive a car: the same reach the transfer checks
local function transferTargets(src)
    local from = GetEntityCoords(GetPlayerPed(src))
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id ~= src then
            local distance = #(GetEntityCoords(GetPlayerPed(id)) - from)
            if distance <= TRANSFER_RANGE and fw.getPlayer(id) then
                list[#list + 1] = { id = id, name = fw.getName(id), distance = math.floor(distance + 0.5) }
            end
        end
    end
    table.sort(list, function(a, b) return a.distance < b.distance end)
    return list
end

lib.callback.register('mri_Qgarage:cb_server:transferTargets', function(src)
    return transferTargets(src)
end)

lib.callback.register("mri_Qgarage:cb_server:transferVehicle", function (src, clientData)
    if not Config.TransferVehicle or not Config.TransferVehicle.enable then return false end
    if type(clientData) ~= "table" or not clientData.plate then return false end
    if src == clientData.targetSrc then
        return false, locale("notify.error.cannot_transfer_to_myself")
    end

    local tid = tonumber(clientData.targetSrc)
    local near = false
    for _, p in ipairs(tid and transferTargets(src) or {}) do
        if p.id == tid then near = true break end
    end
    if not near then return false, locale('garage.transfer_too_far') end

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
    if not success and price > 0 then fw.addMoney(src, "cash", price) end
    if success then
        QG.parking.setOwner(clientData.plate, fw.getIdentifier(tid))
        utils.notify(tid, locale("notify.success.transferveh.target", fw.getName(src), clientData.garage), "success")
        QG.log('economy', 'transfer', src, { { 'plate', clientData.plate }, { 'target', ('%s (%s)'):format(fw.getName(tid), fw.getIdentifier(tid)) }, { 'price', price } })
    end
    return success, locale("notify.success.transferveh.source", fw.getName(tid))
end)

local hasFinancing ---@type boolean?

--- qbx_vehicleshop keeps what is still owed in vehicle_financing
local function isFinanced(vehicleId)
    if hasFinancing == nil then
        hasFinancing = MySQL.scalar.await("SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vehicle_financing'") ~= nil
    end
    return hasFinancing and MySQL.scalar.await('SELECT 1 FROM vehicle_financing WHERE vehicleId = ? AND balance > 0 LIMIT 1', { vehicleId }) ~= nil
end

--- Sell a stored car to the garage: the price comes from the shared vehicle list and the admin's percentage
lib.callback.register('mri_Qgarage:cb_server:sellVehicle', function(src, plate)
    if type(plate) ~= 'string' then return false end
    local row = MySQL.single.await('SELECT id, plate, vehicle, state, citizenid FROM player_vehicles WHERE plate = ? OR fakeplate = ? LIMIT 1', { plate, plate })
    if not row or row.citizenid ~= fw.getIdentifier(src) then return false, locale('notify.error.not_owned') end
    if row.state ~= 1 then return false, locale('garage.sell_not_stored') end

    local price = Vehicles.sellPrice(row.vehicle)
    if not price then return false, locale('garage.sell_unavailable') end
    if isFinanced(row.id) then return false, locale('garage.sell_financed') end

    exports.qbx_vehicles:DeletePlayerVehicles('vehicleId', row.id)
    fw.addMoney(src, 'bank', price, 'garage-sell')
    QG.log('economy', 'sell', src, { { 'plate', row.plate }, { 'name', row.vehicle }, { 'price', price } })
    return true, locale('garage.sold', lib.math.groupdigits(price, '.'))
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

    lib.print.warn(('garage admin write refused for %s (%s)'):format(src, GetPlayerName(src)))
    return false
end

--- Shape a garage must have before it is written for everyone
local function validGarage(data)
    local points = type(data) == 'table' and type(data.zones) == 'table' and data.zones.points
    if type(points) ~= 'table' or #points < 3 then return false end
    for _, p in ipairs(points) do
        if type(p) ~= 'table' and type(p) ~= 'vector3' then return false end
        if not tonumber(p.x) or not tonumber(p.y) or not tonumber(p.z) then return false end
    end
    return data.type == nil or type(data.type) == 'table'
end

--- Garages and interiors as the server has them: the client's own files are the ones from the resource start
lib.callback.register('mri_Qgarage:cb_server:getGarageData', function()
    return { garages = GarageZone, interiors = Interiors }
end)

--- Admin writes to data/garages.json: answered, so the panel only says "saved" when it was
---@param opts {create: boolean?, oldLabel: string?}?
lib.callback.register('mri_Qgarage:cb_server:saveGarage', function(source, label, data, opts)
    if not isGarageAdmin(source) then return false, locale('garage.no_admin_permission') end
    opts = type(opts) == 'table' and opts or {}
    label = type(label) == 'string' and utils.string.trim(label) or ''
    if label == '' or #label > 64 then return false, locale('garage.garage_name_invalid') end

    local oldLabel = type(opts.oldLabel) == 'string' and opts.oldLabel or nil
    if oldLabel == label then oldLabel = nil end
    if oldLabel and not GarageZone[oldLabel] then return false, locale('garage.garage_not_found') end
    if (opts.create or oldLabel) and GarageZone[label] then return false, locale('garage.garage_exists') end
    if not opts.create and not oldLabel and not GarageZone[label] then return false, locale('garage.garage_not_found') end
    if data ~= nil and not validGarage(data) then return false, locale('garage.garage_data_invalid') end
    if data == nil and opts.create then return false, locale('garage.garage_data_invalid') end

    if not storage.SaveGarage(label, data, oldLabel) then return false, locale('garage.garage_save_failed') end
    -- a rename moves what the database keeps under the old name, or those cars and interiors vanish from the garage
    if oldLabel and data ~= nil then
        MySQL.transaction.await({
            { query = 'UPDATE player_vehicles SET garage = ? WHERE garage = ?', values = { label, oldLabel } },
            { query = 'UPDATE mri_garage_interiors SET garage_label = ? WHERE garage_label = ?', values = { label, oldLabel } },
            { query = 'UPDATE police_impound SET garage = ? WHERE garage = ?', values = { label, oldLabel } },
        })
        QG.fleet.moved(oldLabel, label)
    end
    if data == nil then QG.fleet.moved(label) else QG.fleet.sync(label) end
    QG.log('admin', data == nil and 'garage_deleted' or 'garage_saved', source, { { 'garage', oldLabel and ('%s > %s'):format(oldLabel, label) or label } })
    return true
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

    -- one of the garage's own spots, wherever the player stands in the zone
    for _, s in ipairs(gz and type(gz.spawnPoint) == 'table' and gz.spawnPoint or {}) do
        if tonumber(s.x) and #(coords.xyz - vec3(s.x, s.y, s.z)) <= 3.0 then return coords end
    end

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

--- Impound fee: the stored depotprice, else the configured price for the vehicle class
local function getImpoundFee(row, vehClass)
    local price = tonumber(row.depotprice) or 0
    if price > 0 then return price end
    -- the vehicle class has no server native, so it comes from the client
    local class = math.tointeger(tonumber(vehClass))
    return (class and Config.ImpoundPrice[class]) or Config.ImpoundPrice[0] or 0
end

--- A take out stays pending until the client confirms it got the car; otherwise it is undone
local CONFIRM_TIMEOUT <const> = 15000
local pending = {} ---@type table<number, {plate: string, entity: number, state: number, garage: string?, fee: number, police: boolean?}>
local platesBusy = {}

--- Put everything back: the car leaves the world and returns to where it was
local function rollbackTakeOut(src)
    local p = pending[src]
    if not p then return end
    pending[src] = nil
    if DoesEntityExist(p.entity) then exports.qbx_core:DeleteVehicle(p.entity) end
    if p.police then
        Vehicles.updateVehicleStateImpound(p.plate, 2)
    else
        Vehicles.updateVehicleState(p.plate, p.state, p.garage)
    end
    lib.print.warn(('take out of %s by %s was not confirmed, car put back'):format(p.plate, src))
end

AddEventHandler('playerDropped', function()
    rollbackTakeOut(source)
end)

--- Take a stored vehicle out. Model, props and state come from the database, the client only picks the spot.
---@param req {plate: string, garage: string?, coords: vector4, depot: boolean?, vehClass: number?, warp: boolean?, police: boolean?}
lib.callback.register('mri_Qgarage:cb_server:takeOutVehicle', function(source, req)
    if type(req) ~= 'table' or type(req.plate) ~= 'string' then return false, locale('garage.veh_data_invalid') end
    if pending[source] then return false, locale('garage.wait_spawning') end

    local row = Vehicles.getPlayerVehicleByPlate(req.plate)
    if not row.owner then return false, locale('garage.veh_data_invalid') end
    if platesBusy[row.plate] then return false, locale('garage.already_out') end

    local garage = type(req.garage) == 'string' and req.garage or row.garage
    local gz = GarageZone[garage]

    local coords = getSpawnCoords(source, req.coords, gz)
    if not coords then return false, locale('notify.error.no_parking_spot') end

    local onStreet = Vehicles.platesOnStreet()
    if onStreet[row.plate] or (row.fakeplate and onStreet[row.fakeplate]) then
        return false, locale('garage.already_out')
    end
    -- parked on the street but not created yet (nobody went near it since the restart)
    if QG.parking.isParked(row.plate) then return false, locale('parking.is_parked') end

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

    platesBusy[row.plate] = true
    local netId, veh = spawnFor(source, row.vehicle, coords, props, req.warp)
    platesBusy[row.plate] = nil
    if not netId then return false, locale(veh) end
    -- km driven, read by mri_mechanic and the mri_Qhud odometer
    Entity(veh).state:set('mileage', row.drivingdistance / 1000, true)

    -- marked out at once, so nobody takes the same car twice while this one is confirmed
    if req.police then
        Vehicles.updateVehicleStateImpound(row.plate, 0)
    else
        Vehicles.updateVehicleState(row.plate, 0, garage)
    end

    local entry = { plate = row.plate, entity = veh, state = row.state, garage = row.garage, fee = fee, police = req.police == true }
    pending[source] = entry
    SetTimeout(CONFIRM_TIMEOUT, function()
        if pending[source] == entry then rollbackTakeOut(source) end
    end)

    return netId, {
        plate = props.plate,
        fuel = row.fuel,
        deformation = row.deformation,
        vehicle_name = row.vehicle_name,
        keysIn = props.keysIn,
    }
end)

--- The client has the car: charge the impound fee and close the take out
lib.callback.register('mri_Qgarage:cb_server:takeOutConfirm', function(source, netId)
    local p = pending[source]
    if not p or NetworkGetEntityFromNetworkId(tonumber(netId) or 0) ~= p.entity then return false end

    if p.fee > 0 and not fw.removeMoney(source, 'cash', p.fee) then
        rollbackTakeOut(source)
        return false, locale('notify.error.need_money', lib.math.groupdigits(p.fee, '.'))
    end
    if p.police then MySQL.query.await('DELETE FROM police_impound WHERE plate = ?', { p.plate }) end
    pending[source] = nil
    if p.police then
        QG.log('impound', 'impound_takeout', source, { { 'plate', p.plate } })
    else
        QG.log('garage', 'takeout', source, { { 'plate', p.plate }, { 'garage', p.garage or '?' } })
        if p.fee > 0 then QG.log('economy', 'depot_paid', source, { { 'plate', p.plate }, { 'price', p.fee } }) end
    end
    TriggerEvent('mri_Qgarage:server:vehicleTakenOut', source, p.plate, NetworkGetNetworkIdFromEntity(p.entity))
    return true
end)

--- The car never reached the client: undo now instead of waiting for the timeout
RegisterNetEvent('mri_Qgarage:server:takeOutCancel', function()
    rollbackTakeOut(source)
end)

local unitsBusy = {} -- owned fleet cars being created, so two players never take the same one

--- Fleet car of a job garage: the model must be in its fleet and the player's grade high enough
---@param look table? livery and extras the player picked, taken only where the garage lets them
---@param unit integer? the car of an owned fleet (the garage keeps each one)
lib.callback.register('mri_Qgarage:server:spawnVehicle', function(source, model, coords, garage, walkIn, look, unit)
    if type(model) ~= 'string' or type(garage) ~= 'string' then return false end

    local gz = GarageZone[garage]
    local e = gz and QG.fleet.entry(gz, model)
    if not e or not canUseGarage(source, gz) then return false end
    local owned = utils.fleetOwned(gz)
    local row
    if owned then
        -- an owned car is never taken back on its own: what was changed on it would be lost
        if QG.fleet.unitOutBy(source) then return false, locale('fleet.store_first') end
        local err
        row, err = QG.fleet.unitFor(source, garage, unit)
        if not row then return false, err end
        if row.model ~= model then return false end
        if unitsBusy[row.id] then return false, locale('garage.already_out') end
    else
        if not QG.fleet.allowed(source, gz, e) then return false end
        if not QG.fleet.hasRoom(source, garage, e) then return false, locale('fleet.limit_reached', e.limit) end
    end

    coords = getSpawnCoords(source, coords, gz)
    if not coords then return false, locale('notify.error.no_parking_spot') end

    -- one fleet car per player: taking another brings the last one back
    QG.fleet.recall(source)
    local plate, props, perf
    if owned then
        local fresh
        props, fresh = QG.fleet.unitProps(gz, row, e, look)
        plate, perf = row.plate, fresh and e.perf or nil
    else
        plate, perf = QG.fleet.plate(gz), e.perf
        props = utils.fleetProps(gz.fleetLook and utils.fleetLookMerge(e.look, look) or e.look)
        props.plate = plate
    end
    QG.fleet.giveKeys(source, plate)
    if row then unitsBusy[row.id] = true end
    local netId, veh = spawnFor(source, model, coords, props, walkIn == true)
    if row then unitsBusy[row.id] = nil end
    if not netId then return false, locale(veh) end
    QG.fleet.handOut(source, veh, garage, plate, model, row and row.id)
    if row then QG.log('garage', 'takeout', source, { { 'plate', plate }, { 'garage', garage } }) end
    return netId, plate, perf
end)

--- Cars of an owned fleet for the garage screen, and whether this player is a boss who gives them out
lib.callback.register('mri_Qgarage:cb_server:fleetUnits', function(src, garage)
    local gz = type(garage) == 'string' and GarageZone[garage]
    if not utils.fleetOwned(gz) or not canUseGarage(src, gz) then return { units = {}, boss = false } end
    local boss = QG.fleet.isBoss(src, gz)
    -- buying needs a bank with the job's account
    local buy = boss and QG.fleet.funds(fw.getPlayer(src).job.name) ~= nil
    return { units = QG.fleet.units(src, garage), boss = boss, buy = buy }
end)

--- Members of the job online, for a boss giving a car
lib.callback.register('mri_Qgarage:cb_server:fleetMembers', function(src, garage)
    local gz = type(garage) == 'string' and GarageZone[garage]
    if not gz or not QG.fleet.isBoss(src, gz) then return {} end
    return QG.fleet.members(garage)
end)

--- A boss gives a car to a member, or back to everyone (no citizenid)
lib.callback.register('mri_Qgarage:cb_server:fleetAssign', function(src, garage, unit, citizenid)
    if type(garage) ~= 'string' or (citizenid ~= nil and type(citizenid) ~= 'string') then return false end
    return QG.fleet.assign(src, garage, unit, citizenid)
end)

--- Models a boss can buy for the owned fleet, with prices and the job's balance (nil: no bank or not a boss)
lib.callback.register('mri_Qgarage:cb_server:fleetShop', function(src, garage)
    local gz = type(garage) == 'string' and GarageZone[garage]
    if not gz or not canUseGarage(src, gz) then return end
    return QG.fleet.shop(src, garage)
end)

--- A boss buys one more car of the fleet with the job's money
lib.callback.register('mri_Qgarage:cb_server:fleetBuy', function(src, garage, model)
    local gz = type(garage) == 'string' and GarageZone[garage]
    if not gz or not canUseGarage(src, gz) then return false end
    return QG.fleet.buy(src, garage, model)
end)

--- exports
exports("Garage", function ()
    return GarageZone
end)
