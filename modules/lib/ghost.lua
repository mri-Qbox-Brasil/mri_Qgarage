--- Internal lib: place a translucent "ghost" vehicle in the world with the camera
--- and return the confirmed pose (vec4 = x,y,z,heading). Reused by the spawn-point
--- creator and the interior enter/exit point setup so the ghost-vehicle placement
--- logic lives in one place.

local Rail = require 'modules.lib.rail'

local Ghost = {}

--- Spawn a frozen, translucent, non-colliding preview vehicle.
---@param model string|integer
---@param coords vector4
---@return integer entity
function Ghost.createPreview(model, coords)
    if type(model) == 'string' then model = joaat(model) end
    lib.requestModel(model, 15000)
    local pv = CreateVehicle(model, coords.x, coords.y, coords.z, coords.w or 0.0, false, false)
    SetVehicleDoorsLocked(pv, 2)
    SetEntityAlpha(pv, 50, true)
    SetEntityInvincible(pv, true)
    SetEntityCollision(pv, false, false)
    FreezeEntityPosition(pv, true)
    SetModelAsNoLongerNeeded(model)
    return pv
end

--- Place a single ghost vehicle: aim with the camera to move it, ← / → to rotate,
--- ↑ / ↓ to push forward/back along its heading (so it can be driven INTO a wall),
--- scroll for height, Enter to confirm, X to cancel.
---@param opts { model?: string|integer, initial?: vector4 }
---@return vector4? pose  nil if cancelled
function Ghost.placePoint(opts)
    opts = opts or {}
    local model = opts.model or 'kuruma'
    local heading = (opts.initial and opts.initial.w) or GetEntityHeading(cache.ped) + 0.0
    local zOffset = 0.0
    local fwdOffset = 0.0 -- push along heading (drive the car into/out of a wall)

    local start = opts.initial or vec(GetEntityCoords(cache.ped), heading)
    local ghost = Ghost.createPreview(model, vec4(start.x, start.y, start.z, heading))

    Rail.show({
        title = locale('rail.place_title'),
        hint = locale('rail.place_hint'),
        keys = {
            { { '←', '→' }, locale('rail.rotate') },
            { { '↑', '↓' }, locale('rail.forward') },
            { { 'SCROLL' }, locale('rail.height') },
            { { 'E' }, locale('rail.place'), true },
            { { 'BACKSPACE' }, locale('rail.cancel') },
        },
    })

    local result = promise.new()
    CreateThread(function()
        while true do
            local hit, coords, inwater, wcoords = utils.raycastCam(30.0)
            local base = (inwater and wcoords) or (hit == 1 and coords) or nil
            if base then
                -- Anchor to where you aim, then push forward/back along the current
                -- heading (fwdOffset) so the car can be driven INTO a wall, plus a
                -- separate height nudge (zOffset).
                local brad = math.rad(heading)
                local fwx, fwy = -math.sin(brad), math.cos(brad)
                SetEntityCoords(ghost,
                    base.x + fwx * fwdOffset, base.y + fwy * fwdOffset, base.z + zOffset,
                    false, false, false, false)
            end
            SetEntityHeading(ghost, heading)

            DisableControlAction(0, 174, true) -- arrow left
            DisableControlAction(0, 175, true) -- arrow right
            DisableControlAction(0, 172, true) -- arrow up
            DisableControlAction(0, 173, true) -- arrow down
            DisableControlAction(0, 176, true) -- enter
            DisableControlAction(0, 38, true)  -- E
            DisableControlAction(0, 73, true)  -- X
            DisableControlAction(0, 177, true) -- backspace
            DisableControlAction(0, 200, true) -- esc, so the pause menu stays shut
            DisableControlAction(0, 241, true) -- scroll up
            DisableControlAction(0, 242, true) -- scroll down

            if IsDisabledControlPressed(0, 174) then heading = (heading + 1.0) % 360 end
            if IsDisabledControlPressed(0, 175) then heading = (heading - 1.0) % 360 end
            if IsDisabledControlPressed(0, 172) then fwdOffset = fwdOffset + 0.04 end -- forward
            if IsDisabledControlPressed(0, 173) then fwdOffset = fwdOffset - 0.04 end -- backward
            if IsDisabledControlPressed(0, 241) then zOffset = zOffset + 0.04 end     -- raise
            if IsDisabledControlPressed(0, 242) then zOffset = zOffset - 0.04 end     -- lower

            if IsDisabledControlJustPressed(0, 38) or IsDisabledControlJustPressed(0, 176) then
                local c = GetEntityCoords(ghost)
                result:resolve(vec4(c.x, c.y, c.z, heading))
                break
            elseif IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200) or IsDisabledControlJustPressed(0, 73) then
                result:resolve(nil)
                break
            end
            Wait(0)
        end
        if DoesEntityExist(ghost) then DeleteEntity(ghost) end
        Rail.finish()
    end)

    return Citizen.Await(result)
