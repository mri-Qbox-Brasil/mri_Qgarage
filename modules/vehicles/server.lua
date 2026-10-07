--- Vehicle repository — all player_vehicles database access lives here, separated
--- from the framework bridge (fw), which now only handles identity/money/job/state.
--- Qbox schema (player_vehicles). Depends on fw only for identity resolution.

Vehicles = {}

--- Get a vehicle's mods + deformation by plate.
---@param plate any
function Vehicles.getModsDeformationByPlate(plate)
    local results = MySQL.single.await("SELECT mods, deformation FROM player_vehicles WHERE plate = ? OR fakeplate = ?", {plate, plate})
    if not results then return {prop = {}, deformation = {},} end
    return {prop = json.decode(results.mods), deformation = json.decode(results.deformation)}
end

--- Update a vehicle's stored state + garage.
---@param plate string
---@param state number
---@param garage string
---@return boolean
function Vehicles.updateVehicleState(plate, state, garage)
    local Update = MySQL.update.await("UPDATE player_vehicles SET state = ?, garage = ? WHERE plate = ? OR fakeplate = ?", {state, garage, plate, plate})
    return Update > 0
end

--- Update a vehicle's state for the police impound (state only).
---@param plate string
---@param state number
---@return boolean
function Vehicles.updateVehicleStateImpound(plate, state)
    local update = MySQL.update.await([[
        UPDATE
            player_vehicles SET state = ? WHERE plate = ? OR fakeplate = ?
    ]], {state, plate, plate})
    return update > 0
end

--- Move a vehicle to another garage.
---@param newgarage string
---@param plate string
---@return boolean
function Vehicles.swapVehicleGarage(newgarage, plate)
    local update = MySQL.update.await("UPDATE player_vehicles SET garage = ? WHERE plate = ? OR fakeplate = ?", {newgarage, plate, plate})
    return update > 0
end

--- Transfer ownership of a vehicle from one player to another.
---@param oldOwnerId number source of the current owner
---@param newOwnerId number source of the new owner
---@param plate string
function Vehicles.updateVehicleOwner(oldOwnerId, newOwnerId, plate)
    local mp = fw.getPlayer(oldOwnerId)
    local tp = fw.getPlayer(newOwnerId)
    if not mp then return end
    if not tp then return false, locale("notify.error.player_offline", newOwnerId) end

    local update = MySQL.update.await("UPDATE player_vehicles SET license = ?, citizenid = ? WHERE citizenid = ? AND (plate = ? OR fakeplate = ?)", {
        tp.license,
        tp.citizenid,
        mp.citizenid,
        plate,
        plate
    })
    return update > 0
end

--- Get a vehicle's owner by plate. With filter.onlyOwner the query is scoped to
--- the caller's citizenid (ownership check). pleaseUpdate persists current props.
---@param src number
---@param plate string
---@param filter {onlyOwner: boolean}
---@param pleaseUpdate {vehicle_name:string, mods: table, deformation: table, fuel: number, engine: number, body: number}
---@return table | boolean
function Vehicles.getVehicleOwnerByPlate(src, plate, filter, pleaseUpdate)
    local identifier = fw.getIdentifier(src)
    if not identifier then return false end

    local format = [[
        SELECT
            pv.vehicle,
            p.charinfo
        FROM player_vehicles pv LEFT JOIN players p ON pv.citizenid = p.citizenid
            WHERE
                pv.plate = ? OR pv.fakeplate = ?
    ]]
    local value = {plate, plate}

    if filter and filter.onlyOwner then
        format = [[
            SELECT
                pv.vehicle,
                p.charinfo
            FROM player_vehicles pv LEFT JOIN players p ON pv.citizenid = p.citizenid
                WHERE
                    (pv.plate = ? OR pv.fakeplate = ?) AND pv.citizenid = ?
        ]]
        value = {plate, plate, identifier}
    end

    local results = MySQL.single.await(format, value)
    if not results then return false end
    -- charinfo comes from a LEFT JOIN — can be NULL if the owner row was deleted.
    local charinfo = results.charinfo and json.decode(results.charinfo) or {}
    local ownername = ("%s %s"):format(charinfo.firstname or "?", charinfo.lastname or "")

    if pleaseUpdate then
        MySQL.update([[
            UPDATE
                player_vehicles
                    SET
                vehicle_name = ?, mods = ?, fuel = ?, engine = ?, body = ?, deformation = ? WHERE plate = ? OR fakeplate = ?
        ]], {
            pleaseUpdate.vehicle_name,
            json.encode(pleaseUpdate.mods),
            math.floor(tonumber(pleaseUpdate.fuel) or 100),
            math.floor(tonumber(pleaseUpdate.engine) or 1000),
            math.floor(tonumber(pleaseUpdate.body) or 1000),
            json.encode(pleaseUpdate.deformation),
            plate,
            plate
        })
    end

    return {
        vehmodel = results.vehicle,
        ownername = ownername
    }
