if not Config.UsePoliceImpound then return end

--- Server-side authorization: is this player allowed to operate the police
--- impound? Mirrors Config.PoliceImpound.Target.groups (job -> minimum grade).
--- The client target already hides the option, but the server must re-check —
--- a cheater can fire these events/callbacks directly.
function isImpoundOfficer(src)
    local groups = Config.PoliceImpound and Config.PoliceImpound.Target and Config.PoliceImpound.Target.groups
    if not groups then return false end
    local p = fw.getPlayer(src)
    if not p or not p.job then return false end
    local minGrade = groups[p.job.name]
    if minGrade == nil then return false end
    local grade = p.job.grade and (p.job.grade.level or p.job.grade) or 0
    return grade >= minGrade
end

lib.callback.register("mri_Qgarage:cb_server:policeImpound.getVehicle", function (src, garage)
    if not isImpoundOfficer(src) then return {} end
    local dataToSend = {}
    local result = MySQL.query.await("SELECT * FROM police_impound WHERE garage = ?", {garage})
    if result and next(result) then
        for k, v in pairs(result) do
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
    end
    return dataToSend
end)

lib.callback.register("mri_Qgarage:cb_server:policeImpound.impoundveh", function (source, impoundData )
    if not isImpoundOfficer(source) then return false end
    if type(impoundData) ~= "table" or not impoundData.plate then return false end

    -- the officer is rarely the network owner, so the car is deleted here, not on the client
    local entity = tonumber(impoundData.netId) and NetworkGetEntityFromNetworkId(impoundData.netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or utils.getPlate(entity) ~= utils.string.trim(impoundData.plate) then return false end
    if #(GetEntityCoords(GetPlayerPed(source)) - GetEntityCoords(entity)) > 15.0 then return false end
    exports.qbx_core:DeleteVehicle(entity)

    local impounded = MySQL.insert.await('INSERT INTO `police_impound` (citizenid, plate, vehicle, props, deformation, owner, officer, date, fine, garage) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', {
        impoundData.citizenid, impoundData.plate, impoundData.vehicle, json.encode(impoundData.prop), json.encode(impoundData.deformation or {}), impoundData.owner, impoundData.officer, os.date('%d/%m/%Y', impoundData.date), impoundData.fine, impoundData.garage
    })
    return Vehicles.updateVehicleStateImpound(impoundData.plate, 2)
end)

lib.callback.register("mri_Qgarage:cb_server:policeImpound.cekDate", function (_, date )
    if type(date) ~= "string" then return true, 0 end
    local d, m, y = date:match("(%d+)/(%d+)/(%d+)")
    if not d then return true, 0 end
    local targetDate = { year = tonumber(y), month = tonumber(m), day = tonumber(d) }
    -- Proper numeric date diff (the old code compared dd/mm/yyyy as STRINGS, so the
    -- confiscation deadline could be bypassed — e.g. "04/07" >= "01/08" was true).
    local day = os.difftime(os.time(targetDate), os.time()) / (24 * 60 * 60)
    return day <= 0, math.ceil(day)
end)

--- events
RegisterNetEvent('mri_Qgarage:server:policeImpound.sendBill', function( citizenid, fine, plate )
    if GetInvokingResource() then return end
    if not isImpoundOfficer(source) then return end
    fine = tonumber(fine)
    if not fine or fine <= 0 then return end
    local Player = fw.getPlayerByIdentifier(citizenid)
    if not Player then return end
    local paid = lib.callback.await("mri_Qgarage:cb_client:sendFine", Player.source, fine)
    if paid then MySQL.update("UPDATE police_impound SET paid = 1 WHERE plate = ?", { plate }) end
end)