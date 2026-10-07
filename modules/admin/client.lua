local zones = require 'modules.admin.zonedraw'
local spawnPoint = require 'modules.admin.spawnpoint'
local pedcreator = require 'modules.admin.pedcreator'
local Ghost = require 'modules.lib.ghost'
local interiorData = Interiors -- defaults + runtime JSON overrides (modules/core/data.lua)

--- Feedback for admin-panel actions: an internal UI toast (handled by the React
--- ToastProvider) instead of ox_lib, which may not render when the panel runs
--- embedded inside mri_Qadmin. Extra args (e.g. a duration) are ignored.
local function adminToast(message, type)
    SendNUIMessage({ action = 'toast', type = type or 'success', message = message })
end

--- Blip Input
---@param impound boolean
---@return promise
local function blipInput(impound, gLabel)
    local p = promise.new()
    CreateThread(function()
        ---@class BlipData
        local br = {}
        
        ::tryAgain::
        local blipinput = lib.inputDialog('BLIP', {
            { type = 'number', label = locale("input.admin.creator_bliptype"), required = true, default = impound and 68 or 357},
            { type = 'number', label = locale("input.admin.creator_blipcolor"), required = true, default = 3},
            { type = 'input', label = locale("input.admin.creator_bliplabel"), required = true, default = gLabel },
        })

        local hi = blipinput
        if not hi then
            return
        end

        if utils.string.isEmpty(hi[3]) then
            goto tryAgain
        end

        br.type = hi[1]
        br.color = hi[2]
        br.label = hi[3]
        p:resolve(br)
    end)
    return Citizen.Await(p)
end

--- Create garage input
local function createGarage(payload)
    if not payload then return end
    
    local function finishCreation(createdZones)
        local tPed = payload.openType == 'targetped'
        local Impound = payload.impound or false
        local label = payload.labelGarage
        local gtype = payload.typeVehicle
        local blip = payload.useBlip and blipInput(Impound, label) or nil
        local shared = payload.shared or false
        -- slots already placed right after drawing the zone (captureCoords) come in the payload
        local sp = payload.spawnPoints and next(payload.spawnPoints) and { c = payload.spawnPoints, v = payload.spawnPointVehicles }
            or payload.slots and spawnPoint.create(createdZones, false, nil, gtype) or nil
        local interact = tPed and pedcreator.start(createdZones) or payload.openType

        if tPed and not sp then
            Wait(1000)
            sp = spawnPoint.create(createdZones, true, nil, gtype) or nil ---@type table<string, vector3[]|string[]>
        end

        local interiors = payload.hasInterior and payload.selectedInterior and { payload.selectedInterior } or nil

        GarageZone[label] = {
            type = gtype,
            blip = blip,
            zones = createdZones,
            impound = Impound,
            shared = shared,
            interiors = interiors,
            spawnPoint = sp and sp.c or sp,
            spawnPointVehicle = sp and sp.v or sp,
            interaction = interact
        }
        
        QG.zones.save(label)
        adminToast(locale("notify.admin.success_create", label:upper()), "success")
    end

    if payload.zones then
        finishCreation(payload.zones)
    else
        zones.startCreator({
            type = "poly",
            onCreated = finishCreation
        })
    end
end

--- Delete garage by index
local function delete(self)
    GarageZone[self.label --[[@as string]]] = nil
    QG.zones.save(self.label)
    adminToast(locale("notify.admin.success_deleted", self.label --[[@as string]]), "success")
end

--- Set blip garage
local function setBlip(self)
    local k = self.label
    local payload = self.payload

    if payload then
        GarageZone[k].blip = {
            type = payload.type,
            color = payload.color,
            label = payload.label
        }
    else
        GarageZone[k].blip = nil
    end

    QG.zones.save(k)
    local msg = payload and locale("notify.admin.success_editblip") or "Blip apagado com sucesso"
    adminToast(msg, "success")
end

--- Change garage locations
local function changeLocation(self)
    zones.startCreator({
        type = "poly",
        onCreated = function (Zones) ---@param Zones OxZone
            GarageZone[self.label --[[@as string]]].zones = Zones
            QG.zones.save(self.label)
            adminToast(locale("notify.admin.success_changelocation"), "success")
        end
    })
end

