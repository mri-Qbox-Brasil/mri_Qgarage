--- Garage admin panel (standalone via /admingarage, or the mri_Qadmin plugin tab).
--- Every edit runs on a copy of the garage and is saved through the server; the local
--- data and the toast follow the server's answer, so the panel never shows an unsaved edit.
local spawnPoint = require 'modules.admin.spawnpoint'
local pedcreator = require 'modules.admin.pedcreator'
local Ghost = require 'modules.lib.ghost'

--- Internal UI toast (React ToastProvider): ox_lib notifications may not render when the
--- panel runs embedded inside mri_Qadmin
local function adminToast(message, type)
    SendNUIMessage({ action = 'toast', type = type or 'success', message = message })
end

local function prettyKey(k)
    return (k:gsub('_', ' '):gsub('(%a)([%w]*)', function(a, b) return a:upper() .. b end))
end

local function buildAdminPayload()
    local garages = {}
    for k, v in pairs(GarageZone) do
        local typeString = "car"
        if type(v.type) == "table" then
            typeString = table.concat(v.type, ", ")
        elseif type(v.type) == "string" then
            typeString = v.type
        end

        garages[#garages + 1] = {
            label = k,
            type = typeString,
            impound = v.impound,
            shared = v.shared,
            hasJob = v.job ~= nil,
            hasGang = v.gang ~= nil,
            jobDict = type(v.job) == 'string' and { [v.job] = 0 } or v.job or {},
            gangDict = type(v.gang) == 'string' and { [v.gang] = 0 } or v.gang or {},
            hideJob = v.impound or v.gang and true or false,
            hideGang = v.impound or v.job and true or false,
            vehicles = v.vehicles or {},
            spawnPoints = v.spawnPoint or {},
            spawnPointVehicles = v.spawnPointVehicle or {},
            interiors = (type(v.interiors) == 'table' and v.interiors) or {},
            requireInterior = v.requireInterior or false,
            marker = v.marker or false,
            hasEnterPoint = v.enterPoint ~= nil,
            hasExitPoint = v.exitPoint ~= nil,
            hasCameraPoint = v.cameraPoint ~= nil,
            hasExitCameraPoint = v.exitCameraPoint ~= nil
        }
    end
    table.sort(garages, function(a, b) return a.label < b.label end)

    -- full interior catalog: picker label/value plus the details the interior tab edits
    local interiors = {}
    for k, v in pairs(Interiors) do
        local s = v.insideSpawn
        interiors[#interiors + 1] = {
            value = k,
            label = v.label or prettyKey(k),
            price = v.price or 0,
            tier = v.tier or 'basic',
            buyable = v.buyable == true,
            ipl = v.ipl or nil,
            insideSpawn = s and { x = s.x, y = s.y, z = s.z, w = s.w } or nil,
        }
    end
    table.sort(interiors, function(a, b) return a.label < b.label end)

    local groupsList = {}
    for _, g in ipairs(fw.getBaseGroups(false) or {}) do
        groupsList[#groupsList + 1] = { value = g.value, label = g.label, grades = g.grades or {} }
    end

    local vehiclesList = {}
    for _, v in pairs(QBCore.Shared.Vehicles or {}) do
        vehiclesList[#vehiclesList + 1] = { label = v.name, value = v.model }
    end
    table.sort(vehiclesList, function(a, b) return a.label < b.label end)

    return {
        garages = garages,
        interiors = interiors,
        interiorsEnabled = Config.Interior and Config.Interior.enable == true,
        groups = groupsList,
        serverVehicles = vehiclesList,
    }
end

--- Open the admin panel standalone (/admingarage), also used to bring it back after a world tool
local function listGarage()
    local payload = buildAdminPayload()
    payload.action = 'openUI'
    payload.isAdmin = true
    payload.tab = 'criar-garagem'
    SetNuiFocus(true, true)
    SendNUIMessage(payload)
end

--- Push fresh data to the panel without touching focus or visibility (standalone and embedded)
local function refreshAdminPanel()
    local payload = buildAdminPayload()
    payload.action = 'refreshAdmin'
    SendNUIMessage(payload)
end

--- World tools need the game: hide the panel, run the tool, bring the panel back
---@param fn fun()
local function inWorld(fn)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'closeUI' })
    CreateThread(function()
        local ok, err = pcall(fn)
        if not ok then lib.print.error(err) end
        listGarage()
    end)
end

