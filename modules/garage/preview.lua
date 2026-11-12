--- Garage preview subsystem: owns the showroom stage (preview car, camera, player) and
--- the NUI callbacks that drive it. Nothing cuts: the camera glides from the gameplay camera to
--- the car and back, the car dissolves in and out, the player never vanishes in a still frame.
local Deformation = require 'modules.lib.deformation'
local vehCache = require 'modules.lib.veh_cache'
local Ghost = require 'modules.lib.ghost'
local Cam = require 'modules.lib.cam'

local Scene = lib.loadJson('data.scene')

local Preview = {}
local VehicleShow = nil
local previewSpot = nil -- kept while the garage is open, so switching cars doesn't move the stage
local stageOnSpot = false -- the preview stands on one of the garage's spots
local stageFull = false -- every spot of this type is taken: shown on one, not taken out
local stageKind = nil     -- spot group of the stage (a boat spot is not a car spot)
local stageToken = 0    -- bumps on every swap and close, stale fades and loads stop
local stage = { open = false, hidingPed = false, browsing = false }
local partsReady = nil -- the preview car whose saved parts are already on it (the rating reads them)

QG.garageOpen = false -- markers and interaction text stay quiet while it is true

--- Alpha fade of a local vehicle; fading out deletes it at the end
local function fadeEntity(entity, from, to, ms, token, deleteAfter)
    CreateThread(function()
        local start = GetGameTimer()
        while DoesEntityExist(entity) do
            local t = ms > 0 and math.min((GetGameTimer() - start) / ms, 1.0) or 1.0
            SetEntityAlpha(entity, math.floor(from + (to - from) * t), false)
            if t >= 1.0 or (not deleteAfter and token ~= stageToken) then break end
            Wait(0)
        end
        if deleteAfter then
            if DoesEntityExist(entity) then DeleteVehicle(entity) end
        elseif DoesEntityExist(entity) and to >= 255 then
            ResetEntityAlpha(entity)
        end
    end)
end

--- Hidden only for this client, and only while the camera is moving
local function hidePed()
    if stage.hidingPed then return end
    stage.hidingPed = true
    CreateThread(function()
        while stage.hidingPed do
            SetEntityLocallyInvisible(cache.ped)
            Wait(0)
        end
    end)
end

--- Other players see the character on a tablet while the garage is open
local function startBrowsing()
    if stage.browsing then return end
    stage.browsing = true
    if GetResourceState('rpemotes-reborn') == 'started' and not IsPedInAnyVehicle(cache.ped, false) then
        pcall(function() exports['rpemotes-reborn']:EmoteCommandStart('tablet2') end)
    end
end

local function stopBrowsing()
    if not stage.browsing then return end
    stage.browsing = false
    if GetResourceState('rpemotes-reborn') == 'started' then
        pcall(function() exports['rpemotes-reborn']:EmoteCancel(true) end)
    end
end

--- 1 at night, 0 by day, ramping through dusk (18h-20h) and dawn (5h-7h)
local function nightFactor()
    local h = GetClockHours() + GetClockMinutes() / 60
    if h >= 20 or h < 5 then return 1.0 end
    if h >= 18 then return (h - 18) / 2 end
    if h < 7 then return 1.0 - (h - 5) / 2 end
    return 0.0
end

-- key, fill, rim and top, placed from the car size: { side, forward, up, r, g, b, range, intensity }
local STAGE_LIGHTS <const> = {
    { -1, 1, 1.8, 255, 236, 214, 9.0, 5.0 },
    { 1, 0.4, 1.2, 190, 210, 255, 8.0, 2.2 },
    { 0, -1, 2.0, 255, 255, 255, 9.0, 4.0 },
    { 0, 0, 3.2, 255, 245, 235, 6.0, 2.0 },
}

