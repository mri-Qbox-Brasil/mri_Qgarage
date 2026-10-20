if Config.RadialMenu == "qb" then return end

radFunc = {}

---@param data RadialData
function radFunc.create(data)
    lib.addRadialItem({
        {
            id = data.id,
            label = data.label,
            icon = data.icon,
            onSelect = function ()
                if data.id == "open_garage" and not cache.vehicle then
                    QG.garage.open(data.args)
                elseif data.id == "store_veh" then
                    QG.garage.store(data.args)
                elseif data.id == "open_garage_pi" then
                    QG.impound.open(data.args)
                elseif data.id == "park_vehicle" then
                    QG.parking.park()
                end
            end
        },
    })
end

---@param id string
function radFunc.remove(id)
    lib.removeRadialItem(id)
end
