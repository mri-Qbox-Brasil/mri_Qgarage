if Config.RadialMenu ~= "qb" then return end

radFunc = {}
local radaial = {}

---@param data RadialData
function radFunc.create(data)
    local id = data.id:gsub("%s+", "")
    radaial[id] = exports['qb-radialmenu']:AddOption({
        id = id,
        title = data.label,
        icon = data.icon == "parking" and "square-parking" or data.icon,
        type = 'client',
        event = data.event,
        garage = data.args,
        shouldClose = true
    }, radaial[id])
    return radaial[id]
end

---@param id string
function radFunc.remove(id)
    if radaial[id] then
        exports['qb-radialmenu']:RemoveOption(radaial[id])
    end
end


-- qb-radialmenu fires client options with TriggerEvent, so these stay local events
---@param self table
AddEventHandler("mri_Qgarage:radial:open", function (self)
    if not cache.vehicle then
        QG.garage.open(self.garage)
    end
end)

---@param self table
AddEventHandler("mri_Qgarage:radial:store", function (self)
    QG.garage.store(self.garage)
end)

AddEventHandler('mri_Qgarage:radial:park', function()
    QG.parking.park()
end)

AddEventHandler('mri_Qgarage:radial:open_policeimpound', function(self)
    if not cache.vehicle then
        QG.impound.open(self.garage)
    end
end)
