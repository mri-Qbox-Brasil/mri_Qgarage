--- Garage admin panel (standalone via /admingarage, or the mri_Qadmin plugin tab).
--- Every edit runs on a copy of the garage and is saved through the server; the local
--- data and the toast follow the server's answer, so the panel never shows an unsaved edit.
local spawnPoint = require 'modules.admin.spawnpoint'
local pedcreator = require 'modules.admin.pedcreator'
local circleZone = require 'modules.admin.circlezone'
local polyZone = require 'modules.admin.polyzone'
local Ghost = require 'modules.lib.ghost'
local FleetLook = require 'modules.fleet.look'

local PLUGIN_ID <const> = 'garage'

--- The NUI call being answered, per coroutine: inside the mri_Qadmin iframe SendNUIMessage never
--- arrives (it goes to this resource's own page), so its messages ride back in the answer
local replies = {} ---@type table<thread, {events: table[], refresh: boolean?}>

--- A message for the panel: in the answer of the call running now, else straight to the page
local function emit(message)
    local reply = replies[coroutine.running()]
    if reply then
        reply.events[#reply.events + 1] = message
    else
        SendNUIMessage(message)
    end
end

--- Toast inside the panel (React ToastProvider)
local function adminToast(message, type)
    emit({ action = 'toast', type = type or 'success', message = message })
end

local function prettyKey(k)
    return (k:gsub('_', ' '):gsub('(%a)([%w]*)', function(a, b) return a:upper() .. b end))
end

--- Garage vehicle type of a shared vehicle, by its game type (a police bike is 'emergency' but a bike)
local KIND_BY_TYPE <const> = { bike = 'motorcycle', boat = 'boat', submarine = 'boat', heli = 'helicopter', plane = 'planes' }
local function vehicleKind(v)
    if v.category == 'cycles' then return 'cycles' end
    return KIND_BY_TYPE[v.type] or 'car'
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
            types = type(v.type) == 'table' and v.type or { v.type or 'car' },
            impound = v.impound,
            shared = v.shared,
            hasJob = v.job ~= nil,
            hasGang = v.gang ~= nil,
            jobDict = type(v.job) == 'string' and { [v.job] = 0 } or v.job or {},
            gangDict = type(v.gang) == 'string' and { [v.gang] = 0 } or v.gang or {},
            hideJob = v.impound or v.gang and true or false,
            hideGang = v.impound or v.job and true or false,
            vehicles = utils.fleetOf(v.vehicles),
            fleetLook = v.fleetLook == true,
            fleetMode = utils.fleetOwned(v) and 'owned' or nil,
            fleetPlate = (utils.fleetPlateSaved(v)),
            fleetPlateAuto = utils.fleetJobPrefix(v.job),
            fleetNumbered = select(2, utils.fleetPlateSaved(v)),
            points = v.zones and v.zones.points or {},
            spawnPoints = v.spawnPoint or {},
            spawnPointVehicles = v.spawnPointVehicle or {},
            interiors = (type(v.interiors) == 'table' and v.interiors) or {},
            requireInterior = v.requireInterior or false,
            marker = v.marker or false,
            blip = v.blip or false,
            interaction = type(v.interaction) == 'table' and 'targetped' or v.interaction or 'keypressed',
            npc = type(v.interaction) == 'table' and v.interaction.coords or false,
            hasEnterPoint = v.enterPoint ~= nil,
            hasExitPoint = v.exitPoint ~= nil,
            hasCameraPoint = v.cameraPoint ~= nil,
            hasExitCameraPoint = v.exitCameraPoint ~= nil,
            owners = type(v.owners) == 'table' and v.owners or {}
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
        groupsList[#groupsList + 1] = { value = g.value, label = g.label, kind = g.kind, grades = g.grades or {} }
    end

    local vehiclesList = {}
    -- the spawn code goes in the label: the search finds it and two models with the same name stop looking duplicated
    for _, v in pairs(QBCore.Shared.Vehicles or {}) do
        vehiclesList[#vehiclesList + 1] = { label = ('%s · %s'):format(v.name or v.model, v.model), name = v.name or v.model, brand = v.brand, value = v.model, kind = vehicleKind(v) }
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

--- Fresh data for the panel: built once, when the call answers
local function refreshAdminPanel()
    local reply = replies[coroutine.running()]
    if reply then
        reply.refresh = true
        return
    end
    local payload = buildAdminPayload()
    payload.action = 'refreshAdmin'
    SendNUIMessage(payload)
end

--- Is this call coming from the mri_Qadmin tab
local function fromAdmin(data)
    return type(data) == 'table' and data.embedded == true and GetResourceState('mri_Qadmin') == 'started'
end

--- Hide the panel: the mri_Qadmin tab closes through its export, the standalone page through its own message
local function closePanel(data)
    if fromAdmin(data) then
        pcall(function() exports.mri_Qadmin:ClosePlugin() end)
    else
        SetNuiFocus(false, false)
        SendNUIMessage({ action = 'closeUI' })
    end
end

--- World tools need the game: hide the panel, run the tool, bring the panel back on the same tab.
--- Runs inside the NUI call, so it answers only when the admin is done and with the fresh data
---@param data table the NUI request (carries embedded)
---@param fn fun()
local function inWorld(data, fn)
    closePanel(data)
    -- the tool loops on its own thread: inside the NUI call a Wait(0) loop does not run every frame and misses key presses
    local reply = replies[coroutine.running()]
    local done = promise.new()
    CreateThread(function()
        local co = coroutine.running()
        replies[co] = reply
        local ok, err = pcall(fn)
        replies[co] = nil
        if not ok then lib.print.error(err) end
        done:resolve(true)
    end)
    Citizen.Await(done)
    refreshAdminPanel()
    if fromAdmin(data) then
        pcall(function() exports.mri_Qadmin:OpenPlugin(PLUGIN_ID) end)
    else
        listGarage()
    end
end

--- Vectors as plain tables: the JSON answer of a NUI callback does not keep vector3/vector4
local function plain(v)
    local t = type(v)
    if t == 'vector4' then return { x = v.x, y = v.y, z = v.z, w = v.w } end
    if t == 'vector3' then return { x = v.x, y = v.y, z = v.z } end
    if t == 'vector2' then return { x = v.x, y = v.y } end
    if t ~= 'table' then return v end
    local out = {}
    for k, item in pairs(v) do out[k] = plain(item) end
    return out
end

--- NUI callback whose toasts, fresh data and other messages go back in the answer
---@param name string
---@param fn fun(data: table): any
local function panelCallback(name, fn)
    RegisterNUICallback(name, function(data, cb)
        local co = coroutine.running()
        local reply = { events = {} }
        replies[co] = reply
        local ok, result = pcall(fn, type(data) == 'table' and data or {})
        replies[co] = nil
        if not ok then lib.print.error(result) end
        local answer = type(result) == 'table' and result or { value = result }
        if reply.refresh then
            local payload = buildAdminPayload()
            payload.action = 'refreshAdmin'
            reply.events[#reply.events + 1] = payload
        end
        answer._events = reply.events
        cb(plain(answer))
    end)
end

--- Save a whole garage through the server; without okMsg a success stays silent (the field already shows it)
---@param okMsg string?
---@param opts {create: boolean?, oldLabel: string?}?
---@return boolean
local function saveGarage(label, data, okMsg, opts)
    local ok, err = QG.zones.save(label, data, opts)
    if not ok then
        adminToast(err or locale('garage.garage_save_failed'), 'error')
    elseif okMsg then
        adminToast(okMsg, 'success')
    end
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
---@param shape 'polygon'|'circle'?
---@return {points: vector3[], thickness: number}?
local function drawZone(shape)
    if shape == 'circle' then return circleZone() end
    return polyZone(4.0)
end

local POINT_FIELDS <const> = {
    enter = 'enterPoint', exit = 'exitPoint', camera = 'cameraPoint', exitCamera = 'exitCameraPoint',
    clearEnter = 'enterPoint', clearExit = 'exitPoint', clearCamera = 'cameraPoint', clearExitCamera = 'exitCameraPoint',
}

--- Garage actions that need the world (the panel hides while they run)
local worldActions = {}

function worldActions.captureCoords(k, form)
    local createdZones = drawZone(form.zoneShape)
    if not createdZones then return end
    local sp = form.slots and spawnPoint.create(createdZones, false, nil, form.type) or nil
    emit({
        action = "coordsCaptured",
        coords = ("%.2f, %.2f, %.2f"):format(createdZones.points[1].x, createdZones.points[1].y, createdZones.points[1].z),
        zones = createdZones,
        spawnPoints = sp and sp.c,
        spawnPointVehicles = sp and sp.v,
    })
end

function worldActions.changeLocation(k, payload)
    local createdZones = drawZone(type(payload) == 'table' and payload.shape or nil)
    if not createdZones then return end
    editGarage(k, function(g) g.zones = createdZones end, locale("notify.admin.success_changelocation"))
end

--- Open by an NPC: the NPC is placed in the zone, and it hands the car out at a spot (one is required)
function worldActions.setNpc(k)
    local g = GarageZone[k]
    local npc = pedcreator.start(g.zones)
    if not npc then return end
    local sp = (type(g.spawnPoint) == 'table' and #g.spawnPoint > 0) and { c = g.spawnPoint, v = g.spawnPointVehicle or {} }
        or spawnPoint.create(g.zones, true, nil, g.type)
    if not sp then return adminToast(locale('garage.creation_cancelled'), 'error') end
    editGarage(k, function(gz)
        gz.interaction = npc
        gz.spawnPoint, gz.spawnPointVehicle = sp.c, sp.v
    end)
end

--- Moves a plate saved per car (before it was per garage) onto the garage before the list is rewritten
local function keepFleetPlate(g)
    if g.fleetPlate ~= nil then return end
    local prefix, numbered = utils.fleetPlateSaved(g)
    g.fleetPlate, g.fleetNumbered = prefix, numbered or nil
end

--- Fleet car look, set on the car in front of the admin
function worldActions.fleetLook(k, data)
    local model = type(data.model) == 'string' and data.model
    local fleet = utils.fleetOf(GarageZone[k].vehicles)
    local found
    for _, e in ipairs(fleet) do
        if e.model == model then found = e end
    end
    if not found then return end
    local saved, look = FleetLook.edit(model, found.look)
    if not saved then return end
    editGarage(k, function(g)
        local list = utils.fleetOf(g.vehicles)
        for _, e in ipairs(list) do
            if e.model == model then e.look = look end
        end
        keepFleetPlate(g)
        g.vehicles = list
    end, locale('fleet.look_saved'))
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
        local label = type(data.label) == 'string' and utils.string.trim(data.label) or ''
        g.blip = { type = tonumber(data.type) or 357, color = tonumber(data.color) or 3, label = label ~= '' and label or k }
    end)
end

function panelActions.removeBlip(k)
    editGarage(k, function(g) g.blip = nil end)
end

function panelActions.changeLabel(k, data)
    local newLabel = type(data.newLabel) == 'string' and utils.string.trim(data.newLabel) or ''
    if newLabel == '' then
        adminToast(locale('garage.garage_name_invalid'), "error")
        return false
    end
    if newLabel == k then return false end
    return saveGarage(newLabel, lib.table.deepclone(GarageZone[k]), locale("notify.admin.success_changelabel", newLabel), { oldLabel = k })
end

--- Vehicle kinds the garage holds, at least one
function panelActions.setTypes(k, data)
    local types = {}
    for _, t in ipairs(type(data.types) == 'table' and data.types or {}) do
        if type(t) == 'string' and t ~= '' then types[#types + 1] = t end
    end
    if #types == 0 then return false end
    return editGarage(k, function(g) g.type = types end)
end

--- Impound and shared switches, the same ones the new garage form has
function panelActions.setFlags(k, data)
    return editGarage(k, function(g)
        if data.impound ~= nil then g.impound = data.impound == true end
        if data.shared ~= nil then g.shared = data.shared == true end
    end)
end

--- Radial or E key; the NPC goes through worldActions.setNpc
function panelActions.setInteraction(k, data)
    if data.kind ~= 'radial' and data.kind ~= 'keypressed' then return false end
    return editGarage(k, function(g) g.interaction = data.kind end)
end

function panelActions.setInterior(k, data)
    editGarage(k, function(g)
        g.interiors = type(data.interiors) == 'table' and next(data.interiors) and data.interiors or nil
    end)
end

function panelActions.setRequireInterior(k, data)
    editGarage(k, function(g) g.requireInterior = data.value == true or nil end)
end

function panelActions.setMarker(k, m)
    editGarage(k, function(g)
        if m.enabled and QG.markers.types[tonumber(m.type)] then
            local color = type(m.color) == 'string' and m.color:match('^#%x%x%x%x%x%x$') or ''
            g.marker = { type = tonumber(m.type), color = color, size = math.min(math.max(tonumber(m.size) or 1.0, 0.3), 3.0) }
        else
            g.marker = nil
        end
    end)
end

--- {name = grade} with whole grades, nil when empty
local function cleanAccess(map)
    local out = {}
    for name, grade in pairs(type(map) == 'table' and map or {}) do
        if type(name) == 'string' and name ~= '' then out[name] = math.max(math.floor(tonumber(grade) or 0), 0) end
    end
    return next(out) and out or nil
end

--- Jobs and gangs picked in one list, saved in the job and gang maps the garage always had
function panelActions.setAccess(k, data)
    editGarage(k, function(g)
        g.job = cleanAccess(data.jobs)
        g.gang = cleanAccess(data.gangs)
    end)
end

function panelActions.setSpawnPoints(k, data)
    local spots = type(data.spawnPoints) == 'table' and data.spawnPoints or {}
    -- the NPC hands the car out at a spot: an NPC garage keeps at least one
    if #spots == 0 and type(GarageZone[k] and GarageZone[k].interaction) == 'table' then
        adminToast(locale('garage.spawnpoint_required'), 'error')
        return false
    end
    return editGarage(k, function(g)
        g.spawnPoint = spots
        g.spawnPointVehicle = type(data.vehicleSpawns) == 'table' and data.vehicleSpawns or {}
    end)
end

--- Garage for chosen players: {citizenid = name}, empty means everyone
function panelActions.setOwner(k, data)
    if type(data.citizenid) ~= 'string' or data.citizenid == '' then return end
    editGarage(k, function(g)
        local owners = type(g.owners) == 'table' and g.owners or {}
        owners[data.citizenid] = data.ownerAction == 'add' and tostring(data.name or data.citizenid) or nil
        g.owners = next(owners) and owners or nil
    end)
end

function panelActions.setVehicles(k, data)
    editGarage(k, function(g)
        local fleet = utils.fleetOf(data.vehicles)
        keepFleetPlate(g)
        g.vehicles = next(fleet) and fleet or nil
    end)
end

--- Plate of every fleet car of the garage
function panelActions.setFleetPlate(k, data)
    editGarage(k, function(g)
        keepFleetPlate(g)
        if type(data.plate) == 'string' then g.fleetPlate = data.plate end
        if data.numbered ~= nil then g.fleetNumbered = data.numbered == true or nil end
        g.fleetPlate = (utils.fleetPlateSaved(g))
    end)
end

--- Owned fleet (each car kept with its tuning) or lent (a fresh car each time)
function panelActions.setFleetMode(k, data)
    editGarage(k, function(g) g.fleetMode = data.owned == true and 'owned' or nil end)
end

--- Players pick livery and extras of the fleet car they take out
function panelActions.setFleetLook(k, data)
    editGarage(k, function(g) g.fleetLook = data.enabled == true or nil end)
end

panelCallback('actionGarage', function(data)
    local action, k = data.action, data.garageLabel
    local payload = type(data.data) == 'table' and data.data or {}

    if action == 'captureCoords' then
        inWorld(data, function() worldActions.captureCoords(k, payload) end)
        return 1
    end

    if not GarageZone[k] then
        adminToast(locale('garage.garage_not_found'), 'error')
        return 0
    end

    if action == 'setGaragePoint' then
        local field = POINT_FIELDS[payload.which]
        if not field then return 0 end
        if payload.which:sub(1, 5) == 'clear' then
            editGarage(k, function(g) g[field] = nil end)
            refreshAdminPanel()
        else
            inWorld(data, function() worldActions.setGaragePoint(k, payload) end)
        end
        return 1
    end

    if worldActions[action] then
        inWorld(data, function() worldActions[action](k, payload) end)
        return 1
    end

    local ok = true
    if panelActions[action] then ok = panelActions[action](k, payload) ~= false end
    refreshAdminPanel()
    return { ok = ok }
end)

--- New garage from the "Nova garagem" form. When it needs the world first (zone, NPC or slots)
--- the answer waits until the admin is done there; { ok } says whether it was saved
panelCallback('createGarage', function(form)
    local label = type(form.label) == 'string' and utils.string.trim(form.label) or ''
    if label == '' then
        adminToast(locale('garage.inform_name'), 'error')
        return { ok = false }
    end
    if GarageZone[label] then
        adminToast(locale('garage.garage_exists'), 'error')
        return { ok = false }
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
        return { ok = ok }
    end

    local saved = false
    inWorld(form, function()
        local createdZones = form.zones or drawZone(form.zoneShape)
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

        saved = saveGarage(label, build(createdZones, sp, interaction), locale("notify.admin.success_create", label:upper()), { create = true })
    end)
    return { ok = saved }
end)

-- Spawn points
panelCallback('selectSpawnPoint', function(data)
    local v = GarageZone[data.garage]
    local point = v and v.spawnPoint and v.spawnPoint[tonumber(data.index)]
    if not point then return end
    closePanel(data)
    CreateThread(function() teleportToLocation(point) end)
end)

panelCallback('editSpawnPoint', function(data)
    local k = data.garage
    local v = k and GarageZone[k]
    if not v then return end
    inWorld(data, function()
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
    cb(plain(buildAdminPayload()))
end)

--- Online players for the owner picker
RegisterNUICallback('adminOnlinePlayers', function(_, cb)
    cb(lib.callback.await('mri_Qgarage:cb_server:onlinePlayers', false) or {})
end)

--- Server options (Ajustes tab)
RegisterNUICallback('adminGetSettings', function(_, cb)
    cb(lib.callback.await('mri_Qgarage:cb_server:getSettings', false) or {})
end)

panelCallback('adminSaveSettings', function(data)
    if type(data.section) ~= 'string' then return { ok = false } end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:saveSettings', false, data.section, data.values)
    if not ok then adminToast(err or locale('garage.garage_save_failed'), 'error') end
    -- the Interiores tab shows whether interiors are open
    if ok and data.section == 'interior' then refreshAdminPanel() end
    return { ok = ok == true }
end)

--- Change one settings section from a world tool, then tell the panel to reload
---@param edit fun(values: table): boolean? return false to skip saving
local function editSettings(section, edit, okMsg)
    local settings = lib.callback.await('mri_Qgarage:cb_server:getSettings', false)
    if not settings or not settings[section] then return end
    local values = settings[section]
    if edit(values) == false then return end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:saveSettings', false, section, values)
    adminToast(ok and okMsg or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    emit({ action = 'settingsChanged' })
end

--- No-parking zone drawn in the world, added to the parking settings
panelCallback('adminDrawNoParking', function(data)
    inWorld(data, function()
        local zone = drawZone(data.shape)
        if not zone then return end
        editSettings('parking', function(s)
            s.zones[#s.zones + 1] = { label = locale('parking.zone_label', #s.zones + 1), points = zone.points }
        end, locale('parking.zone_saved'))
    end)
end)

--- Police impound lot: a new one, or the area of an existing one drawn again
panelCallback('adminDrawImpoundLot', function(data)
    inWorld(data, function()
        local zone = drawZone(data.shape)
        if not zone then return end
        editSettings('policeImpound', function(s)
            local index = tonumber(data.index)
            if index and s.lots[index] then
                s.lots[index].points, s.lots[index].thickness = zone.points, zone.thickness
            else
                s.lots[#s.lots + 1] = {
                    label = locale('impound_lot.default_label', #s.lots + 1),
                    points = zone.points,
                    thickness = zone.thickness,
                    blip = { enabled = true, sprite = 473, color = 40 },
                }
            end
        end, locale('impound_lot.saved'))
    end)
end)

--- Go to a lot marked in the settings
panelCallback('adminGoTo', function(data)
    if not tonumber(data.x) or not tonumber(data.y) or not tonumber(data.z) then return end
    closePanel(data)
    CreateThread(function() teleportToLocation(vec3(data.x + 0.0, data.y + 0.0, data.z + 0.0)) end)
end)

panelCallback('adminTestLogs', function()
    if lib.callback.await('mri_Qgarage:cb_server:testLogs', false) then adminToast(locale('logs.test_sent'), 'success') end
end)

--- Interiors

--- Admin: test an interior in-game, the panel closes and the player walks into it
panelCallback('testInterior', function(data)
    closePanel(data)
    if data.interior then QG.interior.preview(data.interior) end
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
panelCallback('saveInterior', function(data)
    if not data.key then return end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:saveInterior', false, data)
    adminToast(ok and locale('garage.interior_saved') or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    refreshAdminPanel()
end)

panelCallback('deleteInterior', function(data)
    if not data.key then return end
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:deleteInterior', false, data.key)
    adminToast(ok and locale('garage.interior_removed') or err or locale('garage.garage_save_failed'), ok and 'success' or 'error')
    refreshAdminPanel()
end)

RegisterNetEvent("mri_Qgarage:client:garagelist", listGarage)

-- the Interiores tab shows whether interiors are open, which now changes in Ajustes
AddEventHandler('mri_Qgarage:client:settingsApplied', function()
    SendNUIMessage({ action = 'refreshAdmin', interiorsEnabled = Config.Interior.enable == true })
end)