end

--- Full record for a single vehicle by plate (owner, mods, health, garage, ...).
---@param plate string
---@return table
function Vehicles.getPlayerVehicleByPlate(plate)
    local results = MySQL.single.await([[
        SELECT
            pv.citizenid,
            pv.vehicle,
            pv.vehicle_name,
            pv.mods,
            pv.plate,
            pv.fakeplate,
            pv.garage,
            pv.fuel,
            pv.engine,
            pv.body,
            pv.state,
            pv.depotprice,
            pv.balance,
            pv.deformation,
            p.charinfo
        FROM player_vehicles pv LEFT JOIN players p ON pv.citizenid = p.citizenid WHERE pv.plate = ? OR pv.fakeplate = ?
    ]], {plate, plate})

    local vehicles = {}
    if results then
        local v = results
        local charinfo = v.charinfo and json.decode(v.charinfo) or {}
        local mods = v.mods and json.decode(v.mods) or {}
        vehicles = {
            owner = {
                name = ("%s %s"):format(charinfo.firstname or "?", charinfo.lastname or ""),
                citizenid = v.citizenid,
            },
            vehicle_name = v.vehicle_name,
            mods = mods,
            vehicle = v.vehicle,
            model = joaat(v.vehicle),
            plate = v.plate,
            fakeplate = v.fakeplate,
            garage = v.garage,
            fuel = v.fuel,
            engine = v.engine,
            body = v.body,
            state = v.state,
            depotprice = v.depotprice,
            balance = v.balance,
            deformation = v.deformation and json.decode(v.deformation) or nil
        }
    end

    return vehicles
end

