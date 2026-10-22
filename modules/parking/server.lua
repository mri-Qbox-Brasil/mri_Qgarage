--- Street parking: the car stays where the player left it, through restarts, until someone drives it

QG.parking = {}

local MIN_GAP <const> = 3.5 -- meters between two parked cars
local SPAWN_RANGE <const> = 200.0

-- keyed by the real plate (player_vehicles.plate); props.plate is the one on the car, a fake plate included
local rows = {} ---@type table<string, {plate: string, citizenid: string, model: string, props: table, coords: vector4}>
local spawned = {} ---@type table<string, number> plate -> entity
local spawning = {}

--- 2D point in polygon (ray casting), z ignored
local function insidePolygon(point, points)
    local inside, j = false, #points
    for i = 1, #points do
        local a, b = points[i], points[j]
        if (a.y > point.y) ~= (b.y > point.y) and point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x then
            inside = not inside
        end
        j = i
    end
    return inside
end

local function publishEnabled()
    GlobalState['mri_Qgarage:parking'] = QG.settings.get('parking').enabled
end

local function spotOf(row)
    return { plate = row.plate, x = row.coords.x, y = row.coords.y, z = row.coords.z }
end

CreateThread(function()
    while not QG.dbReady do Wait(100) end
    MySQL.query.await([[
        CREATE TABLE IF NOT EXISTS `mri_qgarage_parked` (
          `plate` VARCHAR(50) NOT NULL PRIMARY KEY,
          `citizenid` VARCHAR(50) NOT NULL,
          `model` VARCHAR(60) NOT NULL,
          `props` LONGTEXT DEFAULT NULL,
          `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL, `w` FLOAT NOT NULL,
          `parked_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
          KEY `citizenid` (`citizenid`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
    ]])
    for _, r in ipairs(MySQL.query.await('SELECT * FROM mri_qgarage_parked') or {}) do
        rows[r.plate] = { plate = r.plate, citizenid = r.citizenid, model = r.model, props = json.decode(r.props or '{}') or {}, coords = vec4(r.x, r.y, r.z, r.w) }
        -- players online on a restart asked for the spots before the rows were loaded
        TriggerClientEvent('mri_Qgarage:client:parkedSpot', -1, r.plate, spotOf(rows[r.plate]))
    end
    QG.parking.ready = true
    publishEnabled()
end)

AddEventHandler('mri_Qgarage:server:settingsChanged', function(section)
    if section == 'parking' then publishEnabled() end
end)

---@param plate string
---@return boolean
function QG.parking.isParked(plate)
    return rows[plate] ~= nil
end

---@param plate string
---@return vector3?
function QG.parking.coords(plate)
    local row = rows[plate]
    return row and row.coords.xyz or nil
end

--- The car left the parked state (stored, impounded, driven off): drop the row and the client spot
---@param plate string
function QG.parking.forget(plate)
    if not rows[plate] then return end
    rows[plate], spawned[plate] = nil, nil
    MySQL.query('DELETE FROM mri_qgarage_parked WHERE plate = ?', { plate })
    TriggerClientEvent('mri_Qgarage:client:parkedSpot', -1, plate, nil)
end

--- A parked car changed hands: the limit and the logs count it for the new owner
---@param plate string the real plate or the fake one on the car
function QG.parking.setOwner(plate, citizenid)
    for _, row in pairs(rows) do
        if row.plate == plate or utils.string.trim(row.props.plate or '') == utils.string.trim(plate) then
            row.citizenid = citizenid
            MySQL.update('UPDATE mri_qgarage_parked SET citizenid = ? WHERE plate = ?', { citizenid, row.plate })
            return
        end
    end
end

local function tag(entity, plate)
    spawned[plate] = entity
    Entity(entity).state:set('mriParked', plate, true)
    SetEntityOrphanMode(entity, 2)
    SetVehicleDoorsLocked(entity, 2)
end

lib.callback.register('mri_Qgarage:cb_server:parkedSpots', function()
    local list = {}
    for _, row in pairs(rows) do list[#list + 1] = spotOf(row) end
    return list
end)

--- A player came near a parked car that is not in the world yet (after a restart): create it
RegisterNetEvent('mri_Qgarage:server:nearParked', function(plate)
    local src = source
    local row = type(plate) == 'string' and rows[plate]
    if not row or spawning[plate] then return end
    if spawned[plate] and DoesEntityExist(spawned[plate]) then return end
    if #(GetEntityCoords(GetPlayerPed(src)) - row.coords.xyz) > SPAWN_RANGE then return end

    -- still in the world (the resource restarted): take it back instead of making a second one
    local props = row.props
    props.plate = props.plate or plate
    for _, entity in ipairs(GetAllVehicles()) do
        if utils.getPlate(entity) == utils.string.trim(props.plate) then return tag(entity, plate) end
    end

    spawning[plate] = true
    local ok, netId, entity = pcall(qbx.spawnVehicle, { model = row.model, spawnSource = row.coords, props = props })
    spawning[plate] = nil
    if not ok or not netId then
        return lib.print.warn(('parked %s could not be created: %s'):format(plate, netId))
    end
    if rows[plate] then tag(entity, plate) else exports.qbx_core:DeleteVehicle(entity) end
end)

--- Park the car the player is driving, where it stands
lib.callback.register('mri_Qgarage:cb_server:park', function(src, netId, condition)
    local cfg = QG.settings.get('parking')
    if not cfg.enabled then return false, locale('parking.disabled') end

    local entity = tonumber(netId) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetPedInVehicleSeat(entity, -1) ~= GetPlayerPed(src) then
        return false, locale('notify.error.not_veh_exist')
    end

    local shown = utils.getPlate(entity)
    local owner = MySQL.single.await('SELECT plate, citizenid, vehicle FROM player_vehicles WHERE plate = ? OR fakeplate = ? LIMIT 1', { shown, shown })
    local citizenid = fw.getIdentifier(src)
    if not owner or owner.citizenid ~= citizenid then return false, locale('notify.error.not_owned') end
    local plate = owner.plate

    local mine = 0
    for _, row in pairs(rows) do
        if row.citizenid == citizenid then mine += 1 end
    end
    if cfg.maxPerPlayer > 0 and mine >= cfg.maxPerPlayer then return false, locale('parking.limit', cfg.maxPerPlayer) end

    local coords = GetEntityCoords(entity)
    for _, row in pairs(rows) do
        if #(row.coords.xyz - coords) < MIN_GAP then return false, locale('parking.too_close') end
    end
    for _, zone in ipairs(cfg.zones) do
        if type(zone.points) == 'table' and insidePolygon(coords, zone.points) then return false, locale('parking.no_parking_zone') end
    end
    if cfg.blockInGarageZones then
        for _, gz in pairs(GarageZone) do
            local points = gz.zones and gz.zones.points
            if type(points) == 'table' and insidePolygon(coords, points) then return false, locale('parking.in_garage_zone') end
        end
    end

    local others = QG.otherOccupants(src, entity)
    if #others > 0 then
        if QG.settings.get('store').blockOccupied then return false, locale('notify.error.passengers_inside') end
        for _, player in ipairs(others) do TriggerClientEvent('mri_Qgarage:client:leaveVehicle', player, netId) end
    end

    local props = type(condition) == 'table' and type(condition.mods) == 'table' and condition.mods or {}
    if type(condition) == 'table' then Vehicles.saveCondition(plate, condition) end
    local row = { plate = plate, citizenid = citizenid, model = owner.vehicle, props = props, coords = vec4(coords.x, coords.y, coords.z, GetEntityHeading(entity)) }
    MySQL.insert.await('REPLACE INTO mri_qgarage_parked (plate, citizenid, model, props, x, y, z, w) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', {
        plate, citizenid, owner.vehicle, json.encode(props), row.coords.x, row.coords.y, row.coords.z, row.coords.w,
    })
    rows[plate] = row
    tag(entity, plate)
    TriggerClientEvent('mri_Qgarage:client:parkedSpot', -1, plate, spotOf(row))
    QG.log('parking', 'parked', src, { { 'plate', plate } })
    return true
end)

--- Whoever takes the wheel of a parked car takes it out of the parked state (the owner with the key, or a thief)
RegisterNetEvent('mri_Qgarage:server:unpark', function(netId)
    local src = source
    local entity = tonumber(netId) and NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 or not DoesEntityExist(entity) or GetPedInVehicleSeat(entity, -1) ~= GetPlayerPed(src) then return end
    local plate = Entity(entity).state.mriParked
    if not plate or not rows[plate] then return end

    local isOwner = rows[plate].citizenid == fw.getIdentifier(src)
    Entity(entity).state:set('mriParked', nil, true)
    QG.parking.forget(plate)
    QG.log('parking', isOwner and 'unparked' or 'unparked_other', src, { { 'plate', plate } })
end)

exports('IsPlateParked', QG.parking.isParked)

--- Parked cars of one citizen: {plate, model, coords}
exports('GetParkedVehicles', function(citizenid)
    local list = {}
    for _, row in pairs(rows) do
        if row.citizenid == citizenid then list[#list + 1] = { plate = row.plate, model = row.model, coords = row.coords } end
    end
    return list
end)
