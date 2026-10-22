--- Fleet car look set on the car itself, in front of the admin: livery, extras and paint, only what the model has
local Rail = require 'modules.lib.rail'

local FleetLook = {}

-- paint ids from the game's vehicle colour list; the first keeps the model's own
local PAINTS <const> = {
    { false, 'default' },
    { 0, 'black' }, { 12, 'matte_black' }, { 1, 'graphite' }, { 6, 'steel_gray' }, { 4, 'silver' },
    { 111, 'white' }, { 134, 'pure_white' }, { 131, 'matte_white' },
    { 27, 'red' }, { 28, 'torino_red' }, { 38, 'orange' }, { 88, 'taxi_yellow' }, { 89, 'race_yellow' },
    { 53, 'green' }, { 49, 'dark_green' }, { 152, 'olive_drab' },
    { 64, 'blue' }, { 62, 'dark_blue' }, { 61, 'midnight_blue' }, { 127, 'police_blue' }, { 70, 'bright_blue' },
    { 145, 'purple' }, { 135, 'hot_pink' }, { 96, 'brown' }, { 107, 'cream' }, { 120, 'chrome' },
}

local KEY <const> = {
    left = 174, right = 175, up = 172, down = 173, space = 22, q = 44, e = 38, shift = 21,
    wheelDown = 14, wheelUp = 15, enter = 191, back = 177, esc = 200, lookX = 1, lookY = 2,
}
local BLOCKED <const> = { 1, 2, 30, 31, 174, 175, 172, 173, 22, 44, 38, 21, 14, 15, 16, 17, 37, 24, 25, 140, 141, 142, 191, 177, 200 }

local function paintIndex(id)
    for i, p in ipairs(PAINTS) do
        if p[1] == id then return i end
    end
    return 1
end

local function pressed(control)
    return IsDisabledControlJustPressed(0, control)
end

