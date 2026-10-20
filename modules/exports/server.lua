--- Server exports for other resources (housing, police, jobs)

---@param plate string
---@return table? row
local function vehicleRow(plate)
    if type(plate) ~= 'string' then return end
    return MySQL.single.await('SELECT plate, fakeplate, garage, state FROM player_vehicles WHERE plate = ? OR fakeplate = ? LIMIT 1', { plate, plate })
end

--- Out of the garage: driving, parked on the street or lost (state 0)
exports('IsVehicleOut', function(plate)
    local row = vehicleRow(plate)
    return row and row.state == 0 or false
end)

exports('IsVehicleImpounded', function(plate)
    local row = vehicleRow(plate)
    return row and row.state == 2 or false
end)

---@return string? garage
exports('GetVehicleGarage', function(plate)
    local row = vehicleRow(plate)
    return row and row.garage or nil
end)

--- Removes the car from the world (if it is there) and stores it, in its garage or in the given one
---@param plate string
---@param garage string?
---@return boolean
exports('ReturnVehicleToGarage', function(plate, garage)
    local row = vehicleRow(plate)
    if not row or row.state == 2 then return false end
    if garage ~= nil and not GarageZone[garage] then return false end

    for _, entity in ipairs(GetAllVehicles()) do
        local p = utils.getPlate(entity)
        if p and (p == row.plate or p == row.fakeplate) then exports.qbx_core:DeleteVehicle(entity) end
    end
    QG.parking.forget(row.plate)
    return Vehicles.updateVehicleState(row.plate, 1, garage or row.garage)
end)
