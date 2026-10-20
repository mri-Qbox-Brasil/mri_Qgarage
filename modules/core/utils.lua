utils = {}
utils.string = {}

local server = IsDuplicityVersion()

---@param rot vector3
local RotationToDirection = function(rot)
    local rotZ = math.rad(rot.z)
    local rotX = math.rad(rot.x)
    local cosOfRotX = math.abs(math.cos(rotX))
    return vector3(-math.sin(rotZ) * cosOfRotX, math.cos(rotZ) * cosOfRotX, math.sin(rotX))
end

function utils.string.trim(s)
    if not s or type(s) ~= 'string' then return end
    local trimmed = s:gsub('^%s*(.-)%s*$', '%1')
    return trimmed
end

function utils.string.isEmpty(s)
    return s:match("^%s*$")
end

function utils.raycastCam(distance)
    local camRot = GetGameplayCamRot()
    local camPos = GetGameplayCamCoord()
    local dir = RotationToDirection(camRot)
    local dest = camPos + (dir * distance)
    local ray = StartShapeTestRay(camPos, dest, 17, -1, 0)
    local _, hit, endPos = GetShapeTestResult(ray)
    if hit == 0 then endPos = dest end
    local inwater, watercoords = TestProbeAgainstWater(camPos.x, camPos.y, camPos.z, endPos.x, endPos.y, endPos.z)
    return hit, endPos, inwater, watercoords
end

function utils.notify(msg, type, duration)
    lib.notify({
        description = msg,
        type = type,
        duration = duration or 5000
    })
end

local shownText = nil -- last interaction text, so the garage screen can hide it and bring it back
local textSuspended = false

local function showText(text, icon)
    lib.showTextUI(text, {
        position = "right-center",
        icon = icon or '',
        style = {
            borderRadius = 5,
        }
    })
end

function utils.drawtext (type, text, icon)
    if type == 'show' then
        shownText = { text = text, icon = icon }
        if not textSuspended then showText(text, icon) end
    elseif type == 'hide' then
        shownText = nil
        lib.hideTextUI()
    end
end

--- Hide the interaction text while the garage screen is open
function utils.drawtextSuspend()
    textSuspended = true
    if shownText then lib.hideTextUI() end
end

function utils.drawtextResume()
    textSuspended = false
    if shownText then showText(shownText.text, shownText.icon) end
end

local uiSounds -- data/sounds.json, loaded on first use

--- Native GTA frontend sound for a garage UI moment (open, navigate, confirm, error...)
---@param kind string key in data/sounds.json
function utils.uiSound(kind)
    uiSounds = uiSounds or lib.loadJson('data.sounds') or {}
    if uiSounds.enabled == false then return end
    local s = uiSounds[kind]
    if type(s) ~= 'table' or not s.name or not s.set then return end
    PlaySoundFrontend(-1, s.name, s.set, true)
end

function utils.createMenu( data )
    lib.registerContext(data)
    lib.showContext(data.id)
end

utils.previewCam = nil

---@param opts table? passed to the orbit cam (easeIn, radius...)
function utils.createPreviewCam(vehicle, opts)
    if not DoesEntityExist(vehicle) then return end
    if Config.DisableVehicleCamera then return end

    -- Delegated to the showroom auto-orbit module (client-only, lazy require).
    local cam = require 'modules.lib.cam'
    utils.previewCam = cam.create(vehicle, opts)
end

---@param easeOut number? ms back to gameplay
---@param glideOut number? ms gliding back to the gameplay camera
---@param wait boolean? block until it is back
function utils.destroyPreviewCam(_, enterVehicle, glideOut, wait)
    if not utils.previewCam then return end

    if enterVehicle then
        DoScreenFadeOut(500)
        Wait(1000)
        DoScreenFadeIn(500)
    end

    local cam = require 'modules.lib.cam'
    utils.previewCam = nil
    cam.destroy(glideOut, wait)
end

