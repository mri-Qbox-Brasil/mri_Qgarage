--- Showroom camera. It leaves from the gameplay camera itself and glides (with a crane arc) to a
--- 3/4 hero shot framed by the vehicle size; closing glides back to the gameplay camera and only
--- then hands control back, so there is never a cut. While on the car it drifts and sways.

local cam = {}

cam.handle = nil
cam.running = false
cam.entity = nil

cam.CONFIG = {
    FOV = 40.0,          --- vertical FOV of the shot
    FILL = 0.45,         --- share of the screen width the car takes
    SHIFT_X = 0.28,      --- car right of center (vehicle info sits on the left)
    SHIFT_Y = 0.16,      --- car above center (the carousel sits at the bottom)
    DRIFT = 8.0,         --- degrees the camera drifts each way around the car
    DRIFT_PERIOD = 14.0, --- seconds for a full drift back and forth
    SWAY = 0.03,         --- handheld sway, meters
    REFRAME_MS = 700,    --- glide when the car (and its size) changes
    GLIDE_IN = 1300,     --- gameplay camera to the shot
    GLIDE_OUT = 900,     --- shot back to the gameplay camera
    ARC = 1.2,           --- crane rise in the middle of the glides, meters
    ORBIT_EXTRA = 700,   --- extra ms a glide gets when it goes half way around the car
}

-- front 3/4 first, then wider and rear angles
local YAW_CANDIDATES <const> = { 35.0, -35.0, 60.0, -60.0, 145.0, -145.0, 120.0, -120.0 }

local function easeInOut(t)
    return t < 0.5 and 2 * t * t or 1 - (-2 * t + 2) ^ 2 / 2
end

local function lerp(a, b, t) return a + (b - a) * t end

--- Framing of a model standing at an origin: center, distance and height for the configured FOV
local function framingOf(model, origin, heading)
    local minDim, maxDim = GetModelDimensions(model)
    local size = maxDim - minDim
    local hfov = 2 * math.atan(math.tan(math.rad(cam.CONFIG.FOV) / 2) * GetAspectRatio(false))
    local projected = math.max(size.y * 0.85, size.x * 1.6)
    return {
        center = origin + vec3(0.0, 0.0, (minDim.z + maxDim.z) / 2),
        distance = math.max((projected / 2) / math.tan(hfov / 2) / cam.CONFIG.FILL, 3.0),
        height = size.z * 0.45 + 0.35,
        heading = heading,
        hfov = math.deg(hfov),
    }
end

local function framingOfEntity(entity)
    return framingOf(GetEntityModel(entity), GetEntityCoords(entity), GetEntityHeading(entity))
end

local function poseAt(frame, yaw)
    local rad = math.rad(frame.heading + yaw + 90.0)
    local pos = frame.center + vec3(math.cos(rad) * frame.distance, math.sin(rad) * frame.distance, frame.height)
    return pos, frame.center
end

local function hasLineOfSight(from, to, ignore)
    local test = StartShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1 | 16, ignore or 0, 4)
    for _ = 1, 30 do
        local status, hit = GetShapeTestResult(test)
        if status ~= 1 then return hit == 0 end
        Wait(0)
    end
    return false
end

local function isInFrame(pos, look, point, hfov)
    local forward = look - pos
    local toPoint = point - pos
    local cosAngle = (forward.x * toPoint.x + forward.y * toPoint.y) / (#forward.xy * #toPoint.xy + 0.0001)
    return cosAngle > math.cos(math.rad(hfov / 2 + 6.0))
end

--- Best side for a frame: clear line of sight, and the player out of the shot across the whole drift
---@return number yaw
---@return boolean playerOut
local function pickYaw(frame, ignore)
    local pedPos = GetEntityCoords(cache.ped)
    local fallback
    for _, yaw in ipairs(YAW_CANDIDATES) do
        local pos, look = poseAt(frame, yaw)
        if hasLineOfSight(look, pos, ignore) then
            fallback = fallback or yaw
            local out = true
            for _, d in ipairs({ -cam.CONFIG.DRIFT, 0.0, cam.CONFIG.DRIFT }) do
                local p, l = poseAt(frame, yaw + d)
                if isInFrame(p, l, pedPos, frame.hfov) then out = false break end
            end
            if out then return yaw, true end
        end
    end
    return fallback or YAW_CANDIDATES[1], false
end

--- Plan the shot for a model on a spot before it exists (used to choose where the car stands)
---@return number yaw
---@return boolean playerOut
function cam.planShot(model, pose)
    return pickYaw(framingOf(model, pose.xyz, pose.w))
end

--- Where the gameplay camera is right now, as a pose the glides can start from or end on
local function gameplayPose()
    local pos = GetGameplayCamCoord()
    local rot = GetGameplayCamRot(2)
    local pitch, yaw = math.rad(rot.x), math.rad(rot.z)
    local dir = vec3(-math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch))
    return { pos = pos, look = pos + dir * 10.0, fov = GetGameplayCamFov() }
