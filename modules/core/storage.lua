storage = {}

--- Save one garage on top of the server copy, nil data deletes it
---@param label string
---@param data GarageData?
---@param oldLabel string? previous label when renaming
---@return boolean
function storage.SaveGarage(label, data, oldLabel)
    if QG.garagesBroken then
        lib.print.error(('data/garages.json is broken, not saving garage %s over it'):format(label))
        return false
    end
    if oldLabel and oldLabel ~= label then GarageZone[oldLabel] = nil end
    GarageZone[label] = data

    local saved = SaveResourceFile(GetCurrentResourceName(), 'data/garages.json', json.encode(GarageZone, { indent = true }), -1)
    if not saved then
        lib.print.error(('could not write data/garages.json (garage %s)'):format(label))
    end

    TriggerClientEvent('mri_Qgarage:client:syncGarage', -1, label, data, oldLabel)
    return saved
end
