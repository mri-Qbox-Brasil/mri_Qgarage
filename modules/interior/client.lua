--- Instanced interior engine (client) — walk-in garage interior.
--- Adapted from Lunar Garage (client/interior.lua), wired to our fw/utils/data.
---
--- Flow: fade out -> save exit coords -> (load IPL) -> enter private bucket ->
--- teleport to insideSpawn -> spawn stored vehicles (local) on the spots -> fade in.
--- Sitting in a display car and pressing the key takes it out; the exit point
--- returns the player to where they came from.
---
--- Phase 1 of the interiors system. See docs/INTERIORS_PLAN.md.

local interiorData = Interiors -- defaults + runtime JSON overrides (modules/core/data.lua)
local Deformation = require 'modules.lib.deformation'

local KEY <const> = (Config.Interior and Config.Interior.key) or 38 -- default: E

local state = {
    busy = false,
    garage = nil,      -- active garage name
    template = nil,    -- interior template from the Interiors catalog (data/interiors.json)
    entities = {},     -- spawned display vehicles
    lastCoords = nil,  -- where the player entered from (vec4)
    point = nil,       -- exit lib.points
}

--- entity -> plate, for the display vehicles (local vehicles can't hold statebags)
local displayPlates = {}

local function clearDisplay()
    for _, ent in ipairs(state.entities) do
        if DoesEntityExist(ent) then
            SetEntityAsMissionEntity(ent, true, true)
            DeleteEntity(ent)
        end
        displayPlates[ent] = nil
    end
    state.entities = {}
end

--- Flatten the interior's Vehicles table into a flat spot list. Accepts BOTH
--- shapes: nested rows ({ [1] = { spot, ... } }) and a flat array ({ spot, ... }).
--- A "spot" may be a vec4 OR a plain {x,y,z,w} table (after the JSON round-trip
--- vec4s become plain tables — detect by the presence of an `x` field).
local function flattenSpots(vehiclesTbl)
    local spots = {}
    if type(vehiclesTbl) ~= 'table' then return spots end
    for _, entry in pairs(vehiclesTbl) do
        if type(entry) == 'table' and entry.x == nil then
            -- nested row of spots
            for _, spot in ipairs(entry) do
                spots[#spots + 1] = spot
            end
        elseif entry ~= nil then
            -- flat spot (vec4 or plain {x,y,z,w})
            spots[#spots + 1] = entry
        end
    end
    return spots
end

local function resolveSpawnCoords()
    local g = state.garage and GarageZone[state.garage]
    -- Explicit exit point (admin-defined) wins over the generic spawn point.
    if g and g.exitPoint then
        local e = g.exitPoint
        return vec4(e.x, e.y, e.z, e.w or 0.0)
    end
    if g and g.spawnPoint and g.spawnPoint[1] then
        -- spawnPoint comes from garages.json as a plain {x,y,z,w} table, so wrap
        -- it in a real vec4 (needed for the .xyz swizzle used below).
        local s = g.spawnPoint[1]
        return vec4(s.x, s.y, s.z, s.w or 0.0)
    end
    -- Fallback: just in front of where the player entered.
    local c = state.lastCoords
    if c then
        return vec4(c.x, c.y, c.z, c.w or GetEntityHeading(cache.ped))
    end
end

--- Leave the interior: delete display cars, reset bucket, teleport back out.
--- `arrive` (optional): runs while faded out instead of returning the ped to the
--- entrance — the retrieve flow uses it to drop the player into their car.
local function exitInterior(arrive)
    if not state.garage or state.busy then return end
    state.busy = true

    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(50) end

    clearDisplay()
    if state.point then state.point:remove() state.point = nil end
    lib.hideTextUI()

    TriggerServerEvent('mri_Qgarage:interior:exit')
    Wait(500)

    if arrive then
        -- Guard the takeout callback: if it errors, we STILL reset state below, so the
        -- interior engine never gets stuck (a stuck state.garage silently blocks
        -- re-entering and the admin test mode).
        pcall(arrive)
    else
        local back = state.lastCoords
        if back then
            SetEntityCoords(cache.ped, back.x, back.y, back.z, false, false, false, false)
            if back.w then SetEntityHeading(cache.ped, back.w) end
        end
    end

    if state.template and state.template.ipl then
        RemoveIpl(state.template.ipl)
    end

    state.garage, state.template, state.testMode = nil, nil, nil
    state.previewKeys, state.previewIndex, state.previewKey = nil, nil, nil
    Wait(500)
    DoScreenFadeIn(500)
    state.busy = false
end
exports('exitGarageInterior', exitInterior)

--- Take the selected stored vehicle out: leave the interior and spawn the car at
--- the exit point WITH the player already in the driver seat.
local function takeOutVehicle(plate, model)
    if not plate or not model then return end
    local garage = state.garage
    local spawnCoords = resolveSpawnCoords()

    if not spawnCoords then
        utils.notify(locale('garage.no_spawn_takeout'), 'error')
        exitInterior()
        return
    end

    local gdata = GarageZone[garage]
    local exitCam = gdata and gdata.exitCameraPoint -- optional admin-defined cinematic
    local cam

    exitInterior(function()
        -- Faded out and back in the world bucket: place the player at the exit
        -- point, spawn the car there, and warp them into the driver seat.
        SetEntityCoords(cache.ped, spawnCoords.x, spawnCoords.y, spawnCoords.z, false, false, false, false)
        if spawnCoords.w then SetEntityHeading(cache.ped, spawnCoords.w) end

        local tries = 0
        while not HasCollisionLoadedAroundEntity(cache.ped) and tries < 100 do
            RequestCollisionAtCoord(spawnCoords.x, spawnCoords.y, spawnCoords.z)
            Wait(10)
            tries = tries + 1
        end

        -- the server spawns it with the player already driving, so this client owns it right away
        local veh, info = utils.takeOutVehicle({ plate = plate, garage = garage, coords = spawnCoords, warp = true })
        if not veh then return end

        utils.setFuel(veh, info.fuel or 100)
        if info.deformation then Deformation.set(veh, info.deformation) end
        SetVehicleOnGroundProperly(veh)
        TaskWarpPedIntoVehicle(cache.ped, veh, -1)

        -- You're driving out, so hand it over ready to go: key in the ignition (keysIn)
        -- + engine running, so mri_Qcarkeys doesn't kill it and you don't press Z.
        if GetResourceState('mri_Qcarkeys') == 'started' then
            Entity(veh).state:set('keysIn', true, true)
        end
        SetVehicleEngineOn(veh, true, true, false)

        -- Give keys exactly once: mri_Qcarkeys (GiveKeyItem) OR the legacy event,
        -- never both — mri_Qcarkeys also hooks vehiclekeys:client:SetOwner.
        if GetResourceState('mri_Qcarkeys') == 'started' then
            if Config.GiveKeys and Config.GiveKeys.onspawn and not exports.mri_Qcarkeys:HavePermanentKey(plate) then
                exports.mri_Qcarkeys:GiveKeyItem(plate)
            end
        else
            TriggerEvent('vehiclekeys:client:SetOwner', plate)
        end

        -- Exit cinematic: set the camera up while still black so exitInterior's fade-in
        -- reveals it (released below once we're back).
        if exitCam then
            cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', exitCam.x, exitCam.y, exitCam.z,
                exitCam.rx or 0.0, exitCam.ry or 0.0, exitCam.rz or 0.0, exitCam.fov or 50.0, false, 0)
            SetCamActive(cam, true)
            RenderScriptCams(true, false, 0, true, true)
        end
    end)

    -- Hold the exit cinematic a beat (controls locked), then blend back to gameplay.
    if cam then
        local deadline = GetGameTimer() + 2500
        while GetGameTimer() < deadline do
            DisableControlAction(0, 71, true) -- accelerate
            DisableControlAction(0, 72, true) -- brake/reverse
            DisableControlAction(0, 59, true) -- steer
            DisableControlAction(0, 75, true) -- leave vehicle
            Wait(0)
        end
        RenderScriptCams(false, true, 800, true, true)
        DestroyCam(cam, false)
    end
end

--- Enter one of your stored (display) cars and DRIVE it to the interior exit to take
--- it out (no instant [E]). Stepping out re-freezes the car where you left it.
local drivingDisplay = nil
lib.onCache('vehicle', function(veh)
    -- Re-freeze the display we just stepped out of, so it stays put.
    if drivingDisplay and drivingDisplay ~= veh and DoesEntityExist(drivingDisplay) then
        FreezeEntityPosition(drivingDisplay, true)
        SetVehicleOnGroundProperly(drivingDisplay)
    end
    drivingDisplay = nil

    if not state.garage then return end
    local plate = veh and displayPlates[veh]
    if not plate then
        lib.hideTextUI()
        return
    end

    drivingDisplay = veh
    -- Make the car drivable: unfreeze, register as networked (physics + other scripts
    -- work, and mri_mechanic's net-id reads stop warning), engine on.
    if DoesEntityExist(veh) then
        if not NetworkGetEntityIsNetworked(veh) then NetworkRegisterEntityAsNetworked(veh) end
        FreezeEntityPosition(veh, false)
        SetVehicleDoorsLocked(veh, 1)
        SetVehicleEngineOn(veh, true, true, false)
        -- "Key in the ignition": use mri_Qcarkeys's own keysIn statebag (its native
        -- mechanism when keepKeysInVehicle is on) so you can drive your own car to the
        -- exit — no temp-key item hack. It's local to this private interior; the world
        -- car still uses the permanent key that takeOutVehicle re-gives on spawn.
        if GetResourceState('mri_Qcarkeys') == 'started' then
            Entity(veh).state:set('keysIn', true, true)
        end
    end

    -- If the admin defined a car exit INSIDE the interior (exitSpawn, set with [G]),
    -- drive to it to take the car out. Otherwise there's no in-interior car door
    -- (e.g. elevator-only interiors) — press [E] to take it out on the spot. Either
    -- way the car then spawns in the world at the garage's exit point.
    local exit = state.template and state.template.exitSpawn
    if exit then
        lib.showTextUI(locale('garage.drive_to_exit'), { position = 'right-center' })
        CreateThread(function()
            local armed = false -- only arm after moving away, so a car parked on the exit doesn't fire instantly
            while state.garage and not state.busy and cache.vehicle == veh do
                local d = #(GetEntityCoords(veh) - vec3(exit.x, exit.y, exit.z))
                if not armed and d > 6.0 then armed = true end
                if armed and d < 3.5 then
                    lib.hideTextUI()
                    takeOutVehicle(plate, GetEntityModel(veh))
                    break
                end
                Wait(100)
            end
        end)
    else
        lib.showTextUI(('[%s] Retirar veículo'):format('E'), { position = 'right-center' })
        CreateThread(function()
            while state.garage and not state.busy and cache.vehicle == veh do
                if IsControlJustPressed(0, KEY) then
                    lib.hideTextUI()
                    takeOutVehicle(plate, GetEntityModel(veh))
                    break
                end
                Wait(0)
            end
        end)
    end
end)

--- The interior keys assigned to a garage.
---@param gdata table
---@return string[]
local function garageInteriorKeys(gdata)
    return (type(gdata.interiors) == 'table' and gdata.interiors) or {}
end

--- Gating: a garage flagged `requireInterior` can only be used (store/retrieve)
--- by players who own one of its interiors. Non-gated garages always allow use.
---@param garage string
---@return boolean
local function canUseGatedGarage(garage)
    local gdata = GarageZone[garage]
    if not gdata or not gdata.requireInterior then return true end
    if not Config.Interior or not Config.Interior.enable then return true end
    if #garageInteriorKeys(gdata) == 0 then return true end
    return lib.callback.await('mri_Qgarage:interior:owns', false, garage) and true or false
end
exports('canUseGatedGarage', canUseGatedGarage)

--- Are the interior's entry coords usable? Guards against bad hand/JSON edits
--- (a nil x/y/z passed to a native throws and would soft-lock a fade).
local function validSpawn(s)
    return type(s) == 'table' and type(s.x) == 'number' and type(s.y) == 'number'
        and type(s.z) == 'number' and type(s.w) == 'number'
end

--- Core teleport into a template: fade-safe positioning + collision + IPL
--- refresh (no bucket / no cars). Shared by walk-in and the preview switch.
--- Caller must have already validated template.insideSpawn (validSpawn).
local function teleportIntoTemplate(template)
    local spawn = template.insideSpawn
    if type(template.ipl) == 'string' then RequestIpl(template.ipl) end
    SetEntityCoords(cache.ped, spawn.x, spawn.y, spawn.z, false, false, false, false)
    SetEntityHeading(cache.ped, spawn.w)
    SetGameplayCamRelativeHeading(0.0)
    FreezeEntityPosition(cache.ped, true)
    local tries = 0
    while not HasCollisionLoadedAroundEntity(cache.ped) and tries < 100 do
        RequestCollisionAtCoord(spawn.x, spawn.y, spawn.z)
        Wait(25)
        tries = tries + 1
    end
    if type(template.ipl) == 'string' then
        local id = template.interiorId or GetInteriorAtCoords(spawn.x, spawn.y, spawn.z)
        if id and id ~= 0 then RefreshInterior(id) end
    end
    FreezeEntityPosition(cache.ped, false)
end

--- (Re)create the "walk to the entrance + [E] to leave" exit point.
local function makeExitPoint(spawn)
    if state.point then state.point:remove() state.point = nil end
    state.point = lib.points.new({
        coords = vec3(spawn.x, spawn.y, spawn.z),
        distance = 3.0,
        onExit = function() lib.hideTextUI() end,
        -- Show the hint in `nearby` (idempotent) and only on foot, so sitting in a
        -- display car parked on the entrance doesn't clobber/steal the prompt.
        nearby = function(self)
            if self.currentDistance < 2.5 and not cache.vehicle then
                lib.showTextUI(locale('garage.exit_garage'), { position = 'left-center' })
                if IsControlJustPressed(0, KEY) then exitInterior() end
            end
        end
    })
end

--- Preview only: jump straight to another interior without leaving test mode.
local function switchPreview(key, idx)
    if state.busy then return end
    local template = interiorData[key]
    if not template or not validSpawn(template.insideSpawn) then
        utils.notify(locale('garage.interior_no_coords', tostring(key)), 'error')
        return
    end
    state.busy = true
    DoScreenFadeOut(300)
    while not IsScreenFadedOut() do Wait(50) end
    state.template, state.previewKey, state.previewIndex = template, key, idx
    -- Protected: a bad edit must never leave us stuck on a black screen.
    local ok = pcall(teleportIntoTemplate, template)
    if not ok then utils.notify(locale('garage.interior_load_fail'), 'error') end
    DoScreenFadeIn(300)
    state.busy = false
end

local function cyclePreview(dir)
    local keys = state.previewKeys
    if not keys or #keys == 0 then return end
    local n = #keys
    local idx = state.previewIndex or 1
    -- Step in `dir`, skipping any interiors deleted mid-preview.
    for _ = 1, n do
        idx = ((idx - 1 + dir) % n) + 1
        if interiorData[keys[idx]] then
            switchPreview(keys[idx], idx)
            return
        end
    end
end

--- Preview navigator: persistent hint + arrow-key cycling + backspace to exit.
local function startPreviewNav()
    CreateThread(function()
        while state.testMode and state.garage == '__preview__' do
            local label = (state.previewKey or '?'):gsub('_', ' ')
            lib.showTextUI(('Testando: %s  (%d/%d)\n[← / →] trocar interior   ·   [G] definir saída aqui   ·   [E] sair'):format(
                label, state.previewIndex or 1, #(state.previewKeys or {})), { position = 'top-center' })
            if not state.busy then
                if IsControlJustPressed(0, 174) then         -- arrow left
                    cyclePreview(-1)
                elseif IsControlJustPressed(0, 175) then     -- arrow right
                    cyclePreview(1)
                elseif IsControlJustPressed(0, 47) then      -- G: set the car exit (drive-out) point here
                    local key = state.previewKey
                    if key then
                        local c = GetEntityCoords(cache.ped)
                        local exitSpawn = {
                            x = math.floor(c.x * 1000) / 1000,
                            y = math.floor(c.y * 1000) / 1000,
                            z = math.floor(c.z * 1000) / 1000,
                            w = math.floor(GetEntityHeading(cache.ped) * 100) / 100,
                        }
                        Interiors[key] = Interiors[key] or {}
                        Interiors[key].exitSpawn = exitSpawn
                        TriggerServerEvent('mri_Qgarage:server:saveInterior', { key = key, exitSpawn = exitSpawn })
                        utils.notify(locale('garage.interior_exit_set'), 'success')
                    end
                elseif IsControlJustPressed(0, KEY) then     -- E: exit test
                    exitInterior()
                    break
                end
            end
            Wait(0)
        end
        lib.hideTextUI()
    end)
end

--- Enter a garage's instanced interior.
---@param garage string
---@param interiorKey string? which interior to enter (defaults to the first)
local function enterInterior(garage, interiorKey)
    if state.busy or state.garage then return end
    local isPreview = state.testMode == true
    if not isPreview and (not Config.Interior or not Config.Interior.enable) then return end
    local gdata = garage and GarageZone[garage]

    -- A garage-less preview (admin testing an interior) needs an explicit key.
    if not gdata and not isPreview then
        utils.notify(locale('garage.no_interior'), 'error')
        return
    end

    local key = interiorKey or (gdata and garageInteriorKeys(gdata)[1])
    local template = key and interiorData[key]
    if not template or not validSpawn(template.insideSpawn) then
        utils.notify(locale('garage.interior_no_coords', tostring(key)), 'error')
        -- clear any preview flags a caller set before entering, so a bad key
        -- never leaves the machine in a stale "testMode" state.
        state.testMode, state.previewKeys, state.previewIndex, state.previewKey = nil, nil, nil, nil
        return
    end

    state.busy = true
    DoScreenFadeOut(500)
    while not IsScreenFadedOut() do Wait(50) end

    state.lastCoords = vec(GetEntityCoords(cache.ped), GetEntityHeading(cache.ped))
    state.garage = garage
    state.template = template

    local ok = lib.callback.await('mri_Qgarage:interior:enter', false, garage)
    if not ok then
        state.busy, state.garage, state.template = false, nil, nil
        state.testMode, state.previewKeys, state.previewIndex, state.previewKey = nil, nil, nil, nil
        DoScreenFadeIn(500)
        utils.notify(locale('garage.interior_enter_fail'), 'error')
        return
    end

    -- Protected teleport (coords are validated, but never let a native throw
    -- leave us stuck on a black screen mid-fade).
    if not pcall(teleportIntoTemplate, template) then
        utils.notify(locale('garage.interior_load_fail'), 'error')
    end

    local spawn = template.insideSpawn

    -- Reuse the existing garage listing; show only vehicles actually stored here.
    -- Preview mode (no garage) shows an empty room so admins can check coords.
    local vehData = (gdata and not isPreview)
        and (lib.callback.await('mri_Qgarage:cb_server:getVehicleList', false, garage, false, gdata.shared) or {})
        or {}
    local stored = {}
    for i = 1, #vehData do
        if vehData[i].state == 1 then stored[#stored + 1] = vehData[i] end
    end

    local spots = flattenSpots(template.Vehicles)

    for i = 1, math.min(#stored, #spots) do
        local v = stored[i]
        local coords = spots[i]
        local model = v.model
        if model and IsModelValid(model) then
            local ent = utils.createPreviewVeh(model, coords, nil, false) -- local display vehicle
            if ent and DoesEntityExist(ent) then
                local plate = v.plate and utils.string.trim(v.plate)
                if plate then
                    local props = lib.callback.await('mri_Qgarage:cb_server:getvehiclePropByPlate', false, plate)
                    if props and props.mods then
                        lib.setVehicleProperties(ent, props.mods)
                    end
                    displayPlates[ent] = plate
                end
                SetVehicleOnGroundProperly(ent)
                FreezeEntityPosition(ent, true)
                -- Not locked on purpose: the player enters a display car to take it out.
                state.entities[#state.entities + 1] = ent
            end
        end
    end

    Wait(500)
    DoScreenFadeIn(500)
    state.busy = false

    if #stored > #spots then
        utils.notify(locale('garage.more_veh_than_slots'), 'inform')
    end

    -- Walk-in gets a physical exit point; preview gets the navigator overlay.
    if isPreview then
        startPreviewNav()
    else
        makeExitPoint(spawn)
    end
end
exports('enterGarageInterior', enterInterior)

--- Pretty display name for an interior key (falls back to the prettified key).
---@param key string
local function interiorLabel(key)
    local tpl = interiorData[key]
    if tpl and tpl.label then return tpl.label end
    return (key:gsub('_', ' '):gsub('(%a)([%w]*)', function(a, b) return a:upper() .. b end))
end

--- Decide what happens when a player opens a garage that has interior(s):
---   owns one     -> walk into the owned interior (returns true = handled)
---   buyable      -> offer the garage's buyable interiors (confirm if 1, menu if
---                   many); on purchase enter (true); on decline/fail return false
---                   so the caller opens the normal NUI (car access stays)
---   none buyable -> return false (normal NUI)
---@param garage string
---@return boolean handled
local function handleGarageInterior(garage)
    if state.busy or state.garage then return true end
    if not Config.Interior or not Config.Interior.enable then return false end

    local gdata = GarageZone[garage]
    if not gdata then return false end

    local keys = garageInteriorKeys(gdata)
    if #keys == 0 then return false end

    -- Owns one for this garage → walk into it.
    local owned = lib.callback.await('mri_Qgarage:interior:owns', false, garage)
    if owned and interiorData[owned] then
        enterInterior(garage, owned)
        return true
    end

    -- Not owned: gather the garage's buyable interiors as options.
    local options = {}
    for _, key in ipairs(keys) do
        local tpl = interiorData[key]
        if tpl and tpl.buyable and (tonumber(tpl.price) or 0) > 0 then
            options[#options + 1] = {
                value = key,
                label = ('%s — R$ %s'):format(interiorLabel(key), lib.math.groupdigits(tpl.price, '.')),
            }
        end
    end
    if #options == 0 then return false end

    local chosen
    if #options == 1 then
        local choice = lib.alertDialog({
            header = locale('garage.showroom_title'),
            content = locale('garage.showroom_content', options[1].label),
            centered = true, cancel = true,
            labels = { confirm = locale('garage.buy'), cancel = locale('garage.cancel') }
        })
        if choice == 'confirm' then chosen = options[1].value end
    else
        local input = lib.inputDialog('Showrooms Exclusivos', {
            { type = 'select', label = locale('garage.choose_showroom'), options = options, required = true },
        })
        if input and input[1] then chosen = input[1] end
    end

    if not chosen then return false end

    local ok, msg = lib.callback.await('mri_Qgarage:interior:buy', false, garage, chosen)
    if ok then
        utils.notify(locale('garage.showroom_bought'), 'success')
        enterInterior(garage, chosen)
        return true
    end
    utils.notify(msg or locale('garage.buy_fail'), 'error')
    return false
end
exports('handleGarageInterior', handleGarageInterior)

--- Admin: preview/test an interior directly (no ownership, no cars). While a
--- preview is already active it SWITCHES straight to the picked interior, and
--- the in-world nav lets you cycle prev/next — no need to exit + reopen.
---@param interiorKey string
local function previewInterior(interiorKey)
    if not interiorData[interiorKey] then
        utils.notify(locale('garage.interior_invalid_test', tostring(interiorKey)), 'error')
        return
    end

    -- Ordered catalog for prev/next cycling.
    local keys = {}
    for k in pairs(interiorData) do keys[#keys + 1] = k end
    table.sort(keys)
    local idx = 1
    for i, k in ipairs(keys) do if k == interiorKey then idx = i break end end

    -- Already testing → just switch to the picked one.
    if state.testMode and state.garage == '__preview__' then
        state.previewKeys = keys
        switchPreview(interiorKey, idx)
        return
    end

    -- Not previewing but state still lingers → stale session (e.g. a takeout that
    -- errored before cleanup). previewInterior is only reachable from the admin panel
    -- (you can't be inside an interior and open it), so it's safe to clear the stale
    -- state and proceed instead of silently refusing to open the test.
    if state.garage or state.busy then
        state.garage, state.template = nil, nil
        state.previewKeys, state.previewIndex, state.previewKey = nil, nil, nil
        state.busy = false
    end

    state.testMode = true
    state.previewKeys, state.previewIndex, state.previewKey = keys, idx, interiorKey
    enterInterior('__preview__', interiorKey)
end
exports('previewInterior', previewInterior)

--- Live sync when an admin edits an interior: mutate Interiors in place so the
--- cached `interiorData` reference stays valid.
RegisterNetEvent('mri_Qgarage:client:syncInteriors', function(key, ov)
    if not key then return end
    if ov == false or ov == nil then
        Interiors[key] = nil -- deleted
        -- If we're previewing the interior that just got deleted, bail out so the
        -- admin isn't left standing in an orphaned room with a stale overlay.
        if state.testMode and state.previewKey == key then
            exitInterior()
        end
        return
    end
    if type(ov) ~= 'table' then return end
    Interiors[key] = Interiors[key] or {}
    for f, val in pairs(ov) do Interiors[key][f] = val end
end)

--- Safety: release/cleanup if the resource stops while inside.
AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    lib.hideTextUI()
    if state.point then state.point:remove() state.point = nil end
    clearDisplay()
    if state.garage then
        TriggerServerEvent('mri_Qgarage:interior:exit')
    end
end)