--- Teleport to garage location. Forces the destination collision to stream in
--- before unfreezing, so the ped doesn't fall through unloaded terrain into the
--- void when the target is far from the current position.
local function teleportToLocation(self)
    local coords = self.coords --[[@as vector3]]
    local ent = cache.vehicle or cache.ped

    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(50) end

    FreezeEntityPosition(ent, true)
    -- Teleport a bit above the target first, so we don't spawn embedded in geometry.
    SetPedCoordsKeepVehicle(cache.ped, coords.x, coords.y, coords.z + 3.0)

    local tries = 0
    while not HasCollisionLoadedAroundEntity(cache.ped) and tries < 200 do
        RequestCollisionAtCoord(coords.x, coords.y, coords.z)
        Wait(25)
        tries = tries + 1
    end

    -- Snap to the real walkable ground. The stored zone Z is often slightly below
    -- the surface, so teleporting straight to it drops the player under the map.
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

--- Change garage label
--- Rename a garage. The new name now comes from the React panel (data.newLabel)
--- instead of an ox_lib input dialog — we already have our own UI.
local function changeGarageLabel(self)
    local k, v, newLabel = self.k, self.v, self.newLabel ---@type string, GarageData, string

    newLabel = newLabel and utils.string.trim(newLabel) or nil
    if not newLabel or newLabel == "" then
        return adminToast(locale('garage.garage_name_invalid'), "error")
    end
    if newLabel == k then return end
    if GarageZone[newLabel] then
        return adminToast(locale('garage.garage_exists'), "error")
    end

    GarageZone[newLabel] = v
    GarageZone[k] = nil
    QG.zones.save(newLabel, k)
    adminToast(locale("notify.admin.success_changelabel", newLabel))
end

--- Edit the spawn point (Add from UI / Creator)
local function setspawnpoint(data)
    local k = data.label
    local payload = data.payload
    
    if payload then
        GarageZone[k].spawnPoint = payload.spawnPoints or {}
        GarageZone[k].spawnPointVehicle = payload.vehicleSpawns or {}
        QG.zones.save(k)
        adminToast(locale('garage.spawns_updated'), "success")
    end
end

-- NUI Callbacks for Spawn Points
RegisterNUICallback('selectSpawnPoint', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" }) -- hide the panel while teleporting to inspect
    if data and data.index then
        local k = LocalPlayer.state.currentGarage
        local v = GarageZone[k]
        if v and v.spawnPoint and v.spawnPoint[data.index] then
            teleportToLocation({ coords = v.spawnPoint[data.index] })
        end
    end
    cb({})
end)

RegisterNUICallback('editSpawnPoint', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    
    if not data or not data.garage then return cb({}) end
    local k = data.garage
    local v = GarageZone[k]
    
    local asp = v.spawnPoint or {}
    local avsp = v.spawnPointVehicle or {}
    local sp = { c = asp, v = avsp }
    
    local pr = spawnPoint.create(v.zones, true, sp, v.type) ---@type table<string, vector3[]|string[]>
    
    if pr then
        GarageZone[k].spawnPoint = pr.c
        GarageZone[k].spawnPointVehicle = pr.v
        adminToast(locale('garage.spawns_set'), "success", 8000)
        QG.zones.save(k)
    end
    
    -- Re-open the UI and refresh the garage list
    listGarage()
    cb({})
end)

RegisterNUICallback('closeSpawnPoints', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" }) -- keep focus/visibility consistent if ever invoked
    cb({})
end)


--- Add & Remove job
local function jobOptions(self)
    local k = self.label
    local action = self.action
    local payload = self.payload
    local v = GarageZone[k]

    if action == "add" then
        if not v.job then v.job = {} end
        v.job[payload.name] = tonumber(payload.grade)
        GarageZone[k].job = v.job
        adminToast(locale("notify.admin.success_added_access", payload.name), "success")
    elseif action == "delete" then
        if v.job and v.job[payload.name] then
            v.job[payload.name] = nil
            if not next(v.job) then
                v.job = nil
            end
            GarageZone[k].job = v.job
            adminToast(locale("notify.admin.success_deleted_access"), "success")
        end
    end

    QG.zones.save(k)
end

--- Add & Remove gang
local function gangOptions(self)
    local k = self.label
    local action = self.action
    local payload = self.payload
    local v = GarageZone[k]

    if action == "add" then
        if not v.gang then v.gang = {} end
        v.gang[payload.name] = tonumber(payload.grade)
        GarageZone[k].gang = v.gang
        adminToast(locale("notify.admin.success_added_access", payload.name), "success")
    elseif action == "delete" then
        if v.gang and v.gang[payload.name] then
            v.gang[payload.name] = nil
            if not next(v.gang) then
                v.gang = nil
            end
            GarageZone[k].gang = v.gang
            adminToast(locale("notify.admin.success_deleted_access"), "success")
        end
    end

    QG.zones.save(k)