--- Showroom lighting around the preview car at night, eased in and out with the stage
local lighting = false
local function startStageLights()
    if lighting or Scene.showroomLights == false then return end
    lighting = true
    local strength = (tonumber(Scene.lightIntensity) or 1.0) + 0.0
    CreateThread(function()
        local level = 0.0
        while stage.open or level > 0.01 do
            local target = stage.open and nightFactor() * strength or 0.0
            level = level + (target - level) * 0.06
            local veh = VehicleShow
            if veh and DoesEntityExist(veh) and level > 0.01 then
                local _, max = GetModelDimensions(GetEntityModel(veh))
                for i = 1, #STAGE_LIGHTS do
                    local l = STAGE_LIGHTS[i]
                    local x = l[1] == 0 and 0.0 or l[1] * (max.x + 2.0)
                    local y = l[2] * (max.y + 2.0)
                    local p = GetOffsetFromEntityInWorldCoords(veh, x, y, max.z + l[3])
                    DrawLightWithRange(p.x, p.y, p.z, l[4], l[5], l[6], l[7], l[8] * level)
                end
                SetVehicleLights(veh, level > 0.3 and 2 or 0)
            end
            Wait(0)
        end
        lighting = false
    end)
end

-- bikes and motorcycles stand on car spots: every spot is saved with a car model
local function spotGroup(kind)
    return (kind == 'motorcycle' or kind == 'cycles') and 'car' or kind
end

--- First free spot of the open garage for this model's type: the car is shown and handed out there.
--- With every spot of the type taken, the first one comes back as full (shown there, never taken out)
---@return vector4? spot
---@return boolean? full
local function garageSpot(model, kind)
    local spots = QG.currentGarage and QG.currentGarage.spawnpoint
    if type(spots) == 'vector4' then spots = { spots } end -- a house garage has one spot
    if type(spots) ~= 'table' then return end
    local models = GarageZone[QG.currentGarage.garage] and GarageZone[QG.currentGarage.garage].spawnPointVehicle or {}
    local taken
    for i, s in ipairs(spots) do
        local spotModel = models[i]
        local fits = not spotModel or spotGroup(utils.getCategoryByClass(GetVehicleClassFromName(spotModel))) == spotGroup(kind)
        if fits and tonumber(s.x) and tonumber(s.y) and tonumber(s.z) then
            local pose = vec4(s.x + 0.0, s.y + 0.0, s.z + 0.0, (tonumber(s.w) or 0) + 0.0)
            local free, origin = Ghost.isSpotFree(model, pose, cache.ped, true)
            if free then return vec4(origin.x, origin.y, origin.z, pose.w), false end
            taken = taken or (origin and vec4(origin.x, origin.y, origin.z, pose.w))
        end
    end
    return taken, taken ~= nil
end

--- Every spot is taken and the preview stands on a parked car: that car is hidden for this player while
--- the screen shows the spot (refreshed every half second, hidden every frame)
local function hideParked(spot)
    CreateThread(function()
        local near, scanAt = {}, 0
        while stage.open and stageFull and previewSpot == spot do
            if GetGameTimer() >= scanAt then
                scanAt = GetGameTimer() + 500
                near = {}
                local reach = 3.0
                if VehicleShow and DoesEntityExist(VehicleShow) then
                    local minDim, maxDim = GetModelDimensions(GetEntityModel(VehicleShow))
                    reach = math.max(maxDim.x - minDim.x, maxDim.y - minDim.y) / 2
                end
                for _, v in ipairs(GetGamePool('CVehicle')) do
                    -- preview cars are local (not networked): the one fading out keeps its fade
                    if v ~= VehicleShow and NetworkGetEntityIsNetworked(v) and #(GetEntityCoords(v) - spot.xyz) <= reach and not IsPedInVehicle(cache.ped, v, false) then near[#near + 1] = v end
                end
            end
            for i = 1, #near do
                if near[i] ~= VehicleShow and DoesEntityExist(near[i]) then SetEntityLocallyInvisible(near[i]) end
            end
            Wait(0)
        end
    end)
end