end

--- Player control (fleet look panel and editor): turn, tilt and zoom, eased every frame so they glide
local detail = { yaw = 0.0, pitch = 0.0, distance = 1.0, drift = 1.0 }
local heroShift = cam.CONFIG.SHIFT_X -- composition of the whole-car shot; a shot without side panels centers the car
local holding = false -- the player steers: no drift, and their own ped stays out of the shot
local userYaw, userPitch, userZoom = 0.0, 0.0, 1.0

local function wrap(deg)
    return (deg + 180.0) % 360.0 - 180.0
end

local function easeDetail(dt)
    local k = 1.0 - math.exp(-dt * 5.0)
    detail.yaw = detail.yaw + wrap((cam.yaw or 0.0) + userYaw - detail.yaw) * k
    detail.pitch = lerp(detail.pitch, userPitch, k)
    detail.distance = lerp(detail.distance, userZoom, k)
    detail.drift = lerp(detail.drift, holding and 0.0 or 1.0, k)
end

--- The player takes the camera (true) or hands it back to the hero shot (false: turn and zoom start over)
---@param on boolean
function cam.hold(on)
    holding = on and true or false
    if not holding then userYaw, userPitch, userZoom = 0.0, 0.0, 1.0 end
end

--- The player turns (degrees), tilts (degrees, up is positive) and zooms (share) the shot
function cam.nudge(dYaw, dZoom, dPitch)
    userYaw = wrap(userYaw + (dYaw or 0.0))
    userPitch = math.min(math.max(userPitch + (dPitch or 0.0), -40.0), 80.0)
    userZoom = math.min(math.max(userZoom + (dZoom or 0.0), 0.45), 1.6)
end

--- Pose of the shot this frame: drift, composition shift and handheld sway
local function shotPose(f, t, tanV, tanH)
    local drift = cam.CONFIG.DRIFT * detail.drift * math.sin(t * 2 * math.pi / cam.CONFIG.DRIFT_PERIOD)
    f = { center = f.center, distance = f.distance * detail.distance, height = f.height, heading = f.heading }
    -- the tilt moves the camera on a sphere around the point, from just above the ground to over the roof
    local radius = math.sqrt(f.distance ^ 2 + f.height ^ 2)
    local elevation = math.min(math.max(math.atan(f.height, f.distance) + math.rad(detail.pitch), math.rad(3.0)), math.rad(82.0))
    f.distance, f.height = radius * math.cos(elevation), radius * math.sin(elevation)
    local pos, look = poseAt(f, detail.yaw + drift)

    -- aim left of and below the car so it lands right of center, above the carousel
    local fwd = look - pos
    local right = vec3(fwd.y, -fwd.x, 0.0) / #fwd.xy
    look = look - right * (f.distance * tanH * heroShift) - vec3(0.0, 0.0, f.distance * tanV * cam.CONFIG.SHIFT_Y * detail.distance)

    local s = cam.CONFIG.SWAY
    pos = pos + vec3(math.sin(t * 1.3) * s, math.sin(t * 0.9 + 1.0) * s, math.sin(t * 1.1 + 2.0) * s * 0.6)
    look = look + vec3(math.sin(t * 0.7 + 0.5) * s * 0.6, math.sin(t * 1.2) * s * 0.6, 0.0)
    return pos, look, f.center
end

local function turnBetween(from, to, e)
    return from + (((to - from + math.pi) % (2 * math.pi)) - math.pi) * e
end