end

local SHAPE_ALL <const> = 1 | 2 | 4 | 8 | 16 -- map, vehicles, peds, ragdolls, objects
local GROUND_CLEARANCE <const> = 0.35       -- the box starts above the ground so the floor itself never blocks

--- Is the box the vehicle will take free of map, vehicles, peds and props?
---@return integer handle async shape test, read on the next frame
local function startClearanceTest(ghost, minDim, maxDim)
    local size = maxDim - minDim
    local center = GetOffsetFromEntityInWorldCoords(ghost,
        (minDim.x + maxDim.x) / 2, (minDim.y + maxDim.y) / 2, (minDim.z + maxDim.z) / 2 + GROUND_CLEARANCE / 2)
    local rot = GetEntityRotation(ghost, 2)
    return StartShapeTestBox(center.x, center.y, center.z, size.x, size.y, size.z - GROUND_CLEARANCE,
        rot.x, rot.y, rot.z, 2, SHAPE_ALL, ghost, 4)
end

--- Surface under a spot the admin marked: props count (a helipad is often one), and the saved height
--- is the fallback when nothing is hit
local function markedGround(pose, ignore)
    local probe = StartExpensiveSynchronousShapeTestLosProbe(pose.x, pose.y, pose.z + 1.5, pose.x, pose.y, pose.z - 3.0, 1 | 16, ignore or 0, 4)
    local _, hit, at = GetShapeTestResult(probe)
    return hit == 1 and at.z or pose.z
end

