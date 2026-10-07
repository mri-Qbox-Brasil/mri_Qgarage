--- Valet store: the garage's own NPC (the local target ped from modules/garage/zones.lua,
--- exposed as QG.zones.currentNpc) walks to the player's car, gets in, and drives it to
--- the garage's `enterPoint`. If an enter point is set, a short GTA-Online-style
--- cinematic plays: a side camera, the car slides through the wall (collision off)
--- with a door sound, and a fade hides the store. `storeCallback` does the actual
--- store (delete + persist) while the screen is black.
---
--- The NPC is never created/deleted here (zone.lua owns it) and never networked,
--- so another player at the same garage still sees their own NPC at its post.
--- Every step is time-boxed — a stuck path never blocks the store.

local Valet = {}

local function waitUntil(pred, tries, interval)
    local t = 0
    while not pred() and t < tries do
        Wait(interval or 100)
        t = t + 1
    end
end

--- Put the garage NPC back at its exact spawn pose. Mirrors utils.createTargetPed
--- (interaction.coords with a -1 Z offset, then frozen) so it doesn't float.
local function returnNpc(valet, spawn)
    if not DoesEntityExist(valet) then return end
    ClearPedTasks(valet)
    ResetEntityAlpha(valet)
    SetEntityAlpha(valet, 255, false)
    SetEntityVisible(valet, true, false)
    if spawn then
        SetEntityCoords(valet, spawn.x, spawn.y, spawn.z - 1.0, false, false, false, false)
        SetEntityHeading(valet, spawn.w or 0.0)
    end
    FreezeEntityPosition(valet, true)
end

--- Cinematic "drive into the wall". Fades out, teleports the car (valet inside) to
--- the marked entry point, cuts to the cinematic camera (admin pose or an auto side
--- angle), then slides the car forward through the wall while a fade hides the store.
local function cinematicEnter(vehicle, valet, gdata, spawn, storeCallback)
    local enter = gdata.enterPoint
    local ex, ey, ez, ew = enter.x, enter.y, enter.z, enter.w or 0.0
    local rad = math.rad(ew)
    local fx, fy = -math.sin(rad), math.cos(rad)  -- forward (heading direction)

    -- Fade out, then (while black) drop the car — with the valet inside — exactly on
    -- the marked entry point. So the fade-in reveals it already lined up: no drive-in,
    -- no visible teleport.
    DoScreenFadeOut(600)
    waitUntil(IsScreenFadedOut, 40)

    ClearPedTasks(valet)
    SetVehicleEngineOn(vehicle, true, true, false)
    SetEntityCoords(vehicle, ex, ey, ez, false, false, false, false)
    SetEntityHeading(vehicle, ew)
    SetVehicleOnGroundProperly(vehicle)
    SetEntityVelocity(vehicle, 0.0, 0.0, 0.0)

    -- Camera: admin pose if defined, else an auto side angle.
    local camPose = gdata.cameraPoint
    local cam
    if camPose then
        cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', camPose.x, camPose.y, camPose.z,
            camPose.rx or 0.0, camPose.ry or 0.0, camPose.rz or 0.0, camPose.fov or 50.0, false, 0)
    else
        local rx, ry = math.cos(rad), math.sin(rad) -- side vector
        cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA',
            ex + rx * 6.5 - fx * 2.5, ey + ry * 6.5 - fy * 2.5, ez + 2.0, 0.0, 0.0, 0.0, 50.0, false, 0)
        PointCamAtCoord(cam, ex + fx * 1.5, ey + fy * 1.5, ez + 0.4)
    end
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 0, true, true)

    -- Hold on black a beat, then fade in slowly on the new angle with the car already
    -- parked at the entrance.
    Wait(250)
    DoScreenFadeIn(700)
    Wait(350)

    PlaySoundFrontend(-1, 'Garage_Door_Open', 'CarModShop_Sounds', true)

    -- Slide straight forward through the wall over the configured time. Collision off
    -- so it passes through; SetEntityCoordsNoOffset + a LOCKED Z (the car's resting
    -- height) so it never ground-snaps up onto the interior floor while crossing.
    local base = GetEntityCoords(vehicle)
    local bz = base.z
    local dx, dy = fx * 4.0, fy * 4.0 -- forward offset through the wall
    local dur = (Config.Interior and Config.Interior.enterTime) or 2500
    local steps = math.max(8, math.floor(dur / 16))
    SetEntityCollision(vehicle, false, false)
    for i = 1, steps do
        local p = i / steps
        SetEntityCoordsNoOffset(vehicle, base.x + dx * p, base.y + dy * p, bz, false, false, false)
        SetEntityHeading(vehicle, ew)
        SetEntityVelocity(vehicle, 0.0, 0.0, 0.0) -- kill any residual momentum
        if i == math.floor(steps * 0.65) then DoScreenFadeOut(math.floor(dur * 0.3)) end
        Wait(0)
    end
    waitUntil(IsScreenFadedOut, 40)

    -- Store while black, put the NPC back at its post, then restore the view.
    if storeCallback then storeCallback() end
    returnNpc(valet, spawn)
    Wait(250)
    RenderScriptCams(false, false, 0, true, true)
    DestroyCam(cam, false)
    DoScreenFadeIn(600)