--- Where the preview car stands and which side the camera takes, chosen together: a spot of the
--- garage when it has spots for this type (never anywhere else, even all taken), else around the
--- player, keeping the player out of frame if it can
---@return vector4 spot
---@return number yaw
---@return boolean playerOut
---@return boolean onSpot
---@return boolean? full
local function planStage(model, kind)
    local onSpot, full = garageSpot(model, kind)
    if onSpot then
        local yaw, playerOut = Cam.planShot(model, onSpot)
        return onSpot, yaw, playerOut, true, full
    end
    local ped = cache.ped
    local heading = GetEntityHeading(ped) + 90.0
    -- JSON gives 6 as an integer, and natives read an integer as float bits (~0)
    local d = (tonumber(Scene.previewDistance) or 6.0) + 0.0
    local fallback
    for _, o in ipairs({ { 0.0, d }, { d, 0.0 }, { -d, 0.0 }, { 0.0, -d }, { d, d }, { -d, d } }) do
        local p = GetOffsetFromEntityInWorldCoords(ped, o[1], o[2], 0.0)
        local free, origin = Ghost.isSpotFree(model, vec4(p.x, p.y, p.z, heading), ped)
        if free then
            local spot = vec4(origin.x, origin.y, origin.z, heading)
            local yaw, playerOut = Cam.planShot(model, spot)
            if playerOut then return spot, yaw, true, false end
            fallback = fallback or { spot, yaw }
        end
    end
    if fallback then return fallback[1], fallback[2], false, false end
    local p = GetOffsetFromEntityInWorldCoords(ped, 0.0, d, 0.5)
    return vec4(p.x, p.y, p.z, heading), 35.0, false, false
end

--- Called before the NUI opens. Nothing cuts: the camera leaves from the gameplay camera
---@param hasVehicles boolean
function Preview.open(hasVehicles)
    stage.open = true
    QG.garageOpen = true
    utils.uiSound('open')
    utils.drawtextSuspend()
end

--- Leave the stage the way it came: the car dissolves while the camera glides back to the
--- gameplay camera; returns once control is back
---@param dropCar boolean? the real car already stands in its place: remove it at once, no fade
local function destroyPreview(dropCar)
    stageToken += 1
    if not stage.open then return true end
    stage.open = false

    local glideOut = Scene.camGlideOut or 900
    if VehicleShow and DoesEntityExist(VehicleShow) then
        if dropCar == true then
            if GetVehiclePedIsIn(cache.ped, false) == VehicleShow then
                TaskLeaveVehicle(cache.ped, VehicleShow, 16)
                Wait(0)
            end
            DeleteVehicle(VehicleShow)
            SetEntityVisible(cache.ped, true, false)
        else
            fadeEntity(VehicleShow, GetEntityAlpha(VehicleShow), 0, Scene.carFadeOut, stageToken, true)
        end
    end
    VehicleShow, previewSpot, stageOnSpot, stageKind, stageFull = nil, nil, false, nil, false

    -- the player comes back mid-motion, while the eye follows the camera
    if stage.hidingPed then
        SetTimeout(math.floor(glideOut * 0.45), function() stage.hidingPed = false end)
    end
    stopBrowsing()
    utils.destroyPreviewCam(nil, false, glideOut, true)

    stage.hidingPed = false
    QG.garageOpen = false
    utils.drawtextResume()
    return true
end
Preview.destroy = destroyPreview

--- The real car stands on the preview spot: move the player into it, then dissolve the preview.
--- Never hide or delete the preview with the player inside: the occupant goes with it
local function plateKey(text)
    return tostring(text or ''):gsub('[^%w]', ''):upper()
end

local swapping = false