end

local function setVehicles(data)
    local key = data.label
    local payload = data.payload

    if payload then
        GarageZone[key].vehicles = payload or {}
        QG.zones.save(key)
        adminToast(locale('garage.veh_list_updated'), "success", 10000)
    end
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
            jobDict = v.job or {},
            gangDict = v.gang or {},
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

    -- Full interior catalog: label/value for pickers PLUS the editable details
    -- (price/tier/buyable/ipl/insideSpawn) for the interior manager tab.
    local function prettyKey(k)
        return (k:gsub('_', ' '):gsub('(%a)([%w]*)', function(a, b) return a:upper() .. b end))
    end
    local interiors = {}
    for k, v in pairs(interiorData) do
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

    local baseGroups = fw.getBaseGroups(false)
    local groupsList = {}
    if type(baseGroups) == "table" then
        for i=1, #baseGroups do
            groupsList[#groupsList + 1] = {
                value = baseGroups[i].value,
                label = baseGroups[i].label,
                grades = baseGroups[i].grades or {}
            }
        end
    end

    local serverVehicles = QBCore.Shared.Vehicles
    local vehiclesList = {}
    local categoriesMap = {}
    local categoriesList = {}

    if serverVehicles then
        for k, v in pairs(serverVehicles) do
            vehiclesList[#vehiclesList + 1] = {
                label = v.name,
                value = v.model
            }
            if v.category and not categoriesMap[v.category] then
                categoriesMap[v.category] = true
                local catLabel = v.category:gsub("^%l", string.upper)
                categoriesList[#categoriesList + 1] = {
                    label = catLabel,
                    value = v.category
                }
            end
        end
        table.sort(vehiclesList, function(a, b) return a.label < b.label end)
        table.sort(categoriesList, function(a, b) return a.label < b.label end)
    end

    return {
        garages = garages,
        interiors = interiors,
        interiorsEnabled = Config.Interior and Config.Interior.enable == true,
        groups = groupsList,
        serverVehicles = vehiclesList,
        vehicleCategories = categoriesList
    }
end

--- Open the admin panel standalone (via /garagelist or /admingarage).
local function listGarage()
    local payload = buildAdminPayload()
    SetNuiFocus(true, true)
    SendNUIMessage({
        action = "openUI",
        isAdmin = true,
        tab = "criar-garagem",
        garages = payload.garages,
        interiors = payload.interiors,
        interiorsEnabled = payload.interiorsEnabled,
        groups = payload.groups,
        serverVehicles = payload.serverVehicles,
        vehicleCategories = payload.vehicleCategories
    })
end

--- Embedded mode (mri_Qadmin iframe): same payload, returned via fetchNui
--- instead of pushed, since there is no Lua-side open trigger in that flow.
RegisterNUICallback('adminGetPanelData', function(_, cb)
    cb(buildAdminPayload())
end)

--- Push refreshed admin data to the panel WITHOUT touching focus/visibility
--- (works standalone and embedded in mri_Qadmin). Call after a mutation.
local function refreshAdminPanel()
    local payload = buildAdminPayload()
    SendNUIMessage({
        action = "refreshAdmin",
        garages = payload.garages,
        interiors = payload.interiors,
        interiorsEnabled = payload.interiorsEnabled,
        groups = payload.groups,
        serverVehicles = payload.serverVehicles,
        vehicleCategories = payload.vehicleCategories
    })
end

--- Admin: test an interior in-game — close the panel and teleport into it.
RegisterNUICallback('testInterior', function(data, cb)
    SetNuiFocus(false, false)
    SendNUIMessage({ action = "closeUI" })
    if data and data.interior then
        exports.mri_Qgarage:previewInterior(data.interior)
    end
    cb(1)
end)

--- Admin: current position, for "use my position" on interior coords.
RegisterNUICallback('adminGetMyCoords', function(_, cb)
    local c = GetEntityCoords(cache.ped)
    cb({
        x = math.floor(c.x * 1000) / 1000,
        y = math.floor(c.y * 1000) / 1000,
        z = math.floor(c.z * 1000) / 1000,
        w = math.floor(GetEntityHeading(cache.ped) * 100) / 100,
    })
end)

