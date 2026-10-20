QG.blips = {}

local GarageBlip = {} ---@type table<string, integer>

--- Refresh Blip
---@param data table <string, GarageData>
function QG.blips.refresh ( data )
    data = data or GarageZone
    if not data or type(data) ~= "table" then return end
    if GarageBlip and next(GarageBlip) then
        for k,v in pairs(GarageBlip) do
            if DoesBlipExist(v) then
                RemoveBlip(v)
            end
        end
    end

    GarageBlip = {}
    for k, v in pairs(data) do
        -- a garage of chosen players only shows on their map
        if v.blip and (type(v.owners) ~= 'table' or v.owners[fw.player.citizenid]) then
            local location ---@as vector3
            local points = v.zones.points
           
            if type(points) == 'table' then
                for i=1, #points do
                    location = points[i]
                end
            end

            GarageBlip[k] = AddBlipForCoord(location.x, location.y, location.z)
            SetBlipSprite(GarageBlip[k], v.blip.type)
            SetBlipScale(GarageBlip[k], 0.9)
            SetBlipColour(GarageBlip[k], v.blip.color)
            SetBlipDisplay(GarageBlip[k], 4)
            SetBlipAsShortRange(GarageBlip[k], true)
            BeginTextCommandSetBlipName("STRING")
            AddTextComponentString(v.blip.label or k)
            EndTextCommandSetBlipName(GarageBlip[k])
        end
    end
end