---@param real number
---@param plate string? wait for the saved props to land: mri_Qcarkeys reads the plate the moment the player sits
function Preview.swapTo(real, plate)
    local preview = VehicleShow
    if swapping or not preview or not DoesEntityExist(preview) or not DoesEntityExist(real) then return end
    swapping = true
    local ped = cache.ped
    if plate then
        local want = plateKey(plate)
        local deadline = GetGameTimer() + 3000
        while DoesEntityExist(real) and plateKey(GetVehicleNumberPlateText(real)) ~= want and GetGameTimer() < deadline do Wait(0) end
    end
    if GetVehiclePedIsIn(ped, false) == preview and DoesEntityExist(real) then
        TaskWarpPedIntoVehicle(ped, real, -1)
        local deadline = GetGameTimer() + 1000
        while GetVehiclePedIsIn(ped, false) == preview and GetGameTimer() < deadline do Wait(0) end
    end
    swapping = false
    if GetVehiclePedIsIn(ped, false) == preview then return end -- still inside: leave it for destroyPreview
    if VehicleShow == preview then VehicleShow = nil end
    SetEntityVisible(ped, true, false)
    -- the identical preview dissolves over the real car, covering its props landing
    SetTimeout(Scene.swapFadeDelay or 250, function()
        if DoesEntityExist(preview) then fadeEntity(preview, GetEntityAlpha(preview), 0, Scene.swapFade or 700, stageToken, true) end
    end)
end

--- Swap the moment the real car streams in on its spot. The server answers only after the warp,
--- so waiting for the reply left both cars in the same place through the door animation
---@param plate string?
---@return fun() stop
function Preview.watchSwap(plate)
    local preview = VehicleShow
    if not preview or not DoesEntityExist(preview) then return function() end end
    local model = GetEntityModel(preview)
    local spot = GetEntityCoords(preview)
    local watching = true
    CreateThread(function()
        local deadline = GetGameTimer() + 20000
        while watching and GetGameTimer() < deadline and DoesEntityExist(preview) do
            local pool = GetGamePool('CVehicle')
            for i = 1, #pool do
                local v = pool[i]
                if v ~= preview and GetEntityModel(v) == model and #(GetEntityCoords(v) - spot) < 2.5 then
                    Preview.swapTo(v, plate)
                    return
                end
            end
            Wait(0)
        end
    end)
    return function() watching = false end
end

local BOARD_TIMEOUT <const> = 8000
local DOOR_DRIVER <const>, DOOR_PASSENGER <const> = 0, 1

--- Nothing stands where the ped opens the driver's door (wall, car on the next spot)
---@return boolean
local function driverDoorClear(veh)
    local p = GetEntryPositionOfDoor(veh, DOOR_DRIVER)
    if #p < 1.0 then return false end
    local handle = StartShapeTestCapsule(p.x, p.y, p.z + 0.3, p.x, p.y, p.z + 1.4, 0.3, 1 | 2 | 16, veh, 7)
    local status, hit = 1, 0
    local deadline = GetGameTimer() + 500
    while status == 1 and GetGameTimer() < deadline do
        status, hit = GetShapeTestResult(handle)
        if status == 1 then Wait(0) end
    end
    return status == 2 and hit ~= 1
end

local function fadePed(ped, from, to, ms)
    local start = GetGameTimer()
    while true do
        local k = math.min((GetGameTimer() - start) / ms, 1.0)
        SetEntityAlpha(ped, math.floor(from + (to - from) * k), false)
        if k >= 1.0 then break end
        Wait(0)
    end
    if to >= 255 then ResetEntityAlpha(ped) end
end