--- Edit the look of one fleet car; false when the admin cancels
---@param model string
---@param look FleetLook?
---@return boolean saved
---@return FleetLook? look nil keeps the model as it comes
function FleetLook.edit(model, look)
    local hash = joaat(model)
    if not IsModelInCdimage(hash) then return false end
    lib.requestModel(hash, 15000)

    local ped = cache.ped
    local pos = GetOffsetFromEntityInWorldCoords(ped, 0.0, 5.5, 0.0)
    local veh = utils.createPreviewVeh(hash, vec4(pos.x, pos.y, pos.z, GetEntityHeading(ped) + 120.0))
    SetVehicleOnGroundProperly(veh)
    FreezeEntityPosition(veh, true)
    SetEntityInvincible(veh, true)
    SetVehicleDoorsLocked(veh, 2)
    SetVehicleModKit(veh, 0)

    local base1, base2 = GetVehicleColours(veh)
    local parts = utils.lookParts(veh)
    if look then lib.setVehicleProperties(veh, utils.fleetProps(look)) end

    local kind, count = parts.kind, parts.count
    local livery = kind == 'livery' and math.max(GetVehicleLivery(veh), 0) or kind == 'modLivery' and GetVehicleMod(veh, 48) + 1 or 0
    local extras, on = parts.extras, {}
    for _, id in ipairs(extras) do on[id] = IsVehicleExtraTurnedOn(veh, id) end
    local extra = 1
    local paint1 = paintIndex(look and look.color1 or false)
    local paint2 = paintIndex(look and look.color2 or false)

    -- showroom camera on the car, centered (no side panels); the mouse steers it
    local cam = require 'modules.lib.cam'
    cam.create(veh, { shiftX = 0.0, glideIn = 900 })
    cam.hold(true)

    local function paintName(i) return locale('fleet.paint.' .. PAINTS[i][2]) end

    local function show()
        local bits = {}
        if count > 0 then bits[#bits + 1] = locale('fleet.livery_of', livery + 1, count) end
        if #extras > 0 then
            local id = extras[extra]
            bits[#bits + 1] = locale(on[id] and 'fleet.extra_on' or 'fleet.extra_off', id)
        end
        bits[#bits + 1] = ('%s / %s'):format(paintName(paint1), paintName(paint2))
        local keys = {}
        if count > 0 then keys[#keys + 1] = { { '←', '→' }, locale('fleet.rail_livery') } end
        if #extras > 0 then
            keys[#keys + 1] = { { '↑', '↓' }, locale('fleet.rail_extra') }
            keys[#keys + 1] = { { 'SPACE' }, locale('fleet.rail_toggle') }
        end
        keys[#keys + 1] = { { 'Q', 'E' }, locale('fleet.rail_paint1') }
        keys[#keys + 1] = { { 'SHIFT', 'Q', 'E' }, locale('fleet.rail_paint2') }
        keys[#keys + 1] = { { 'MOUSE' }, locale('rail.look') }
        keys[#keys + 1] = { { 'SCROLL' }, locale('rail.zoom') }
        keys[#keys + 1] = { { 'ENTER' }, locale('fleet.rail_save'), true }
        keys[#keys + 1] = { { 'ESC' }, locale('rail.cancel') }
        Rail.show({ title = locale('fleet.look_title'), counter = table.concat(bits, ' · '), hint = locale('fleet.look_hint'), keys = keys })
    end

    local function applyLivery()
        if kind == 'livery' then SetVehicleLivery(veh, livery) else SetVehicleMod(veh, 48, livery - 1, false) end
    end

    local function applyPaint()
        local c1 = PAINTS[paint1][1]
        local c2 = PAINTS[paint2][1]
        SetVehicleColours(veh, c1 or base1, c2 or base2)
    end

    show()
    local saved
    while saved == nil and DoesEntityExist(veh) do
        for i = 1, #BLOCKED do DisableControlAction(0, BLOCKED[i], true) end
        SetEntityLocallyInvisible(ped) -- the camera turns all around the car
        local changed = false
        if count > 0 and (pressed(KEY.left) or pressed(KEY.right)) then
            livery = (livery + (pressed(KEY.right) and 1 or -1)) % count
            applyLivery()
            changed = true
        end
        if #extras > 0 then
            if pressed(KEY.up) or pressed(KEY.down) then
                extra = (extra - 1 + (pressed(KEY.down) and 1 or -1)) % #extras + 1
                changed = true
            elseif pressed(KEY.space) then
                local id = extras[extra]
                on[id] = not on[id]
                SetVehicleExtra(veh, id, not on[id])
                changed = true
            end
        end
        if pressed(KEY.q) or pressed(KEY.e) then
            local step = pressed(KEY.e) and 1 or -1
            if IsDisabledControlPressed(0, KEY.shift) then
                paint2 = (paint2 - 1 + step) % #PAINTS + 1
            else
                paint1 = (paint1 - 1 + step) % #PAINTS + 1
            end
            applyPaint()
            changed = true
        end
        local turn, tilt = GetDisabledControlNormal(0, KEY.lookX), GetDisabledControlNormal(0, KEY.lookY)
        if turn ~= 0.0 or tilt ~= 0.0 then cam.nudge(-turn * 12.0, 0.0, -tilt * 8.0) end
        if pressed(KEY.wheelUp) or pressed(KEY.wheelDown) then
            cam.nudge(0.0, pressed(KEY.wheelUp) and -0.08 or 0.08)
        end
        if pressed(KEY.enter) then saved = true end
        if pressed(KEY.esc) or pressed(KEY.back) then saved = false end
        if changed then show() end
        Wait(0)
    end

    Rail.finish()
    cam.destroy()
    if DoesEntityExist(veh) then DeleteVehicle(veh) end
    SetModelAsNoLongerNeeded(hash)
    if not saved then return false end

    local out = { color1 = PAINTS[paint1][1] or nil, color2 = PAINTS[paint2][1] or nil }
    if kind == 'livery' then out.livery = livery elseif kind == 'modLivery' then out.modLivery = livery - 1 end
    if #extras > 0 then
        out.extras = {}
        for _, id in ipairs(extras) do out.extras[tostring(id)] = on[id] == true end
    end
    return true, utils.fleetLookOf(out)
end

return FleetLook