--- Admin: save interior edits (price/tier/buyable/ipl/insideSpawn). Applies
--- locally so the panel updates immediately, then persists + syncs server-side.
RegisterNUICallback('saveInterior', function(data, cb)
    if data and data.key then
        Interiors[data.key] = Interiors[data.key] or {}
        if data.price ~= nil then Interiors[data.key].price = data.price end
        if data.tier ~= nil then Interiors[data.key].tier = data.tier end
        if data.buyable ~= nil then Interiors[data.key].buyable = data.buyable end
        if data.ipl ~= nil then Interiors[data.key].ipl = (data.ipl ~= '' and data.ipl) or nil end
        if type(data.insideSpawn) == 'table' then Interiors[data.key].insideSpawn = data.insideSpawn end
        TriggerServerEvent('mri_Qgarage:server:saveInterior', data)
        refreshAdminPanel()
        adminToast(locale('garage.interior_saved'), 'success')
    end
    cb(1)
end)

--- Admin: delete an interior from the catalog.
RegisterNUICallback('deleteInterior', function(data, cb)
    if data and data.key then
        Interiors[data.key] = nil
        TriggerServerEvent('mri_Qgarage:server:deleteInterior', data.key)
        refreshAdminPanel()
        adminToast(locale('garage.interior_removed'), 'success')
    end
    cb(1)
end)

RegisterNUICallback('actionGarage', function(data, cb)
    local action = data.action
    local k = data.garageLabel
    local v = GarageZone[k]

    -- World/transition actions: ONLY these release NUI focus and hide the panel,
    -- then send the player into the world.
    if action == 'captureCoords' then
        SetNuiFocus(false, false)
        SendNUIMessage({ action = "closeUI" })
        zones.startCreator({
            type = "poly",
            onCreated = function (createdZones)
                local form = type(data.data) == 'table' and data.data or {}
                local sp = form.slots and spawnPoint.create(createdZones, false, nil, form.type) or nil
                SetNuiFocus(true, true)
                SendNUIMessage({
                    action = "coordsCaptured",
                    coords = createdZones.points[1] and string.format("%.2f, %.2f, %.2f", createdZones.points[1].x, createdZones.points[1].y, createdZones.points[1].z) or "Indefinido",
                    zones = createdZones,
                    spawnPoints = sp and sp.c,
                    spawnPointVehicles = sp and sp.v,
                })
                listGarage()
            end
        })
        return cb(1)
    elseif action == 'changeLocation' and v then
        SetNuiFocus(false, false)
        SendNUIMessage({ action = "closeUI" })
        changeLocation({ label = k })
        return cb(1)
    elseif action == 'teleport' and v then
        SetNuiFocus(false, false)
        SendNUIMessage({ action = "closeUI" })
        if v.zones and v.zones.points and v.zones.points[1] then
            teleportToLocation({ coords = v.zones.points[1] })
        else
            adminToast(locale('garage.garage_loc_notfound'), "error")
        end
        return cb(1)
    elseif action == 'setGaragePoint' and v then
        -- which: enter | exit | camera (or clear<Which>). enter/exit use the
        -- ghost-vehicle placer; camera uses the free-fly camera placer.
        local which = data.data and data.data.which
        local fields = {
            enter = 'enterPoint', exit = 'exitPoint', camera = 'cameraPoint', exitCamera = 'exitCameraPoint',
            clearEnter = 'enterPoint', clearExit = 'exitPoint', clearCamera = 'cameraPoint', clearExitCamera = 'exitCameraPoint',
        }
        local field = fields[which]
        if not field then return cb(1) end

        if which:sub(1, 5) == 'clear' then
            GarageZone[k][field] = nil
            QG.zones.save(k)
            adminToast(locale('garage.point_set'), "success")
            refreshAdminPanel()
        else
            -- World placement — runs in its own thread so the NUI callback returns.
            SetNuiFocus(false, false)
            SendNUIMessage({ action = "closeUI" })
            CreateThread(function()
                if which == 'camera' or which == 'exitCamera' then
                    local pose = Ghost.placeCamera({ initial = GarageZone[k][field] })
                    if pose then
                        GarageZone[k][field] = pose
                        QG.zones.save(k)
                        adminToast(locale('garage.point_set'), "success")
                    end
                else
                    local ex = GarageZone[k][field]
                    local ghostModel = (type(v.spawnPointVehicle) == 'table' and v.spawnPointVehicle[1]) or 'kuruma'
                    local pose = Ghost.placePoint({
                        model = ghostModel,
                        initial = ex and vec4(ex.x, ex.y, ex.z, ex.w or 0.0) or nil
                    })
                    if pose then
                        GarageZone[k][field] = { x = pose.x, y = pose.y, z = pose.z, w = pose.w }
                        QG.zones.save(k)
                        adminToast(locale('garage.point_set'), "success")
                    end
                end
                listGarage() -- reopen the panel
            end)
        end
        return cb(1)
    end

    -- Inline edits: the panel STAYS open and focused — we only refresh its data.
    -- (No blanket SetNuiFocus(false) — that was making the panel get stuck.)
    if action == 'create' then
        createGarage(data.data)
    elseif action == 'delete' and v then
        delete({ label = k })
    elseif action == 'saveBlip' and v and data.data then
        setBlip({ label = k, payload = data.data })
    elseif action == 'removeBlip' and v then
        setBlip({ label = k, payload = nil })
    elseif action == 'changeLabel' and v then
        changeGarageLabel({ k = k, v = v, newLabel = data.data and data.data.newLabel })
    elseif action == 'setInterior' and v then
        -- One source of truth: the `interiors` list.
        GarageZone[k].interiors = (data.data and type(data.data.interiors) == 'table' and data.data.interiors) or nil
        QG.zones.save(k)
        adminToast(locale('garage.interiors_updated'), "success")
    elseif action == 'setMarker' and v then
        local m = data.data
        if type(m) == 'table' and m.enabled and QG.markers.types[tonumber(m.type)] then
            local color = type(m.color) == 'string' and m.color:match('^#%x%x%x%x%x%x$') or ''
            local size = math.min(math.max(tonumber(m.size) or 1.0, 0.3), 3.0)
            GarageZone[k].marker = { type = tonumber(m.type), color = color, size = size }
        else
            GarageZone[k].marker = nil
        end
        QG.zones.save(k)
        QG.zones.refresh()
        adminToast(locale('garage.marker_saved'), 'success')
    elseif action == 'setRequireInterior' and v then
        GarageZone[k].requireInterior = (data.data and data.data.value == true) or nil
        QG.zones.save(k)
        adminToast(locale('garage.interiors_updated'), "success")
    elseif action == 'jobOptions' and v then
        jobOptions({ label = k, action = data.data.jobAction, payload = data.data })
    elseif action == 'gangOptions' and v then
        gangOptions({ label = k, action = data.data.gangAction, payload = data.data })
    elseif action == 'setSpawnPoints' and v then
        setspawnpoint({ label = k, payload = data.data })
    elseif action == 'setVehicles' and v then
        setVehicles({ label = k, payload = data.data.vehicles })
    end

    refreshAdminPanel()
    cb(1)
end)