--- The character walks into the preview car under the showroom camera, nothing in the way;
--- warped in if the walk does not make it. Returns false when there is no preview car
---@return boolean
function Preview.board()
    local veh = VehicleShow
    if not veh or not DoesEntityExist(veh) then return false end
    local ped = cache.ped
    stopBrowsing()
    stage.hidingPed = false
    SetVehicleDoorsLocked(veh, 1)
    SetEntityCollision(veh, true, true) -- frozen, but the enter animation needs its doors
    SetEntityNoCollisionEntity(ped, veh, true)

    if not IsPedInAnyVehicle(ped, false) then
        -- from the passenger side, or with the driver's door blocked, the enter task takes the passenger
        -- door and slides across: the ped fades out and comes back at the driver's door (or straight in the seat)
        local pos = GetEntityCoords(ped)
        local door = GetEntryPositionOfDoor(veh, DOOR_DRIVER)
        local clear = driverDoorClear(veh)
        local driverSide = #(pos - door) <= #(pos - GetEntryPositionOfDoor(veh, DOOR_PASSENGER))
        local flag = clear and 1 or 16 -- 1 walks to the nearest door, 16 goes straight into the seat
        if flag == 16 or not driverSide then
            fadePed(ped, 255, 0, 150)
            -- the warp-to-entry flag lets the task pick the nearest door (the passenger's): place the ped ourselves
            if flag == 1 then
                local z = math.abs(door.z - pos.z) < 2.0 and pos.z or door.z -- same floor: keep the ped's own root height
                SetEntityCoordsNoOffset(ped, door.x, door.y, z, false, false, false)
                SetEntityHeading(ped, GetEntityHeading(veh) - 90.0)
            end
        end
        TaskEnterVehicle(ped, veh, BOARD_TIMEOUT, -1, 1.0, flag, 0)
        if GetEntityAlpha(ped) < 255 then
            Wait(0)
            fadePed(ped, 0, 255, 250)
        end
        local deadline = GetGameTimer() + BOARD_TIMEOUT
        while GetGameTimer() < deadline and not IsPedInVehicle(ped, veh, false) do
            DisableAllControlActions(0)
            if GetScriptTaskStatus(ped, 0x950B6492) == 7 then break end -- enter task gave up
            Wait(0)
        end
    end
    if not IsPedInVehicle(ped, veh, false) then TaskWarpPedIntoVehicle(ped, veh, -1) end
    SetEntityCollision(veh, false, false)
    return true
end

--- Every spot of this type is taken: the car comes out nowhere, the screen says so
function Preview.spotsFull()
    return stageFull
end

--- Where the preview car stands now (the walk-in take out spawns the real car right there)
---@return vector4?
function Preview.spot()
    if VehicleShow and DoesEntityExist(VehicleShow) then
        local c = GetEntityCoords(VehicleShow)
        return vec4(c.x, c.y, c.z, GetEntityHeading(VehicleShow))
    end
    return previewSpot
end

--- The preview stands on a spot of the garage: the car comes out there, no ghost to place
function Preview.onGarageSpot()
    return stageOnSpot
end

--- Fleet entry of a garage by model
---@return FleetEntry?
local function fleetEntry(garage, model)
    local gz = garage and GarageZone[garage]
    for _, e in ipairs(utils.fleetOf(gz and gz.vehicles)) do
        if e.model == model then return e end
    end
end

--- Props of a fleet car as it leaves: the job's look (a car of an owned fleet: how it was stored), with the
--- player's livery and extras where the garage lets them
---@param unit integer? the car of an owned fleet
---@return table?
function Preview.fleetProps(garage, model, look, unit)
    local e = fleetEntry(garage, model)
    if not e then return end
    local gz = GarageZone[garage]
    local saved = unit and QG.fleetUnits and QG.fleetUnits[unit]
    if saved and saved.mods then
        local props = lib.table.deepclone(saved.mods)
        if gz.fleetLook and look then
            for k, v in pairs(utils.fleetProps(utils.fleetLookMerge(nil, look))) do props[k] = v end
        end
        return props
    end
    return utils.fleetProps(gz.fleetLook and utils.fleetLookMerge(e.look, look) or e.look)
end

RegisterNUICallback('closeUI', function(data, cb)
    SetNuiFocus(false, false)
    utils.uiSound('close')
    cb({})
    destroyPreview()
    vehCache:clear()
    QG.garageBusy = false
    if QG.impound then QG.impound.closePreview() end
end)

RegisterNUICallback('previewVehicle', function(data, cb)
    local vehName = data.model
    if not vehName or not stage.open then return cb({}) end

    stageToken += 1
    local token = stageToken
    local model = joaat(vehName)
    if not IsModelInCdimage(model) then return cb({}) end
    lib.requestModel(model, 15000)

    local first = previewSpot == nil
    local kind = utils.getCategoryByClass(GetVehicleClassFromName(model))
    local yaw, playerOut
    -- a boat in a garage with car and boat spots moves to a boat spot, and back
    if first or spotGroup(kind) ~= stageKind then
        local spot, y, out, onSpot, full = planStage(model, kind)
        previewSpot, stageOnSpot, stageKind, stageFull = spot, onSpot, spotGroup(kind), full == true
        if first then yaw, playerOut = y, out end
        if stageFull then hideParked(spot) end
    end
    -- another car was picked while this one loaded
    if token ~= stageToken then return cb({}) end

    if VehicleShow and DoesEntityExist(VehicleShow) then
        fadeEntity(VehicleShow, GetEntityAlpha(VehicleShow), 0, Scene.carFadeOut, token, true)
    end

    local veh = utils.createPreviewVeh(model, previewSpot)
    VehicleShow = veh
    SetEntityAlpha(veh, 0, false)
    SetVehicleOnGroundProperly(veh)
    SetEntityCollision(veh, false, false)
    FreezeEntityPosition(veh, true)
    SetVehicleDoorsLocked(veh, 2)

    if data.plate and not data.fleet then
        local callbackData = vehCache:get(data.plate) or lib.callback.await('mri_Qgarage:cb_server:getvehiclePropByPlate', false, data.plate)
        if callbackData and DoesEntityExist(veh) then
            vehCache:set(data.plate, callbackData)
            if callbackData.mods then
                lib.setVehicleProperties(veh, callbackData.mods)
            end
            SetVehicleEngineHealth(veh, (callbackData.engine or 1000) + 0.0)
            SetVehicleBodyHealth(veh, (callbackData.body or 1000) + 0.0)
            if callbackData.deformation then
                Deformation.set(veh, callbackData.deformation)
            end
        end
    end
    if data.fleet and DoesEntityExist(veh) then
        local garage = QG.currentGarage and QG.currentGarage.garage
        local props = Preview.fleetProps(garage, vehName, data.look, data.unit)
        if props and next(props) then lib.setVehicleProperties(veh, props) end
        local saved = data.unit and QG.fleetUnits and QG.fleetUnits[data.unit]
        if saved and saved.mods then
            SetVehicleEngineHealth(veh, (tonumber(saved.engine) or 1000) + 0.0)
            SetVehicleBodyHealth(veh, (tonumber(saved.body) or 1000) + 0.0)
            if saved.deformation then Deformation.set(veh, saved.deformation) end
        else
            local e = fleetEntry(garage, vehName)
            utils.applyFleetPerf(veh, e and e.perf)
        end
    end
    partsReady = veh

    if token ~= stageToken then return cb({ full = stageFull }) end

    if first then
        -- the camera glides from the gameplay camera while the car materializes in front of it
        local glideIn = Scene.camGlideIn or 1300
        startBrowsing()
        startStageLights()
        fadeEntity(veh, 0, 255, Scene.carReveal or 900, token, false)
        utils.createPreviewCam(veh, { yaw = yaw, glideIn = glideIn })
        if not playerOut then
            -- no free angle leaves the player out: they go mid-glide, never in a still frame
            SetTimeout(math.floor(glideIn * 0.55), function()
                if stage.open then hidePed() end
            end)
        end
    else
        fadeEntity(veh, 0, 255, Scene.carFadeIn, token, false)
        utils.createPreviewCam(veh)
    end

    cb({ full = stageFull })
end)

--- The preview car of that model once its parts are on, nil after a wait
--- (switching cars asks before the new one exists: the old one is still ready and would answer)
local function readyPreview(model)
    local hash = joaat(model)
    local function ready()
        return VehicleShow and DoesEntityExist(VehicleShow) and partsReady == VehicleShow and GetEntityModel(VehicleShow) == hash
    end
    local deadline = GetGameTimer() + 5000
    while not ready() and GetGameTimer() < deadline do Wait(50) end
    return ready() and VehicleShow or nil
end

--- NUI: what the player may pick on a fleet car (the garage lets them): liveries and extras the model really has
RegisterNUICallback('fleetLookOptions', function(data, cb)
    local garage = QG.currentGarage and QG.currentGarage.garage
    local gz = garage and GarageZone[garage]
    if not gz or not gz.fleetLook or type(data) ~= 'table' or not fleetEntry(garage, data.model) then return cb(false) end
    local veh = readyPreview(data.model)
    if not veh then return cb(false) end
    local parts = utils.lookParts(veh)
    if GetEntityModel(veh) ~= joaat(data.model) or not DoesEntityExist(veh) then return cb(false) end
    local on = {}
    for _, id in ipairs(parts.extras) do
        if parts.on[id] then on[#on + 1] = id end
    end
    cb({ kind = parts.kind, count = parts.count, livery = parts.livery, extras = parts.extras, on = on })
end)

--- NUI: the look panel opened (the player steers the camera) or closed (back to the hero shot)
RegisterNUICallback('fleetLookHold', function(data, cb)
    cb({})
    require('modules.lib.cam').hold(type(data) == 'table' and data.on == true)
end)

--- NUI: the player drags (turn, degrees) or scrolls (zoom) the camera of the look panel
RegisterNUICallback('fleetLookNudge', function(data, cb)
    cb({})
    if type(data) ~= 'table' then return end
    require('modules.lib.cam').nudge(tonumber(data.yaw) or 0.0, tonumber(data.zoom) or 0.0, tonumber(data.pitch) or 0.0)
end)

--- NUI: the player's livery and extras on the preview car
RegisterNUICallback('fleetLookApply', function(data, cb)
    cb({})
    local veh = VehicleShow
    if type(data) ~= 'table' or not veh or not DoesEntityExist(veh) then return end
    local props = utils.fleetProps(utils.fleetLookOf(data))
    lib.setVehicleProperties(veh, props)
end)

--- NUI: trunk + glovebox items of the selected vehicle
RegisterNUICallback('getVehicleStorage', function(data, cb)
    if type(data) ~= 'table' or type(data.plate) ~= 'string' then return cb(false) end
    local storage = lib.callback.await('mri_Qgarage:cb_server:getVehicleStorage', false, data.plate)
    if storage then
        -- ox only keeps client.image on the client
        local oxItems = exports.ox_inventory:Items() or {}
        for _, items in pairs(storage) do
            for _, item in ipairs(items) do
                local def = oxItems[item.name]
                item.image = def and def.client and def.client.image or nil
            end
        end
    end
    cb(storage)
end)

--- NUI: performance stats (speed/accel/braking/handling/traction) from the previewed vehicle
RegisterNUICallback('getVehicleStats', function(data, cb)
    -- Wait briefly for the preview vehicle to finish spawning (avoids a race with previewVehicle)
    local tries = 0
    while (not VehicleShow or not DoesEntityExist(VehicleShow) or partsReady ~= VehicleShow) and tries < 40 do
        Wait(50)
        tries = tries + 1
    end

    if not VehicleShow or not DoesEntityExist(VehicleShow) then
        return cb(nil)
    end

    -- one rating for the whole base (mri_Qbox), the same the customs shop shows; the preview carries the saved parts
    if GetResourceState('mri_Qbox') ~= 'started' then return cb(nil) end
    local ok, rating = pcall(function() return exports.mri_Qbox:GetVehicleRating(VehicleShow) end)
    if not ok or not rating then return cb(nil) end
    cb({
        speed = rating.speed * 100,
        acceleration = rating.acceleration * 100,
        braking = rating.braking * 100,
        traction = rating.traction * 100,
        value = rating.value,
        letter = rating.letter,
    })
end)

return Preview
