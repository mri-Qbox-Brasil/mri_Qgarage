local psHousing = GetResourceState("ps-housing") ~= "missing"
local qbHousing = GetResourceState("qb-houses") ~= "missing"    
local qsHousing = GetResourceState("qs-housing") ~= "missing"    
local isServer = IsDuplicityVersion()

local lasthouse = nil
local houseZone = {}
local isOwner = false


--- for qb-houses or ps-housing
if qbHousing or psHousing or qsHousing then
    RegisterNetEvent('qb-garages:client:setHouseGarage', function(house, hasKey)
        local HG = Config.HouseGarages[house]
        if not HG then return end
        if lasthouse == house then return end
        
        if lasthouse then
            houseZone[lasthouse]:remove()
        end
        
        if hasKey and HG.takeVehicle?.x then
            local coords = HG.takeVehicle
            local label = HG.label
            local spawnloc = vec4(coords.x, coords.y, coords.z, coords.w)
            houseZone[house] = lib.zones.sphere({
                coords = spawnloc.xyz,
                radius = 4,
                inside = function ()
                    if IsControlJustPressed(0, 38) and isOwner then
    
                        ---@class GarageVehicleData
                        local args = {
                            garage = label,
                            type = {'car', 'motorcycle', 'cycles'},
                            spawnpoint = spawnloc,
                            ignoreDist = true
                        }
    
                        if cache.vehicle then
                            return exports.mri_Qgarage:storeVehicle(args)
                        end
    
                        exports.mri_Qgarage:openMenu(args)
                    end
                end,
                onEnter = function ()
                    isOwner = lib.callback.await('mri_Qgarage:cb_server:getOwnedHouse', false, house)
                    if not isOwner then return end
                    local dl = ('[E] - %s'):format(label)
                    utils.drawtext('show', dl:upper(), 'warehouse')
                end,
                onExit = function ()
                    isOwner = false
                    utils.drawtext('hide')
                end
            })
            lasthouse = house
        end
    end)
    
    RegisterNetEvent('qb-garages:client:houseGarageConfig', function(garageConfig)
        Config.HouseGarages = garageConfig
        TriggerServerEvent('mri_Qgarage:server:houseGarageConfig', Config.HouseGarages)
    end)
    
    RegisterNetEvent('qb-garages:client:addHouseGarage', function(house, garageInfo)
        Config.HouseGarages[house] = garageInfo
        TriggerServerEvent('mri_Qgarage:server:addHouseGarage', house, garageInfo)
    end)
    
    if psHousing or qsHousing then
        RegisterNetEvent('qb-garages:client:removeHouseGarage', function(house)
            Config.HouseGarages[house] = nil
        end)
    end
    
    if isServer then
        --- check house owner
        lib.callback.register('mri_Qgarage:cb_server:getOwnedHouse', function(src, house)
            local player = fw.getPlayer(src)
            if not player then return false end
            local license = player.license
            local cid = player.citizenid
            local houseKey = false

            if GetResourceState("qb-houses") ~= "missing" then
                -- qb-houses / qbx_houses: the old code wrongly called ps-housing here.
                houseKey = exports['qbx_houses']:hasKey(license, cid, house)
            elseif GetResourceState("ps-housing") ~= "missing" then
                houseKey = exports['ps-housing']:IsOwner(src, house)
            end

            return houseKey and true or false
        end)

        --- Call from qb-phone / housing scripts. Minimal validation — these push
        --- house-garage config server-side; reject anything that isn't the right shape.
        RegisterNetEvent('mri_Qgarage:server:houseGarageConfig', function(data)
            if type(data) ~= "table" then return end
            Config.HouseGarages = data
        end)

        RegisterNetEvent('mri_Qgarage:server:addHouseGarage', function(house, garageInfo)
            if type(house) ~= "string" or type(garageInfo) ~= "table" then return end
            Config.HouseGarages[house] = garageInfo
        end)
    end
end