--- Create a garage from the "Nova garagem" form. The React submitForm posts here
--- with { label, type, impound, shared, slots, interior, openType, zones }; map it
--- to the shape createGarage() expects. (Previously this endpoint didn't exist, so
--- the form silently did nothing.)
RegisterNUICallback('createGarage', function(data, cb)
    if type(data) ~= 'table' or not data.label or data.label == '' then
        adminToast(locale('garage.inform_name'), 'error')
        return cb(0)
    end

    createGarage({
        labelGarage = data.label,
        typeVehicle = data.type,
        impound = data.impound,
        shared = data.shared,
        slots = data.slots,
        useBlip = false, -- blip is configured afterwards via the blip editor
        hasInterior = data.interior ~= nil and data.interior ~= false,
        selectedInterior = data.interior,
        openType = data.openType,
        zones = data.zones,
        spawnPoints = data.spawnPoints,
        spawnPointVehicles = data.spawnPointVehicles,
    })
    cb(1)
end)

CreateThread(function ()
    -- fw.playerLoaded is set by the framework's player-loaded event on fresh
    -- joins, and by the bridge's resource-restart handler when the resource is
    -- restarted mid-session — so this resolves quickly and silently.
    while not fw.playerLoaded do
        Wait(500)
    end
    QG.zones.refresh()
    lib.print.info("Garage zones loaded")
end)

RegisterNetEvent('mri_Qgarage:client:syncGarage', function(label, data, oldLabel)
    if oldLabel then GarageZone[oldLabel] = nil end
    GarageZone[label] = data
    QG.zones.refresh()
end)

RegisterNetEvent("mri_Qgarage:client:garagelist", listGarage)