function utils.createTargetPed(model, coords, options)
    local newoptions = {}
    local qbtd = nil --- qb-target distance options
    
    lib.requestModel(model, 150000)
    local ped = CreatePed(0, model, coords.x, coords.y, coords.z - 1, coords.w, false, false)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    FreezeEntityPosition(ped, true)

    if type(options) == "table" and #options > 0 then
        for i=1, #options do
            local data = options[i]
            local opt = {
                name = data.name,
                label = data.label,
                icon = data.icon,
            }
            if Config.Target == "ox" then
                opt.groups = data.groups
                opt.distance = data.distance
                opt.onSelect = data.action
            elseif Config.Target == "qb" then
                opt.job = data.groups
                opt.gang = data.groups
                opt.action = data.action
            end
            qbtd = data.distance
            newoptions[#newoptions+1] = opt
        end
    end

    if #newoptions > 0 then
        if Config.Target == "ox" then
            exports.ox_target:addLocalEntity(ped, newoptions)
        elseif Config.Target == "qb" then
            local param = {
                options = newoptions,
                distance = qbtd
            }
            exports['qb-target']:AddTargetEntity(ped, param)
        end
    end

    return ped
end

function utils.removeTargetPed(entity, label)
    if DoesEntityExist(entity) then
        if Config.Target == "ox" then
            exports.ox_target:removeLocalEntity(entity, label)
            DeleteEntity(entity)
        elseif Config.Target == "qb" then
            exports['qb-target']:RemoveTargetEntity(entity, label)
            DeleteEntity(entity)
        end
    end
end

function utils.getColorLevel(level)
    if not level then return end
    return level < 25 and "red" or level >= 25 and level < 50 and  "#E86405" or level >= 50 and level < 75 and "#E8AC05" or level >= 75 and "green"
end

function utils.getPlate ( vehicle )
    if not DoesEntityExist(vehicle) then return end
    local vehPlate = GetVehicleNumberPlateText(vehicle)
    return utils.string.trim(vehPlate)
end

function utils.getCategoryByClass ( vehType )
    local class = {
        [8] = "motorcycle",
        [13] = "cycles",
        [14] = "boat",
        [15] = "helicopter",
        [16] = "planes",
    }
    return class[vehType] or "car"
end


function utils.setFuel(vehicle, fuel)
    Wait(100)
    if Config.FuelScript == "ox_fuel" then
        Entity(vehicle).state.fuel = fuel or 100
    elseif GetResourceState(Config.FuelScript) == 'started' then
        exports[Config.FuelScript]:SetFuel(vehicle, fuel or 100)
    end
end

function utils.getFuel(vehicle)
    if Config.FuelScript == "ox_fuel" then
        local s = Entity(vehicle).state
        return (s and s.fuel) or 100
    elseif GetResourceState(Config.FuelScript) == 'started' then
        return exports[Config.FuelScript]:GetFuel(vehicle)
    end
    return 100
end

--- The entity reaches this client some time after the server creates it
---@return number? vehicle
local function waitForNetVehicle(netId)
    local arrived = pcall(lib.waitFor, function()
        if NetworkDoesEntityExistWithNetworkId(netId) then return true end
    end, nil, 10000)
    if not arrived then
        utils.notify(locale('garage.spawn_failed'), 'error')
        return
    end
    local veh = NetworkGetEntityFromNetworkId(netId)
    SetVehicleHasBeenOwnedByPlayer(veh, true)
    SetVehicleNeedsToBeHotwired(veh, false)
    SetVehRadioStation(veh, 'OFF')
    return veh
end
utils.awaitNetVehicle = waitForNetVehicle

--- Take a stored vehicle out through the server (model, props and state come from the database)
---@param req {plate: string, garage: string?, coords: vector4, depot: boolean?, vehClass: number?, warp: boolean?, police: boolean?}
---@return number? vehicle
---@return table? info {plate, fuel, deformation, vehicle_name, keysIn}
function utils.takeOutVehicle ( req )
    local netId, info = lib.callback.await('mri_Qgarage:cb_server:takeOutVehicle', false, req)
    if not netId then
        utils.notify(info or locale('garage.spawn_failed'), 'error')
        return
    end
    local veh = waitForNetVehicle(netId)
    -- the server keeps the take out pending until this confirm, and puts the car back without it
    if not veh then
        TriggerServerEvent('mri_Qgarage:server:takeOutCancel')
        return
    end
    local confirmed, err = lib.callback.await('mri_Qgarage:cb_server:takeOutConfirm', false, netId)
    if not confirmed then
        utils.notify(err or locale('garage.spawn_failed'), 'error')
        return
    end
    return veh, info
end

--- Keys for a car the player owns, given once: mri_Qcarkeys also hooks vehiclekeys:client:SetOwner
---@param plate string
---@param keyInside boolean? stored with the key in the ignition: it comes back inside, not in the pocket
---@param waitMs number? wait until mri_Qcarkeys registers the key (it checks it the moment the player sits)
function utils.giveKeys(plate, keyInside, waitMs)
    plate = utils.string.trim(plate)
    if GetResourceState('mri_Qcarkeys') == 'started' then
        if not Config.GiveKeys.onspawn or keyInside or exports.mri_Qcarkeys:HavePermanentKey(plate) then return end
        exports.mri_Qcarkeys:GiveKeyItem(plate)
        local deadline = GetGameTimer() + (waitMs or 0)
        while GetGameTimer() < deadline and not exports.mri_Qcarkeys:HavePermanentKey(plate) do Wait(50) end
    elseif Config.GiveKeys.tempkeys then
        TriggerEvent('vehiclekeys:client:SetOwner', plate)
    end
end

--- A stored car just taken out: fuel, dents, key state and keys as they were saved
---@param veh number
---@param info {plate: string, fuel: number?, deformation: table?, keysIn: boolean?}
function utils.handVehicle(veh, info)
    SetVehicleOnGroundProperly(veh)
    utils.setFuel(veh, info.fuel or 100)
    if info.deformation then (require 'modules.lib.deformation').set(veh, info.deformation) end
    if info.keysIn ~= nil then Entity(veh).state:set('keysIn', info.keysIn == true, true) end
    utils.giveKeys(info.plate or GetVehicleNumberPlateText(veh), info.keysIn == true)
end

--- Spawn a fleet car of a job garage through the server
---@param model string
---@param coords vector4
---@param garage string? job garage whose fleet has the model
---@param walkIn boolean? scene take out: the server puts the player in
---@return number? vehicle
---@return string? plate the fleet plate the car gets a moment after it spawns
function utils.createPlyVeh ( model, coords, garage, walkIn )
    local netId, plateOrErr = lib.callback.await('mri_Qgarage:server:spawnVehicle', false, model, coords, garage, walkIn == true)
    if not netId then
        utils.notify(plateOrErr or locale('garage.spawn_failed'), 'error')
        return
    end
    return waitForNetVehicle(netId), plateOrErr
end

--- Fleet car keys: mri_Qcarkeys checks the key against the plate the moment the player sits, and the
--- fleet plate lands a moment after the car spawns; once it does, the key is announced again
---@param veh number
---@param plate string?
function utils.syncFleetKeys(veh, plate)
    if not plate then return end
    CreateThread(function()
        local want = utils.string.trim(plate)
        local deadline = GetGameTimer() + 5000
        while DoesEntityExist(veh) and utils.getPlate(veh) ~= want and GetGameTimer() < deadline do Wait(50) end
        if GetResourceState('mri_Qcarkeys') == 'started' then
            -- its own temp key event: inside that car it re-checks the key and starts the engine
            TriggerEvent('mm_carkeys:client:addtempkeys', want)
        else
            TriggerEvent('vehiclekeys:client:SetOwner', want)
        end
    end)
end

--- Spawn a LOCAL preview/display vehicle (visual-only, for this client). Never
--- networked: showroom/display cars don't need it, and client-side networked
--- entities are discouraged under OneSync. Persistent world cars go through
--- createPlyVeh (server-side spawn). The `network` arg is accepted but ignored.
function utils.createPreviewVeh ( model, coords, cb )
    lib.requestModel(model, 150000)
    local veh = CreateVehicle(model, coords.x, coords.y, coords.z, coords.w, false, false)
    SetVehicleHasBeenOwnedByPlayer(veh, true)
    SetVehicleNeedsToBeHotwired(veh, false)
    SetVehRadioStation(veh, 'OFF')
    SetModelAsNoLongerNeeded(model)
    if cb then cb(veh) else return veh end
end

function utils.garageType ( data )
    local result = ""
    for i=1, #data do
        local class = data[i]
        result = result .. ("%s%s"):format(class, data[i + 1] and ", " or "")
    end
    return result
end

function utils.GangCheck ( data )
    local configGang = data.gang
    local playergang = fw.player.gang
    local allowed = false
    if type(configGang) == 'table' then
        local grade = configGang[playergang.name]
        allowed = grade and playergang.grade >= grade
    elseif type(configGang) == 'string' then
        if playergang.name == configGang then
            allowed = true
        end
    end
    return allowed
end

function utils.JobCheck ( data )
    local configJob = data.job
    local playerjob = fw.player.job
    local allowed = false

    if type(configJob) == 'table' then
        local grade = configJob[playerjob.name]
        allowed = grade and playerjob.grade >= grade
    elseif type(configJob) == 'string' then
        if playerjob.name == configJob then
            allowed = true
        end
    end
    return allowed
end

if server then
    function utils.notify(src, msg, type, duration)
        lib.notify(src, {
            description = msg,
            type = type,
            duration = duration or 5000
        })
    end
end

--- Grade a fleet car is checked against: the player's grade in a job the garage lists, 0 when access came another way
---@param jobRule string|table<string, integer>? the garage job rule
---@param job {name: string, grade: integer|{level: integer}}?
---@return integer
function utils.fleetGrade(jobRule, job)
    if not job then return 0 end
    local listed = type(jobRule) == 'table' and jobRule[job.name] ~= nil or jobRule == job.name
    if not listed then return 0 end
    return (type(job.grade) == 'table' and job.grade.level or job.grade) or 0
end

--- Fleet of a job garage as {model, grade, plate}; garages saved before the fleet list plain model names
---@param list table?
---@return {model: string, grade: integer, plate: string}[]
function utils.fleetOf(list)
    local out = {}
    for _, v in ipairs(type(list) == 'table' and list or {}) do
        if type(v) == 'string' then v = { model = v } end
        if type(v) == 'table' and type(v.model) == 'string' and v.model ~= '' then
            local plate = type(v.plate) == 'string' and (v.plate:upper():gsub('[^%w]', '')) or ''
            out[#out + 1] = { model = v.model, grade = math.max(math.tointeger(tonumber(v.grade)) or 0, 0), plate = plate:sub(1, 4) }
        end
    end
    return out
end
