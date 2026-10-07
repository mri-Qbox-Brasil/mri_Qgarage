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
                    exports.mri_Qgarage:openMenu(data.args)
                elseif data.id == "store_veh" then
                    exports.mri_Qgarage:storeVehicle(data.args)
                elseif data.id == "open_garage_pi" then
                    exports.mri_Qgarage:openpoliceImpound(data.args)
                end
            end
        },
    })
end

---@param id string
function radFunc.remove(id)
    lib.removeRadialItem(id)
end
