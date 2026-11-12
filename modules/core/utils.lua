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
    SetModelAsNoLongerNeeded(model)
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
---@param look table? livery and extras the player picked, when the garage lets them
---@return string? plate the fleet plate the car gets a moment after it spawns
---@return string? perf performance level, set by this client once the car is here
---@param unit integer? the car of an owned fleet
function utils.createPlyVeh ( model, coords, garage, walkIn, look, unit )
    local netId, plateOrErr, perf = lib.callback.await('mri_Qgarage:server:spawnVehicle', false, model, coords, garage, walkIn == true, look, unit)
    if not netId then
        utils.notify(plateOrErr or locale('garage.spawn_failed'), 'error')
        return
    end
    return waitForNetVehicle(netId), plateOrErr, perf
end

--- Fleet car keys: mri_Qcarkeys checks the key against the plate the moment the player sits, and the
--- fleet plate lands a moment after the car spawns; once it does, the key is announced again
---@param veh number
---@param plate string?
---@param perf string? performance level, set after the plate (the server props are on by then)
function utils.syncFleetKeys(veh, plate, perf)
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
        if perf ~= 'half' and perf ~= 'full' or not DoesEntityExist(veh) then return end
        deadline = GetGameTimer() + 2000
        while not NetworkHasControlOfEntity(veh) and GetGameTimer() < deadline do
            NetworkRequestControlOfEntity(veh)
            Wait(0)
        end
        utils.applyFleetPerf(veh, perf)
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

---@class FleetLook
---@field livery integer?
---@field modLivery integer?
---@field color1 integer?
---@field color2 integer?
---@field extras table<string, boolean>? extra id (as text, so JSON keeps it a map) -> on

---@class FleetEntry
---@field model string
---@field grade integer lowest job grade that sees it
---@field perf 'stock'|'half'|'full'
---@field limit integer cars of this entry out at once for the whole garage, 0 is no limit
---@field units integer cars of this model the job owns (owned fleet only)
---@field look FleetLook?

local FLEET_PERF <const> = { stock = true, half = true, full = true }
local FLEET_LIMIT_MAX <const> = 50

local function index(v, min, max)
    v = math.tointeger(tonumber(v))
    return v and v >= min and v <= max and v or nil
end

--- Look of a fleet car with only numbers the game takes; nil when it changes nothing
---@return FleetLook?
function utils.fleetLookOf(look)
    if type(look) ~= 'table' then return end
    local out = {
        livery = index(look.livery, 0, 99),
        modLivery = index(look.modLivery, -1, 99),
        color1 = index(look.color1, 0, 242),
        color2 = index(look.color2, 0, 242),
    }
    if type(look.extras) == 'table' then
        local extras = {}
        for id, on in pairs(look.extras) do
            local n = index(id, 0, 20)
            if n then extras[tostring(n)] = on == true end
        end
        if next(extras) then out.extras = extras end
    end
    return next(out) and out or nil
end