--- List a player's vehicles for a garage. Honors Config.VehiclesInAllGarages and
--- the impound/shared filters.
---@param src string
---@param garage string
---@param filter {impound: boolean, shared: boolean}
function Vehicles.getPlayerVehiclesByGarage(src, garage, filter)
    local Identifier = fw.getIdentifier(src)
    if not Identifier then return {} end
    local format, value
    if Config.VehiclesInAllGarages then
        format = [[
            SELECT
                vehicle,
                vehicle_name,
                mods,
                state,
                depotprice,
                plate,
                fakeplate,
                fuel,
                engine,
                body,
                deformation
            FROM player_vehicles WHERE citizenid = ?
        ]]

        value = {Identifier}
    else
        format = [[
            SELECT
                vehicle,
                vehicle_name,
                mods,
                state,
                depotprice,
                plate,
                fakeplate,
                fuel,
                engine,
                body,
                deformation
            FROM player_vehicles WHERE citizenid = ? AND garage = ? AND state = ?
        ]]

        value = {Identifier, garage, 1}
    end
    if filter and not Config.VehiclesInAllGarages then
        if not filter.impound then
            if filter.shared then
                format = [[
                    SELECT
                        pv.vehicle,
                        pv.vehicle_name,
                        pv.mods,
                        pv.state,
                        pv.depotprice,
                        pv.plate,
                        pv.fakeplate,
                        pv.fuel,
                        pv.engine,
                        pv.body,
                        pv.deformation,
                        p.charinfo
                    FROM player_vehicles pv LEFT JOIN players p ON p.citizenid = pv.citizenid WHERE pv.garage = ? AND pv.state = ?
                ]]
                value = {garage, 1}
            end
        else
            format = [[
                SELECT
                    vehicle,
                    vehicle_name,
                    mods,
                    state,
                    depotprice,
                    plate,
                    fakeplate,
                    fuel,
                    engine,
                    body,
                    deformation FROM player_vehicles WHERE citizenid = ? AND state = 0
            ]]
            value = {Identifier}
        end
    end

    local vehicles = {}
    local results = MySQL.query.await(format, value)

    if results and #results > 0 then
        for i=1, #results do
            local data = results[i]
            local mods = json.decode(data.mods)
            local deformation = json.decode(data.deformation)
            local state = data.state
            local model = data.vehicle
            local plate = data.plate
            local depotprice = data.depotprice
            local fakeplate = data.fakeplate

            vehicles[#vehicles+1] = {
                vehicle = mods,
                vehicle_name = data.vehicle_name,
                fuel = data.fuel or 100,
                engine = data.engine,
                body = data.body,
                state = state,
                model = model,
                plate = plate,
                fakeplate = fakeplate,
                depotprice = depotprice,
                deformation = deformation
            }

            if filter.shared then
                local charinfo = data.charinfo and json.decode(data.charinfo) or {}
                local ownername = ("%s %s"):format(charinfo.firstname or "?", charinfo.lastname or "")
                vehicles[#vehicles].owner = ownername
            end
        end
    end
    return vehicles
end

--- List a player's vehicles formatted for the phone app.
---@param src any
---@return table
function Vehicles.getVehiclesForPhone(src)
    local citizenid = fw.getIdentifier(src)
    if not citizenid then return end

    local results = MySQL.query.await([[
            SELECT
                vehicle,
                plate,
                garage,
                fuel,
                engine,
                body,
                state,
                paymentsleft
            FROM player_vehicles WHERE citizenid = ?
    ]], {citizenid})

    local vehicles = {}
    if results and results[1] then
        for i=1, #results do
            local v = results[i]
            local plate = utils.string.trim(v.plate)
            local vd = QBCore.Shared.Vehicles[v.vehicle]
            local brand = vd?.brand
            local name = vd?.name
            local defaultname = brand and ("%s %s"):format(brand, name)
            local customName = CNV[plate] and CNV[plate].name
            local vehname = customName or defaultname

            local stateText = locale('status.in')

            if v.state == 0 then
                stateText = vehFuncS.getOutsideVehicleByPlate(plate) and locale('status.out') or locale('status.insurance')
            elseif v.state == 2 then
                stateText = locale('status.confiscated')
            end

            local inInsurance = v.state == 0
            local inPoliceImpound = v.state == 2

            local engine = v.engine > 1000 and 1000 or v.engine
            local body = v.body > 1000 and 1000 or v.body

            vehicles[#vehicles+1] = {
                fullname = vehname,
                brand = brand or '',
                model = name or '',
                plate = plate,
                garage = v.garage,
                state = stateText,
                fuel = v.fuel,
                engine = engine,
                body = body,
                paymentsleft = v.paymentsleft,
                disableTracking = inInsurance or inPoliceImpound,
            }
        end
    end
    return vehicles
end

--- Insert a newly bought vehicle into the database.
---@param vehicle table
function Vehicles.insertVehicle(vehicle)
    MySQL.insert('INSERT INTO player_vehicles (license, citizenid, vehicle, hash, mods, plate, state) VALUES (?, ?, ?, ?, ?, ?, ?)', {
        vehicle.license,
        vehicle.citizenid,
        vehicle.model,
        joaat(vehicle.model),
        json.encode(vehicle.props),
        vehicle.plate,
        0
    })
end

-- Vehicle info/locate helpers (server side). Was server/vehicle.lua (vehFuncS);
-- co-located here with the repo since both are "vehicles server" concerns.
vehFuncS = {}

--- Get Vehicle Out By Plate
---@param plate any
---@return table | boolean
function vehFuncS.getOutsideVehicleByPlate(plate)
    local veh = GetAllVehicles()
    for i=1, #veh do
        local entity = veh[i]
        local Plate = utils.getPlate(entity)
        if Plate == utils.string.trim(plate) then
            return {
                exist = DoesEntityExist(entity),
                coords = GetEntityCoords(entity)
            }
        end
    end
    return false
end

lib.callback.register('mri_Qgarage:cb_server:GetPlayerVehiclesForPhone', function(source)
    return Vehicles.getVehiclesForPhone(source)
end)

--- ox_inventory keeps trunk/glovebox of owned vehicles as JSON in player_vehicles
local function decodeStorage(raw)
    local items = {}
    local slots = raw and json.decode(raw)
    if type(slots) ~= 'table' then return items end
    for _, item in pairs(slots) do
        if type(item) == 'table' and item.name then
            local def = exports.ox_inventory:Items(item.name)
            items[#items + 1] = { name = item.name, label = def and def.label or item.name, count = item.count, slot = item.slot }
        end
    end
    table.sort(items, function(a, b) return (a.slot or 0) < (b.slot or 0) end)
    return items
end

lib.callback.register('mri_Qgarage:cb_server:getVehicleStorage', function(source, plate)
    if type(plate) ~= 'string' or GetResourceState('ox_inventory') ~= 'started' then return false end
    if not Vehicles.getVehicleOwnerByPlate(source, plate, { onlyOwner = true }) then return false end

    local row = MySQL.single.await('SELECT trunk, glovebox FROM player_vehicles WHERE plate = ? OR fakeplate = ?', { plate, plate })
    if not row then return false end
    return { trunk = decodeStorage(row.trunk), glovebox = decodeStorage(row.glovebox) }
end)

lib.callback.register('mri_Qgarage:cb_server:getoutsideVehicleCoords', function(_, plate, garage)
    local vehicle = vehFuncS.getOutsideVehicleByPlate(plate)
    local coords = vehicle and vehicle.exist and vehicle.coords or nil
    if not coords and garage then
        local gz = GarageZone[garage]
        if gz and GarageZone[garage].impound then return end
        local gp = gz and #gz.zones.points
        local gc = gp and gz.zones.points[gp]
        coords = gc and vec(gc.x, gc.y, gc.z) or nil

        if not coords then
            local hg = Config.HouseGarages
            for _, v in pairs(hg) do
                if v.label == garage then
                    local tl = v.takeVehicle
                    coords = vec(tl.x, tl.y, tl.z)
                end
            end
        end
    end
    return coords
end)
