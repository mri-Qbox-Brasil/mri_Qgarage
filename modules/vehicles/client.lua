vehFunc = {}

--- Track Vehicle By Plate
---@param plate any
---@param garage string
function vehFunc.trackVehicleByPlate(plate, garage, setPoint)
    local coords = lib.callback.await("mri_Qgarage:cb_server:getoutsideVehicleCoords", false, plate, garage)
    if not coords and garage then
        -- house garages live only on the client (sent by the housing script)
        for _, house in pairs(Config.HouseGarages) do
            local tv = house.label == garage and house.takeVehicle
            if tv and tv.x then coords = vec3(tv.x, tv.y, tv.z) break end
        end
    end
    if not coords then return false end
    if setPoint then
        SetNewWaypoint(coords.x, coords.y)
    end
    return true
end

--- Get Players Vehicle For Phone
---@return table
function vehFunc.getPlayerVehiclesForPhone()
    return lib.callback.await('mri_Qgarage:cb_server:GetPlayerVehiclesForPhone')
end

--- exports
exports('trackveh', vehFunc.trackVehicleByPlate)
exports('getvehForPhone', vehFunc.getPlayerVehiclesForPhone)