--- The preset look with the livery and extras the player picked (colors stay the job's)
---@param look FleetLook?
---@return FleetLook?
function utils.fleetLookMerge(look, choice)
    local picked = utils.fleetLookOf(choice)
    if not picked then return look end
    local out = look and lib.table.deepclone(look) or {}
    out.livery, out.modLivery = picked.livery, picked.modLivery
    if picked.extras then out.extras = picked.extras end
    return out
end

--- ox_lib vehicle properties of a fleet look
---@param look FleetLook?
---@return table
function utils.fleetProps(look)
    if not look then return {} end
    local props = { color1 = look.color1, color2 = look.color2, livery = look.livery, modLivery = look.modLivery }
    if look.extras then
        props.extras = {}
        for id, on in pairs(look.extras) do props.extras[tonumber(id)] = on and 0 or 1 end
    end
    return props
end

local PERF_MODS <const> = { 11, 12, 13, 15, 16 } -- engine, brakes, transmission, suspension, armor

--- Performance level of a fleet car: each part at the top (full) or the middle (half) of what the model has
---@param veh number
---@param level string?
function utils.applyFleetPerf(veh, level)
    if level ~= 'half' and level ~= 'full' then return end
    SetVehicleModKit(veh, 0)
    for _, modType in ipairs(PERF_MODS) do
        local count = GetNumVehicleMods(veh, modType)
        if count > 0 then SetVehicleMod(veh, modType, level == 'full' and count - 1 or math.floor((count - 1) / 2), false) end
    end
    ToggleVehicleMod(veh, 18, level == 'full')
end

--- Liveries and extras a car really has. A car just created reads 0 liveries until the game streams
--- them in (the second time the model is cached), so it waits a little for them to show up.
---@param veh number
---@return { kind: 'livery'|'modLivery'|nil, count: integer, livery: integer, extras: integer[], on: table<integer, boolean> }
function utils.lookParts(veh)
    local liveries, modLiveries = 0, 0
    local deadline = GetGameTimer() + 1500
    repeat
        if not DoesEntityExist(veh) then break end
        SetVehicleModKit(veh, 0)
        liveries, modLiveries = GetVehicleLiveryCount(veh), GetNumVehicleMods(veh, 48)
        if liveries > 1 or modLiveries > 0 then break end
        Wait(50)
    until GetGameTimer() > deadline
    local extras, on = {}, {}
    for id = 0, 20 do
        if DoesEntityExist(veh) and DoesExtraExist(veh, id) then
            extras[#extras + 1] = id
            on[id] = IsVehicleExtraTurnedOn(veh, id)
        end
    end
    -- old style liveries are in the model; newer cars carry them as a mod, where the stock look (-1) counts as the first
    local kind = liveries > 1 and 'livery' or modLiveries > 0 and 'modLivery' or nil
    return {
        kind = kind,
        count = kind == 'livery' and liveries or kind == 'modLivery' and modLiveries + 1 or 0,
        livery = kind == 'livery' and math.max(GetVehicleLivery(veh), 0) or kind == 'modLivery' and GetVehicleMod(veh, 48) + 1 or 0,
        extras = extras,
        on = on,
    }
end

local function platePrefix(v)
    return type(v) == 'string' and (v:upper():gsub('[^%w]', '')):sub(1, 4) or ''
end

--- Plate start the admin typed for the garage's fleet ('' when left empty) and numbered (lowest free number instead of random digits)
---@return string prefix, boolean numbered
function utils.fleetPlateSaved(gz)
    if type(gz) ~= 'table' then return '', false end
    if gz.fleetPlate ~= nil then return platePrefix(gz.fleetPlate), gz.fleetNumbered == true end
    -- saved before the plate moved to the garage: the first car that had one
    for _, v in ipairs(type(gz.vehicles) == 'table' and gz.vehicles or {}) do
        if type(v) == 'table' and platePrefix(v.plate) ~= '' then return platePrefix(v.plate), v.numbered == true end
    end
    return '', false
end

--- Plate start of a job's fleet left empty: the job's short name (LSPD, EMS), the initials (LS Customs is LSC) or the first 3 letters
---@param job string|table<string, number>?
---@return string
function utils.fleetJobPrefix(job)
    if type(job) == 'table' then
        local only = next(job)
        if not only or next(job, only) then return '' end -- several jobs share it: no single name to take
        job = only
    end
    if type(job) ~= 'string' or job == '' then return '' end
    local ok, jobs = pcall(function() return exports.qbx_core:GetJobs() end)
    local label = ok and type(jobs) == 'table' and jobs[job] and jobs[job].label or job
    local words = {}
    for w in tostring(label):gmatch('%w+') do words[#words + 1] = w end
    if #words == 1 and #words[1] <= 4 and words[1]:upper() == words[1] then return words[1] end
    if #words > 1 then
        local initials = ''
        for _, w in ipairs(words) do initials = initials .. (w:upper() == w and w or w:sub(1, 1)) end
        initials = platePrefix(initials)
        if #initials >= 2 then return initials end
    end
    return platePrefix(#words == 1 and words[1] or job):sub(1, 3)
end

--- Owned fleet: the job's cars stay in the database with their tuning (the default lends a fresh car each time)
function utils.fleetOwned(gz)
    return type(gz) == 'table' and gz.fleetMode == 'owned'
end

--- Plate of the garage's fleet cars: what the admin typed, else the job's prefix
---@return string prefix, boolean numbered
function utils.fleetPlateOf(gz)
    local prefix, numbered = utils.fleetPlateSaved(gz)
    if prefix == '' and type(gz) == 'table' then prefix = utils.fleetJobPrefix(gz.job) end
    return prefix, numbered
end

--- Fleet of a job garage; garages saved before the fleet list plain model names
---@param list table?
---@return FleetEntry[]
function utils.fleetOf(list)
    local out = {}
    for _, v in ipairs(type(list) == 'table' and list or {}) do
        if type(v) == 'string' then v = { model = v } end
        if type(v) == 'table' and type(v.model) == 'string' and v.model ~= '' then
            out[#out + 1] = {
                model = v.model,
                grade = math.max(math.tointeger(tonumber(v.grade)) or 0, 0),
                perf = FLEET_PERF[v.perf] and v.perf or 'stock',
                limit = index(v.limit, 0, FLEET_LIMIT_MAX) or 0,
                units = index(v.units, 1, FLEET_LIMIT_MAX) or 1,
                look = utils.fleetLookOf(v.look),
            }
        end
    end
    return out
end
