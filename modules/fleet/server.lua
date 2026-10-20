--- Fleet of job garages: service cars without an owner, one out per player, back to the fleet when stored
QG.fleet = {}

local out = {} ---@type table<number, {entity: number, plate: string}>

local function carkeys()
    return GetResourceState('mri_Qcarkeys') == 'started'
end

---@return {model: string, grade: integer, plate: string}?
function QG.fleet.entry(gz, model)
    for _, e in ipairs(utils.fleetOf(gz.vehicles)) do
        if e.model == model then return e end
    end
end

--- The grade a fleet car asks for, in a job the garage lists; garages without a job only check access
function QG.fleet.allowed(src, gz, e)
    if e.grade <= 0 or not gz.job then return true end
    local player = fw.getPlayer(src)
    return utils.fleetGrade(gz.job, player and player.job) >= e.grade
end

local LETTERS <const> = 'ABCDEFGHJKLMNPQRSTUVWXYZ'

local function letter()
    local i = math.random(1, #LETTERS)
    return LETTERS:sub(i, i)
end

--- Plate starting with the fleet prefix, random without one; known before the car exists, so the key comes first
---@return string
function QG.fleet.plate(prefix)
    local plate
    for _ = 1, 5 do
        if prefix ~= '' then
            local digits = 8 - #prefix
            plate = prefix .. ('%0' .. digits .. 'd'):format(math.random(0, 10 ^ digits - 1))
        else
            plate = ('%02d%s%s%s%03d'):format(math.random(0, 99), letter(), letter(), letter(), math.random(0, 999))
        end
        if not MySQL.scalar.await('SELECT 1 FROM player_vehicles WHERE plate = ?', { plate }) then return plate end
    end
    return plate
end

--- Temporary key of a fleet car; mri_Qcarkeys checks it the moment the player sits
function QG.fleet.giveKeys(src, plate)
    if carkeys() then
        exports.mri_Qcarkeys:GiveTempKeys(src, plate)
    else
        TriggerClientEvent('vehiclekeys:client:SetOwner', src, plate)
    end
end

--- Takes back the car this player has out, with its keys
function QG.fleet.recall(src)
    local car = out[src]
    out[src] = nil
    if not car then return end
    if DoesEntityExist(car.entity) and Entity(car.entity).state.mriFleet then exports.qbx_core:DeleteVehicle(car.entity) end
    if carkeys() then pcall(exports.mri_Qcarkeys.RemoveTempKeys, exports.mri_Qcarkeys, src, car.plate) end
end

--- A fleet car just spawned for this player (key already given): mark it as fleet and as theirs
function QG.fleet.handOut(src, entity, garage, plate)
    Entity(entity).state:set('mriFleet', garage, true)
    out[src] = { entity = entity, plate = plate }
end

--- Stored back in the garage: whoever had it out no longer holds it
function QG.fleet.returned(entity)
    for src, car in pairs(out) do
        if car.entity == entity then
            out[src] = nil
            if carkeys() then pcall(exports.mri_Qcarkeys.RemoveTempKeys, exports.mri_Qcarkeys, src, car.plate) end
        end
    end
end

AddEventHandler('playerDropped', function()
    QG.fleet.recall(source)
end)
