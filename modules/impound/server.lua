--- Server-side authorization: is this player allowed to operate the police
--- impound? Mirrors Config.PoliceImpound.Target.groups (job -> minimum grade).
--- The client target already hides the option, but the server must re-check:
--- a cheater can fire these events/callbacks directly.
function isImpoundOfficer(src)
    if not Config.UsePoliceImpound then return false end
    local groups = Config.PoliceImpound and Config.PoliceImpound.Target and Config.PoliceImpound.Target.groups
    if not groups then return false end
    local p = fw.getPlayer(src)
    if not p or not p.job then return false end
    local minGrade = groups[p.job.name]
    if minGrade == nil then return false end
    local grade = p.job.grade and (p.job.grade.level or p.job.grade) or 0
    return grade >= minGrade
end

local function isImpoundLot(label)
    for _, loc in pairs(Config.PoliceImpound.location) do
        if loc.label == label then return true end
    end
    return false
end

--- The owned vehicle the officer is standing next to
---@return number? entity
---@return table? row player_vehicles record
local function nearOwnedVehicle(src, netId)
    local entity = tonumber(netId) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then return end
    if #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(entity)) > 15.0 then return end
    local row = Vehicles.getPlayerVehicleByPlate(utils.getPlate(entity))
    if not row.owner then return entity end
    return entity, row
end

lib.callback.register("mri_Qgarage:cb_server:policeImpound.getVehicle", function (src, garage)
    if not isImpoundOfficer(src) then return {} end
    local dataToSend = {}
    -- rows left by releases before the cleanup on take out stay hidden
    local result = MySQL.query.await('SELECT * FROM police_impound WHERE garage = ? AND plate IN (SELECT plate FROM player_vehicles WHERE state = 2)', { garage })
    for _, v in ipairs(result or {}) do
        dataToSend[#dataToSend+1] = {
            citizenid = v.citizenid,
            props = json.decode(v.props or '{}'),
            deformation = json.decode(v.deformation or '{}'),
            plate = v.plate,
            vehicle = v.vehicle,
            owner = v.owner,
            officer = v.officer,
            fine = v.fine,
            paid = v.paid,
            date = v.date,
        }
    end
    return dataToSend
end)

--- What the officer sees before confirming: owner and vehicle name, both from the database
lib.callback.register('mri_Qgarage:cb_server:policeImpound.lookup', function(source, netId)
    if not isImpoundOfficer(source) then return false end
    local entity, row = nearOwnedVehicle(source, netId)
    if not entity then return false, locale('notify.error.not_veh_exist') end
    if not row then return false, locale('notify.error.npc_vehicle') end
    return { plate = row.plate, label = Vehicles.getLabel(row), owner = row.owner.name }
end)

--- The client only picks the fine, the lot and the date; owner, model and props come from the database
lib.callback.register("mri_Qgarage:cb_server:policeImpound.impoundveh", function (source, req)
    if not isImpoundOfficer(source) or type(req) ~= 'table' then return false end

    local entity, row = nearOwnedVehicle(source, req.netId)
    if not entity then return false, locale('notify.error.not_veh_exist') end
    if not row then return false, locale('notify.error.npc_vehicle') end

    local fine = math.floor(tonumber(req.fine) or 0)
    local maxFine = Config.PoliceImpound.maxFine or 1000000
    local releaseAt = math.floor(tonumber(req.date) or 0)
    if fine < 1 or fine > maxFine or not isImpoundLot(req.garage) or releaseAt <= 0 then
        return false, locale('garage.impound_invalid')
    end

    local parked = Entity(entity).state.mriParked
    if parked then QG.parking.forget(parked) end
    exports.qbx_core:DeleteVehicle(entity)

    -- one row per plate: an old release left behind would show the car twice
    MySQL.query.await('DELETE FROM police_impound WHERE plate = ?', { row.plate })
    MySQL.insert.await('INSERT INTO `police_impound` (citizenid, plate, vehicle, props, deformation, owner, officer, date, fine, garage) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', {
        row.owner.citizenid, row.plate, Vehicles.getLabel(row), json.encode(row.mods or {}),
        json.encode(type(req.deformation) == 'table' and req.deformation or {}),
        row.owner.name, fw.getName(source), os.date('%d/%m/%Y', releaseAt), fine, req.garage
    })
    Vehicles.updateVehicleStateImpound(row.plate, 2)
    TriggerEvent('mri_Qgarage:server:vehicleImpounded', source, row.plate, fine, req.garage)
    QG.log('impound', 'impounded', source, { { 'plate', row.plate }, { 'owner', row.owner.name }, { 'price', fine }, { 'garage', req.garage } })
    return true, locale('notify.success.confiscate_vehicle', row.owner.name, req.garage)
end)

--- Days left until the release date set at impound time
lib.callback.register("mri_Qgarage:cb_server:policeImpound.cekDate", function (source, plate)
    if not isImpoundOfficer(source) or type(plate) ~= 'string' then return true, 0 end
    local date = MySQL.scalar.await('SELECT date FROM police_impound WHERE plate = ? LIMIT 1', { plate })
    local d, m, y = tostring(date or ''):match("(%d+)/(%d+)/(%d+)")
    if not d then return true, 0 end
    local day = os.difftime(os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d) }), os.time()) / (24 * 60 * 60)
    return day <= 0, math.ceil(day)
end)

--- The owner only picks how to pay; the server charges and marks it paid
RegisterNetEvent('mri_Qgarage:server:policeImpound.sendBill', function(plate)
    local src = source
    if not isImpoundOfficer(src) or type(plate) ~= 'string' then return end

    local row = MySQL.single.await('SELECT citizenid, fine, paid FROM police_impound WHERE plate = ? LIMIT 1', { plate })
    local fine = row and tonumber(row.fine) or 0
    if not row or row.paid == 1 or fine <= 0 then
        return utils.notify(src, locale('garage.fine_none'), 'error')
    end

    local owner = fw.getPlayerByIdentifier(row.citizenid)
    if not owner then return utils.notify(src, locale('garage.fine_owner_offline'), 'error') end

    local method = lib.callback.await('mri_Qgarage:cb_client:sendFine', owner.source, fine)
    if (method == 'cash' or method == 'bank') and fw.removeMoney(owner.source, method, fine) then
        MySQL.update.await('UPDATE police_impound SET paid = 1 WHERE plate = ?', { plate })
        QG.log('economy', 'fine_paid', owner.source, { { 'plate', plate }, { 'price', fine } })
        utils.notify(owner.source, locale('garage.fine_paid_owner'), 'success')
        utils.notify(src, locale('garage.fine_paid_officer', fw.getName(owner.source), lib.math.groupdigits(fine, '.')), 'success')
    else
        if method then utils.notify(owner.source, locale(method == 'bank' and 'notify.error.not_enough_bank' or 'notify.error.not_enough_cash'), 'error') end
        utils.notify(src, locale('garage.fine_unpaid_officer', fw.getName(owner.source)), 'error')
    end
end)