--- Save a whole garage through the server and tell the panel how it went
---@param opts {create: boolean?, oldLabel: string?}?
---@return boolean
local function saveGarage(label, data, okMsg, opts)
    local ok, err = QG.zones.save(label, data, opts)
    adminToast(ok and okMsg or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    return ok
end

--- Change one existing garage: the edit runs on a copy, which is saved only if the server takes it
---@param edit fun(g: GarageData): boolean? return false to skip saving
---@return boolean
local function editGarage(label, edit, okMsg)
    if not GarageZone[label] then
        adminToast(locale('garage.garage_not_found'), 'error')
        return false
    end
    local copy = lib.table.deepclone(GarageZone[label])
    if edit(copy) == false then return false end
    return saveGarage(label, copy, okMsg)
end

--- Teleport to a point. Forces the destination collision to stream in before unfreezing,
--- so the ped doesn't fall through unloaded terrain when the target is far away.
local function teleportToLocation(coords)
    local ent = cache.vehicle or cache.ped

    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(50) end

    FreezeEntityPosition(ent, true)
    -- a bit above the target first, so we don't spawn embedded in geometry
    SetPedCoordsKeepVehicle(cache.ped, coords.x, coords.y, coords.z + 3.0)

    local tries = 0
    while not HasCollisionLoadedAroundEntity(cache.ped) and tries < 200 do
        RequestCollisionAtCoord(coords.x, coords.y, coords.z)
        Wait(25)
        tries = tries + 1
    end

    -- the stored zone Z is often slightly below the surface: snap to the real ground
    for _ = 1, 20 do
        local found, groundZ = GetGroundZFor_3dCoord(coords.x, coords.y, coords.z + 10.0, false)
        if found and groundZ and groundZ ~= 0.0 then
            SetPedCoordsKeepVehicle(cache.ped, coords.x, coords.y, groundZ + 0.5)
            break
        end
        Wait(25)
    end

    FreezeEntityPosition(ent, false)
    DoScreenFadeIn(500)
end

--- Draw a zone in the world; nil when the admin cancels
---@return OxZone?
local function drawZone()
    local p = promise.new()
    -- The drawer lives in mri_Qbox so every MRI resource draws zones the same way; 4 m tall from 1 m under the floor keeps the old feet-height centre.
    local ok, started = pcall(function()
        return exports.mri_Qbox:DrawZone({ thickness = 4.0, below = 1.0, title = locale('createzone.title') }, function(z) p:resolve(z or false) end)
    end)
    if not ok or not started then
        utils.notify(locale('createzone.unavailable'), 'error')
        return nil
    end
    local z = Citizen.Await(p)
    if not z then return nil end
    local points = {}
    for i, pt in ipairs(z.points) do points[i] = vec3(pt.x, pt.y, pt.z) end
    return { points = points, thickness = z.thickness }
end

--- Job / gang access: {name = minGrade}; an old single-name rule becomes {name = 0}
local function setAccess(g, field, action, payload)
    local rule = g[field]
    if type(rule) == 'string' then rule = { [rule] = 0 } end
    rule = rule or {}
    if action == 'add' then
        for _, e in ipairs(type(payload.entries) == 'table' and payload.entries or {}) do
            if type(e.name) == 'string' and e.name ~= '' then rule[e.name] = math.max(math.floor(tonumber(e.grade) or 0), 0) end
        end
    elseif action == 'delete' and type(payload.name) == 'string' then
        rule[payload.name] = nil
    end
    g[field] = next(rule) and rule or nil
end

local POINT_FIELDS <const> = {
    enter = 'enterPoint', exit = 'exitPoint', camera = 'cameraPoint', exitCamera = 'exitCameraPoint',
    clearEnter = 'enterPoint', clearExit = 'exitPoint', clearCamera = 'cameraPoint', clearExitCamera = 'exitCameraPoint',
}

--- Garage actions that need the world (the panel hides while they run)
local worldActions = {}

function worldActions.captureCoords(k, form)
    local createdZones = drawZone()
    if not createdZones then return end
    local sp = form.slots and spawnPoint.create(createdZones, false, nil, form.type) or nil
    SendNUIMessage({
        action = "coordsCaptured",
        coords = ("%.2f, %.2f, %.2f"):format(createdZones.points[1].x, createdZones.points[1].y, createdZones.points[1].z),
        zones = createdZones,
        spawnPoints = sp and sp.c,
        spawnPointVehicles = sp and sp.v,
    })
end

function worldActions.changeLocation(k)
    local createdZones = drawZone()
    if not createdZones then return end
    editGarage(k, function(g) g.zones = createdZones end, locale("notify.admin.success_changelocation"))
end

function worldActions.teleport(k)
    local points = GarageZone[k].zones and GarageZone[k].zones.points
    if not points or not points[1] then return adminToast(locale('garage.garage_loc_notfound'), "error") end
    teleportToLocation(points[1])
end

function worldActions.setGaragePoint(k, data)
    local field = POINT_FIELDS[data.which]
    local v = GarageZone[k]
    local pose
    if data.which == 'camera' or data.which == 'exitCamera' then
        pose = Ghost.placeCamera({ initial = v[field] })
    else
        local ex = v[field]
        pose = Ghost.placePoint({
            model = (type(v.spawnPointVehicle) == 'table' and v.spawnPointVehicle[1]) or 'kuruma',
            initial = ex and vec4(ex.x, ex.y, ex.z, ex.w or 0.0) or nil
        })
        pose = pose and { x = pose.x, y = pose.y, z = pose.z, w = pose.w }
    end
    if pose then editGarage(k, function(g) g[field] = pose end, locale('garage.point_set')) end
end

--- Garage actions that stay in the panel
local panelActions = {}

function panelActions.delete(k)
    saveGarage(k, nil, locale("notify.admin.success_deleted", k))
end

function panelActions.saveBlip(k, data)
    editGarage(k, function(g)
        g.blip = { type = tonumber(data.type) or 357, color = tonumber(data.color) or 3, label = data.label }
    end, locale("notify.admin.success_editblip"))
end

function panelActions.removeBlip(k)
    editGarage(k, function(g) g.blip = nil end, locale("notify.admin.success_deletedBlip"))
end

function panelActions.changeLabel(k, data)
    local newLabel = type(data.newLabel) == 'string' and utils.string.trim(data.newLabel) or ''
    if newLabel == '' then return adminToast(locale('garage.garage_name_invalid'), "error") end
    if newLabel == k then return end
    saveGarage(newLabel, lib.table.deepclone(GarageZone[k]), locale("notify.admin.success_changelabel", newLabel), { oldLabel = k })
end

function panelActions.setInterior(k, data)
    editGarage(k, function(g)
        g.interiors = type(data.interiors) == 'table' and next(data.interiors) and data.interiors or nil
    end, locale('garage.interiors_updated'))
end

function panelActions.setRequireInterior(k, data)
    editGarage(k, function(g) g.requireInterior = data.value == true or nil end, locale('garage.interiors_updated'))
end

function panelActions.setMarker(k, m)
    editGarage(k, function(g)
        if m.enabled and QG.markers.types[tonumber(m.type)] then
            local color = type(m.color) == 'string' and m.color:match('^#%x%x%x%x%x%x$') or ''
            g.marker = { type = tonumber(m.type), color = color, size = math.min(math.max(tonumber(m.size) or 1.0, 0.3), 3.0) }
        else
            g.marker = nil
        end
    end, locale('garage.marker_saved'))
end

--- Who got or lost access, for the toast
local function accessNames(data)
    if data.name then return data.name end
    local names = {}
    for _, e in ipairs(type(data.entries) == 'table' and data.entries or {}) do names[#names + 1] = e.name end
    return table.concat(names, ', ')
end

function panelActions.jobOptions(k, data)
    editGarage(k, function(g) setAccess(g, 'job', data.jobAction, data) end,
        locale(data.jobAction == 'add' and 'notify.admin.success_added_access' or 'notify.admin.success_deleted_access', accessNames(data)))
end

function panelActions.gangOptions(k, data)
    editGarage(k, function(g) setAccess(g, 'gang', data.gangAction, data) end,
        locale(data.gangAction == 'add' and 'notify.admin.success_added_access' or 'notify.admin.success_deleted_access', accessNames(data)))
end

function panelActions.setSpawnPoints(k, data)
    editGarage(k, function(g)
        g.spawnPoint = type(data.spawnPoints) == 'table' and data.spawnPoints or {}
        g.spawnPointVehicle = type(data.vehicleSpawns) == 'table' and data.vehicleSpawns or {}
    end, locale('garage.spawns_updated'))
end

function panelActions.setVehicles(k, data)
    editGarage(k, function(g)
        g.vehicles = type(data.vehicles) == 'table' and next(data.vehicles) and data.vehicles or nil
    end, locale('garage.veh_list_updated'))
end

RegisterNUICallback('actionGarage', function(data, cb)
    local action, k = data.action, data.garageLabel
    local payload = type(data.data) == 'table' and data.data or {}

    if action == 'captureCoords' then
        inWorld(function() worldActions.captureCoords(k, payload) end)
        return cb(1)
    end

    if not GarageZone[k] then
        adminToast(locale('garage.garage_not_found'), 'error')
        return cb(0)
    end

    if action == 'setGaragePoint' then
        local field = POINT_FIELDS[payload.which]
        if not field then return cb(0) end
        if payload.which:sub(1, 5) == 'clear' then
            editGarage(k, function(g) g[field] = nil end, locale('garage.point_set'))
            refreshAdminPanel()
        else
            inWorld(function() worldActions.setGaragePoint(k, payload) end)
        end
        return cb(1)
    end

    if worldActions[action] then
        inWorld(function() worldActions[action](k, payload) end)
        return cb(1)
    end

    if panelActions[action] then panelActions[action](k, payload) end
    refreshAdminPanel()
    cb(1)
end)

--- New garage from the "Nova garagem" form. Answers { ok } when it was saved here, or { pending }
--- when it needs the world first (zone, NPC or slots), where the panel comes back once done
RegisterNUICallback('createGarage', function(form, cb)
    local label = type(form) == 'table' and type(form.label) == 'string' and utils.string.trim(form.label) or ''
    if label == '' then
        adminToast(locale('garage.inform_name'), 'error')
        return cb({ ok = false })
    end
    if GarageZone[label] then
        adminToast(locale('garage.garage_exists'), 'error')
        return cb({ ok = false })
    end

    local vehTypes = type(form.type) == 'table' and form.type or { 'car' }
    local tPed = form.openType == 'targetped'
    local hasSlots = type(form.spawnPoints) == 'table' and next(form.spawnPoints) ~= nil

    local function build(createdZones, sp, interaction)
        return {
            type = vehTypes,
            zones = createdZones,
            impound = form.impound == true,
            shared = form.shared == true,
            interiors = type(form.interior) == 'string' and { form.interior } or nil,
            spawnPoint = sp and sp.c,
            spawnPointVehicle = sp and sp.v,
            interaction = interaction,
        }
    end

    local needsWorld = not form.zones or tPed or (form.slots and not hasSlots)
    if not needsWorld then
        local sp = hasSlots and { c = form.spawnPoints, v = form.spawnPointVehicles } or nil
        local ok = saveGarage(label, build(form.zones, sp, form.openType), locale("notify.admin.success_create", label:upper()), { create = true })
        refreshAdminPanel()
        return cb({ ok = ok })
    end

    cb({ ok = true, pending = true })
    inWorld(function()
        local createdZones = form.zones or drawZone()
        if not createdZones then return end

        local sp = hasSlots and { c = form.spawnPoints, v = form.spawnPointVehicles } or nil
        if not sp and form.slots then
            sp = spawnPoint.create(createdZones, false, nil, vehTypes) or nil
        end

        local interaction = form.openType
        if tPed then
            interaction = pedcreator.start(createdZones)
            if not interaction then return adminToast(locale('garage.creation_cancelled'), 'error') end
            -- the NPC hands the car out at a spot: one is required
            sp = sp or spawnPoint.create(createdZones, true, nil, vehTypes) or nil
            if not sp then return adminToast(locale('garage.creation_cancelled'), 'error') end
        end

        saveGarage(label, build(createdZones, sp, interaction), locale("notify.admin.success_create", label:upper()), { create = true })
    end)
end)

-- Spawn points
RegisterNUICallback('selectSpawnPoint', function(data, cb)
    cb({})
    local v = data and GarageZone[data.garage]
    local point = v and v.spawnPoint and v.spawnPoint[tonumber(data.index)]
    if not point then return end
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    CreateThread(function() teleportToLocation(point) end)
end)

RegisterNUICallback('editSpawnPoint', function(data, cb)
    cb({})
    local k = data and data.garage
    local v = k and GarageZone[k]
    if not v then return end
    inWorld(function()
        local pr = spawnPoint.create(v.zones, true, { c = v.spawnPoint or {}, v = v.spawnPointVehicle or {} }, v.type)
        if pr then
            editGarage(k, function(g)
                g.spawnPoint = pr.c
                g.spawnPointVehicle = pr.v
            end, locale('garage.spawns_set'))
        end
    end)
end)

--- Embedded mode (mri_Qadmin iframe): no Lua open push there, the panel pulls the data
RegisterNUICallback('adminGetPanelData', function(_, cb)
    cb(buildAdminPayload())
end)

--- Interiors

--- Admin: test an interior in-game, the panel closes and the player walks into it
RegisterNUICallback('testInterior', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    if data and data.interior then
        QG.interior.preview(data.interior)
    end
    cb(1)
end)

--- Admin: current position, for "use my position" on interior coords
RegisterNUICallback('adminGetMyCoords', function(_, cb)
    local c = GetEntityCoords(cache.ped)
    cb({
        x = math.floor(c.x * 1000) / 1000,
        y = math.floor(c.y * 1000) / 1000,
        z = math.floor(c.z * 1000) / 1000,
        w = math.floor(GetEntityHeading(cache.ped) * 100) / 100,
    })
end)

--- The server applies and syncs interior edits to everyone (this client included)
RegisterNUICallback('saveInterior', function(data, cb)
    cb(1)
    if type(data) ~= 'table' or not data.key then return end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:saveInterior', false, data)
    adminToast(ok and locale('garage.interior_saved') or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    refreshAdminPanel()
end)

RegisterNUICallback('deleteInterior', function(data, cb)
    cb(1)
    if type(data) ~= 'table' or not data.key then return end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:deleteInterior', false, data.key)
    adminToast(ok and locale('garage.interior_removed') or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    refreshAdminPanel()
end)

RegisterNetEvent("mri_Qgarage:client:garagelist", listGarage)
