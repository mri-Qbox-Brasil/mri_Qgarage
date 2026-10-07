vehFunc = {}

--- Get Vehicle Info By Plate
---@param plate string
function vehFunc.getVehicleInfoByPlate(plate)
    local vehInfo = lib.callback.await('mri_Qgarage:cb_server:getVehicleInfoByPlate', false, plate)
    return vehInfo and next(vehInfo) and vehInfo or false 
end

--- Get Outside Vehicle By Plate
---@param plate any
---@return integer | boolean
function vehFunc.getOutsideVehicleByPlate(plate)
    local Vehicles = GetGamePool("CVehicle")
    for i=1, #Vehicles do
        local entity = Vehicles[i]
        local Exist = DoesEntityExist(entity)
        local Dead = IsEntityDead(entity)
        
        if Dead then
            SetEntityAsMissionEntity(entity, true, true)
            DeleteEntity(entity)
        end

        if Exist and not Dead then
            local vP = utils.getPlate(entity)
            if vP == plate then
                return entity
            end
        end
    end
    return false
end

--- Track Vehicle By Plate
---@param plate any
---@param garage string
function vehFunc.trackVehicleByPlate(plate, garage, setPoint)
    local coords = lib.callback.await("mri_Qgarage:cb_server:getoutsideVehicleCoords", false, plate, garage)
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

--- Get Vehicle Properties
---@param vehicle string | integer
function vehFunc.getVehicleProperties(vehicle)
    return lib.getVehicleProperties(vehicle)
end

---@param vehicle string | integer
---@param props table
function vehFunc.setVehicleProperties(vehicle, props)
    return lib.setVehicleProperties(vehicle, props)
end

--- exports
exports('trackveh', vehFunc.trackVehicleByPlate)
exports('getvehForPhone', vehFunc.getPlayerVehiclesForPhone)