local function yawPitch(v)
    return math.atan(v.y, v.x), math.atan(v.z, #v.xy)
end

--- Radians the camera goes around the pivot between two poses
local function orbitTurn(a, b, pivot)
    local from, to = a.pos - pivot, b.pos - pivot
    return math.abs(turnBetween(math.atan(from.y, from.x), math.atan(to.y, to.x), 1.0))
end

--- Glide from one pose to another around the car, with ease and a crane arc: a straight lerp
--- from behind the player crosses the car and spins the view when the shot is on the far side
local function blend(a, b, k, pivot)
    local e = easeInOut(k)
    local from, to = a.pos - pivot, b.pos - pivot
    local angle = turnBetween(math.atan(from.y, from.x), math.atan(to.y, to.x), e)
    local radius = lerp(#from.xy, #to.xy, e)
    local z = lerp(from.z, to.z, e) + cam.CONFIG.ARC * math.sin(math.pi * e)
    local pos = pivot + vec3(math.cos(angle) * radius, math.sin(angle) * radius, z)

    local aimA, aimB = a.look - a.pos, b.look - b.pos
    local yaw0, pitch0 = yawPitch(aimA)
    local yaw1, pitch1 = yawPitch(aimB)
    local yaw, pitch = turnBetween(yaw0, yaw1, e), lerp(pitch0, pitch1, e)
    local reach = lerp(#aimA, #aimB, e)
    local dir = vec3(math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), math.sin(pitch))
    return pos, pos + dir * reach, lerp(a.fov, b.fov, e)
end

--- Start the showroom shot on an entity. While it runs, calling it again only re-frames.
---@param entity number
---@param opts table? { yaw, glideIn }
---@return number? camHandle
function cam.create(entity, opts)
    if not entity or not DoesEntityExist(entity) then return end

    if cam.running and cam.handle and DoesCamExist(cam.handle) then
        cam.retarget(entity)
        return cam.handle
    end

    cam.destroy(0)
    opts = opts or {}

    local frame = framingOfEntity(entity)
    local handle = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    cam.handle, cam.entity, cam.running = handle, entity, true
    cam.frame, cam.target = frame, frame
    cam.glideStart, cam.glideAt = frame, 0
    cam.yaw = opts.yaw or pickYaw(frame, entity)
    -- each shot owns its thread: a reopen during the glide back must not leave the old one running
    local session = { handle = handle }
    cam.session = session

    local intro = { from = gameplayPose(), at = GetGameTimer(), ms = opts.glideIn or cam.CONFIG.GLIDE_IN }
    local tanV = math.tan(math.rad(cam.CONFIG.FOV) / 2)
    local tanH = tanV * GetAspectRatio(false)

    SetCamUseShallowDofMode(handle, true)
    SetCamDofStrength(handle, 0.8)

    -- starts exactly on the gameplay camera, so switching to it is invisible
    SetCamCoord(handle, intro.from.pos.x, intro.from.pos.y, intro.from.pos.z)
    PointCamAtCoord(handle, intro.from.look.x, intro.from.look.y, intro.from.look.z)
    SetCamFov(handle, intro.from.fov)
    RenderScriptCams(true, false, 0, true, true)

    holding, userYaw, userPitch, userZoom = false, 0.0, 0.0, 1.0
    heroShift = opts.shiftX or cam.CONFIG.SHIFT_X
    detail.yaw, detail.pitch, detail.distance, detail.drift = cam.yaw, 0.0, 1.0, 1.0

    CreateThread(function()
        local started = GetGameTimer()
        local last = started
        local fit -- distance the camera keeps from what it looks at, shortened by walls and objects in between

        while DoesCamExist(handle) and (cam.session == session or session.outro) do
            local now = GetGameTimer()
            local t = (now - started) / 1000.0
            local dt = (now - last) / 1000.0
            easeDetail(dt)
            last = now

            -- glide between framings when the car changes
            local f = cam.target
            if cam.glideAt > 0 then
                local k = math.min((now - cam.glideAt) / cam.CONFIG.REFRAME_MS, 1.0)
                local e = easeInOut(k)
                local a, b = cam.glideStart, cam.target
                f = {
                    center = a.center + (b.center - a.center) * e,
                    distance = lerp(a.distance, b.distance, e),
                    height = lerp(a.height, b.height, e),
                    heading = b.heading,
                }
                if k >= 1.0 then cam.glideAt = 0 end
            end
            cam.frame = f

            local pos, look, aim = shotPose(f, t, tanV, tanH)
            local fov = cam.CONFIG.FOV

            -- an obstacle between the car and the camera pulls the camera in front of it (fast in, slow back out)
            local ray = pos - aim
            local length = #ray
            local probe = StartExpensiveSynchronousShapeTestLosProbe(aim.x, aim.y, aim.z, pos.x, pos.y, pos.z, 1 | 2 | 16, cam.entity or 0, 4)
            local _, hit, hitAt, _, hitEntity = GetShapeTestResult(probe)
            -- the real car spawns on the preview's spot: a vehicle standing where the shot looks is the car itself, not an obstacle
            if hit == 1 and hitEntity ~= 0 and IsEntityAVehicle(hitEntity) and #(GetEntityCoords(hitEntity).xy - aim.xy) < 1.5 then hit = 0 end
            local want = hit == 1 and math.max(#(hitAt - aim) - 0.3, 0.8) or length
            if not fit or (hit ~= 1 and fit >= length - 0.05) then
                fit = want
            elseif want < fit then
                fit = lerp(fit, want, 0.5)
            else
                fit = lerp(fit, want, 1.0 - math.exp(-dt * 3.0))
            end
            if fit < length - 0.01 then pos = aim + ray / length * fit end

            -- customizing: the player's own ped never stands in the shot
            if holding or detail.drift < 0.99 then SetEntityLocallyInvisible(cache.ped) end

            if intro then
                local shot = { pos = pos, look = look, fov = fov }
                if not intro.pivot then
                    intro.pivot = aim
                    intro.ms = intro.ms + math.floor(cam.CONFIG.ORBIT_EXTRA * orbitTurn(intro.from, shot, aim) / math.pi)
                end
                local k = math.min((now - intro.at) / intro.ms, 1.0)
                pos, look, fov = blend(intro.from, shot, k, intro.pivot)
                if k >= 1.0 then intro = nil end
            end

            local outro = session.outro
            if outro then
                local back = gameplayPose()
                if not outro.from then
                    outro.from, outro.pivot = { pos = pos, look = look, fov = fov }, aim
                    outro.ms = outro.ms + math.floor(cam.CONFIG.ORBIT_EXTRA * orbitTurn(outro.from, back, aim) / math.pi)
                end
                local k = math.min((now - outro.at) / outro.ms, 1.0)
                pos, look, fov = blend(outro.from, back, k, outro.pivot)
                if k >= 1.0 then
                    -- the camera now sits on the gameplay camera: handing back is invisible
                    if not cam.session then RenderScriptCams(false, false, 0, true, true) end
                    DestroyCam(handle, false)
                    session.outro = nil
                    break
                end
            end

            SetCamCoord(handle, pos.x, pos.y, pos.z)
            PointCamAtCoord(handle, look.x, look.y, look.z)
            SetCamFov(handle, fov)

            local focus = #(look - pos)
            SetCamNearDof(handle, math.max(focus - 2.0, 0.5))
            SetCamFarDof(handle, focus + 3.0)
            SetUseHiDof()

            Wait(0)
        end
    end)

    return handle
end

--- Glide the shot to another car standing on the same spot
function cam.retarget(entity)
    if not DoesEntityExist(entity) then return end
    cam.entity = entity
    cam.glideStart = cam.frame or cam.target
    cam.target = framingOfEntity(entity)
    cam.glideAt = GetGameTimer()
end

--- Leave the shot: glide back to the gameplay camera (or cut with 0 ms).
---@param glideOut number? ms
---@param wait boolean? block until the gameplay camera is back
function cam.destroy(glideOut, wait)
    local session = cam.session
    cam.session = nil
    cam.running = false
    cam.entity = nil
    cam.handle = nil
    if not session or not DoesCamExist(session.handle) then return end

    glideOut = glideOut or cam.CONFIG.GLIDE_OUT
    if glideOut <= 0 then
        session.outro = nil
        RenderScriptCams(false, false, 0, true, true)
        DestroyCam(session.handle, false)
        return
    end

    session.outro = { at = GetGameTimer(), ms = glideOut }
    if wait then
        while session.outro and DoesCamExist(session.handle) do Wait(0) end
    end
end

function cam.isActive()
    return cam.running
end

return cam