end

--- @param vehicle number the vehicle entity to store
--- @param garage string garage name
--- @param storeCallback fun() does the actual store (delete + persist)
--- @return boolean ran
function Valet.store(vehicle, garage, storeCallback)
    local gdata = GarageZone[garage]
    local valet = QG.zones and QG.zones.currentNpc
    local spawn = (type(gdata) == 'table' and type(gdata.interaction) == 'table' and gdata.interaction.coords) or nil
    if not valet or not DoesEntityExist(valet) or not DoesEntityExist(vehicle) then
        return false
    end

    -- Free the (frozen) target ped, keep it calm, and flag it as a mission entity
    -- so the engine doesn't cull it once it drives off.
    FreezeEntityPosition(valet, false)
    SetEntityAsMissionEntity(valet, true, true)
    SetEntityInvincible(valet, true)
    SetBlockingOfNonTemporaryEvents(valet, true)

    -- Player steps out — in parallel with the valet approaching, no blocking wait.
    if cache.vehicle == vehicle then
        TaskLeaveVehicle(cache.ped, vehicle, 0)
    end

    -- Walk over, but hurried (walk anim played faster) so it isn't slow to arrive.
    TaskGoToEntity(valet, vehicle, 15000, 2.2, 1.0, 1073741824.0, 0)
    SetPedMoveRateOverride(valet, 1.6)
    waitUntil(function()
        return #(GetEntityCoords(valet) - GetEntityCoords(vehicle)) < 3.0
    end, 150)
    SetPedMoveRateOverride(valet, 1.0)

    -- Get in as the driver.
    ClearPedTasks(valet)
    TaskEnterVehicle(valet, vehicle, 10000, -1, 1.0, 1, 0)
    waitUntil(function() return GetVehiclePedIsIn(valet, false) == vehicle end, 80)

    local enter = gdata and gdata.enterPoint
    if enter and GetVehiclePedIsIn(valet, false) == vehicle then
        -- Camera + drive-to-entrance + wall entry all happen inside (so the whole
        -- drive-in is filmed, not just the last instant).
        cinematicEnter(vehicle, valet, gdata, spawn, storeCallback)
    else
        -- No enter point: NPC steps out, the car fades, and it's stored on the spot.
        if DoesEntityExist(valet) and GetVehiclePedIsIn(valet, false) == vehicle then
            TaskLeaveVehicle(valet, vehicle, 0)
            waitUntil(function() return GetVehiclePedIsIn(valet, false) ~= vehicle end, 30)
        end
        if DoesEntityExist(vehicle) then
            NetworkFadeOutEntity(vehicle, true, false)
            Wait(500)
        end
        if storeCallback then storeCallback() end
        returnNpc(valet, spawn)
    end
    return true
end

return Valet