--- Would this model fit at this pose (ground found under it)? Blocks for a few frames.
---@param model integer
---@param pose vector4 x, y, near-ground z, heading
---@param ignore integer? entity left out of the test
---@param marked boolean? a garage spot the admin placed: only another vehicle blocks it (a rotor's box touches
--- the helipad's rails and walls, and the admin already chose the place)
---@return boolean free
---@return vector3? origin where the vehicle origin goes, sitting on the ground
function Ghost.isSpotFree(model, pose, ignore, marked)
    local found, groundZ
    if marked then
        found, groundZ = true, markedGround(pose, ignore)
    else
        found, groundZ = GetGroundZFor_3dCoord(pose.x, pose.y, pose.z + 2.0, false)
    end
    if not found then return false end

    local minDim, maxDim = GetModelDimensions(model)
    local h = math.rad(pose.w)
    local ox, oy = (minDim.x + maxDim.x) / 2, (minDim.y + maxDim.y) / 2
    local size = maxDim - minDim
    local cx = pose.x + ox * math.cos(h) - oy * math.sin(h)
    local cy = pose.y + ox * math.sin(h) + oy * math.cos(h)
    local cz = groundZ + size.z / 2 + GROUND_CLEARANCE / 2

    local test = StartShapeTestBox(cx, cy, cz, size.x, size.y, size.z - GROUND_CLEARANCE,
        0.0, 0.0, pose.w, 2, marked and 2 or SHAPE_ALL, ignore or 0, 4)
    for _ = 1, 30 do
        local status, blocked = GetShapeTestResult(test)
        if status ~= 1 then
            return blocked == 0, vec3(pose.x, pose.y, groundZ - minDim.z)
        end
        Wait(0)
    end
    return false
end

local ROTATE_STEP <const> = 15.0
local SCROLL_UP <const> = { 15, 17, 241 }   -- weapon wheel prev, select prev weapon, cursor scroll up
local SCROLL_DOWN <const> = { 14, 16, 242 } -- weapon wheel next, select next weapon, cursor scroll down
local PLACE_CONFIRM <const> = { 38, 176, 24 } -- E, Enter, left click
local PLACE_CANCEL <const> = { 73, 177, 25 }  -- X, Backspace, right click
local PLACE_BLOCKED <const> = { 14, 15, 16, 17, 24, 25, 37, 38, 51, 73, 140, 141, 142, 174, 175, 176, 177, 241, 242, 257, 263 }

local function anyJustPressed(controls)
    for i = 1, #controls do
        if IsDisabledControlJustPressed(0, controls[i]) then return true end
    end
    return false
end

--- Pick where a vehicle will be taken out: the ghost follows the aim, turns green on a
--- free spot and red when blocked or too far. ← / → rotate, Enter confirms, X cancels.
---@param opts { model: string|integer, props?: table, maxDistance?: number }
---@return vector4? pose nil if cancelled
function Ghost.placeVehicle(opts)
    local model = type(opts.model) == 'string' and joaat(opts.model) or opts.model
    if not IsModelInCdimage(model) then return end

    local maxDistance = opts.maxDistance or 15.0
    local isBoat = IsThisModelABoat(model)
    local minDim, maxDim = GetModelDimensions(model)
    local heading = GetEntityHeading(cache.ped) + 90.0

    -- never on top of the player: at least half the car plus a step away
    local minDistance = math.max(maxDim.y - minDim.y, maxDim.x - minDim.x) / 2 + 1.5
    local startAt = GetOffsetFromEntityInWorldCoords(cache.ped, 0.0, math.max(minDistance, 6.0), 0.0)

    -- the car keeps its own paint; only the outline says free or blocked
    local ghost = Ghost.createPreview(model, vec4(startAt, heading))
    if not isBoat then SetVehicleOnGroundProperly(ghost) end
    if type(opts.props) == 'table' then lib.setVehicleProperties(ghost, opts.props) end
    SetEntityAlpha(ghost, 180, false)
    SetEntityDrawOutline(ghost, true)
    -- zones read E before this thread disables it some frames: they check this flag too
    QG.placingVehicle = true

    local result = promise.new()
    CreateThread(function()
        local free, test, shownFree = false, nil, nil
        while true do
            local hit, coords, inwater, wcoords = utils.raycastCam(maxDistance + 10.0)
            local base = (inwater and wcoords) or (hit == 1 and coords) or nil
            local inRange = false
            if base then
                -- aiming at the feet would drop the car on the player: push it out along the aim
                local pedPos = GetEntityCoords(cache.ped)
                local flat = vec2(base.x - pedPos.x, base.y - pedPos.y)
                if #flat < minDistance then
                    local camRot = GetGameplayCamRot(2)
                    local dir = #flat > 0.1 and flat / #flat or vec2(-math.sin(math.rad(camRot.z)), math.cos(math.rad(camRot.z)))
                    local x, y = pedPos.x + dir.x * minDistance, pedPos.y + dir.y * minDistance
                    local found, groundZ = GetGroundZFor_3dCoord(x, y, base.z + 2.0, false)
                    base = vec3(x, y, found and groundZ or base.z)
                end
                SetEntityCoords(ghost, base.x, base.y, base.z, false, false, false, false)
                SetEntityHeading(ghost, heading)
                if not isBoat then SetVehicleOnGroundProperly(ghost) end
                inRange = #(GetEntityCoords(cache.ped) - base) <= maxDistance and (inwater == isBoat)
            end

            if test then
                local status, blocked = GetShapeTestResult(test)
                if status ~= 1 then
                    free = blocked == 0
                    test = nil
                end
            end
            if not test and base then test = startClearanceTest(ghost, minDim, maxDim) end

            local ok = base ~= nil and inRange and free
            if ok ~= shownFree then
                shownFree = ok
                if ok then
                    SetEntityDrawOutlineColor(40, 200, 90, 255)
                else
                    SetEntityDrawOutlineColor(220, 40, 40, 255)
                end
                Rail.show({
                    title = locale('rail.vehicle_title'),
                    counter = locale(ok and 'rail.free' or 'rail.blocked'),
                    hint = locale('rail.vehicle_hint'),
                    keys = {
                        { { 'SCROLL' }, locale('rail.rotate') },
                        { { 'E' }, locale('rail.place'), true },
                        { { 'BACKSPACE' }, locale('rail.cancel') },
                    },
                })
            end

            -- the game must not see these keys: E opens the garage again, scroll swaps weapons
            for i = 1, #PLACE_BLOCKED do DisableControlAction(0, PLACE_BLOCKED[i], true) end

            if IsDisabledControlPressed(0, 174) then heading = (heading + 1.5) % 360 end
            if IsDisabledControlPressed(0, 175) then heading = (heading - 1.5) % 360 end
            -- one wheel notch can fire several of these in the same frame, so one step per frame
            if anyJustPressed(SCROLL_UP) then
                heading = (heading + ROTATE_STEP) % 360
                utils.uiSound('navigate')
            elseif anyJustPressed(SCROLL_DOWN) then
                heading = (heading - ROTATE_STEP) % 360
                utils.uiSound('navigate')
            end

            if anyJustPressed(PLACE_CONFIRM) then
                if ok then
                    utils.uiSound('confirm')
                    local c = GetEntityCoords(ghost)
                    result:resolve(vec4(c.x, c.y, c.z, heading))
                    break
                end
                utils.uiSound('error')
            elseif anyJustPressed(PLACE_CANCEL) then
                utils.uiSound('back')
                result:resolve(nil)
                break
            end
            Wait(0)
        end
        if DoesEntityExist(ghost) then
            SetEntityDrawOutline(ghost, false)
            DeleteEntity(ghost)
        end
        Rail.finish()
        -- swallow the E that confirmed, so it doesn't reopen the garage on the next frame
        SetTimeout(300, function() QG.placingVehicle = false end)
    end)

    return Citizen.Await(result)
end

--- Free-fly camera placer: fly around with WASD + mouse, confirm to capture the
--- camera pose (position + rotation + FOV). Used to frame the store cinematic.
---@param opts { initial?: { x:number, y:number, z:number, rx:number, ry:number, rz:number, fov:number } }
---@return table? pose  { x, y, z, rx, ry, rz, fov } — nil if cancelled
function Ghost.placeCamera(opts)
    opts = opts or {}
    local px, py, pz, rx, ry, rz, fov
    if opts.initial then
        local i = opts.initial
        px, py, pz, rx, ry, rz, fov = i.x, i.y, i.z, i.rx or 0.0, i.ry or 0.0, i.rz or 0.0, i.fov or 50.0
    else
        local c = GetGameplayCamCoord()
        local r = GetGameplayCamRot(2)
        px, py, pz, rx, ry, rz, fov = c.x, c.y, c.z, r.x, r.y, r.z, 50.0
    end

    local cam = CreateCamWithParams('DEFAULT_SCRIPTED_CAMERA', px, py, pz, rx, ry, rz, fov, false, 0)
    SetCamActive(cam, true)
    RenderScriptCams(true, false, 0, true, true)

    Rail.show({
        title = locale('rail.camera_title'),
        hint = locale('rail.camera_hint'),
        keys = {
            { { 'WASD' }, locale('rail.move') },
            { { 'MOUSE' }, locale('rail.look') },
            { { 'SHIFT' }, locale('rail.fast') },
            { { 'SCROLL' }, locale('rail.zoom') },
            { { 'E' }, locale('rail.confirm'), true },
            { { 'BACKSPACE' }, locale('rail.cancel') },
        },
    })

    local result = promise.new()
    CreateThread(function()
        while true do
            -- Disable ONLY the controls we repurpose (not everything — DisableAll
            -- was swallowing the Enter/confirm input).
            for _, c in ipairs({ 1, 2, 24, 25, 21, 30, 31, 32, 33, 34, 35, 200, 241, 242 }) do
                DisableControlAction(0, c, true)
            end

            -- Mouse look.
            rz = rz - GetDisabledControlNormal(0, 1) * 8.0
            rx = math.max(-89.0, math.min(89.0, rx - GetDisabledControlNormal(0, 2) * 8.0))

            -- Movement along the camera's forward/right vectors.
            local radZ, radX = math.rad(rz), math.rad(rx)
            local cosX = math.abs(math.cos(radX))
            local fwd = vec3(-math.sin(radZ) * cosX, math.cos(radZ) * cosX, math.sin(radX))
            local right = vec3(math.cos(radZ), math.sin(radZ), 0.0)
            local speed = IsDisabledControlPressed(0, 21) and 0.6 or 0.18 -- shift = fast

            if IsDisabledControlPressed(0, 32) then px = px + fwd.x * speed; py = py + fwd.y * speed; pz = pz + fwd.z * speed end
            if IsDisabledControlPressed(0, 33) then px = px - fwd.x * speed; py = py - fwd.y * speed; pz = pz - fwd.z * speed end
            if IsDisabledControlPressed(0, 34) then px = px - right.x * speed; py = py - right.y * speed end
            if IsDisabledControlPressed(0, 35) then px = px + right.x * speed; py = py + right.y * speed end

            if IsDisabledControlJustPressed(0, 241) then fov = math.max(10.0, fov - 3.0) end -- scroll up
            if IsDisabledControlJustPressed(0, 242) then fov = math.min(110.0, fov + 3.0) end -- scroll down

            SetCamCoord(cam, px, py, pz)
            SetCamRot(cam, rx, ry, rz, 2)
            SetCamFov(cam, fov)

            if IsControlJustPressed(0, 38) or IsControlJustPressed(0, 201) or IsControlJustPressed(0, 191) then -- E or Enter: confirm
                result:resolve({ x = px, y = py, z = pz, rx = rx, ry = ry, rz = rz, fov = fov })
                break
            elseif IsControlJustPressed(0, 194) or IsControlJustPressed(0, 202) or IsDisabledControlJustPressed(0, 200) then -- Backspace/Esc: cancel
                result:resolve(nil)
                break
            end
            Wait(0)
        end
        RenderScriptCams(false, false, 0, true, true)
        DestroyCam(cam, false)
        Rail.finish()
    end)

    return Citizen.Await(result)
end

return Ghost
