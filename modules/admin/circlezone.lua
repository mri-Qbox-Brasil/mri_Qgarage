--- Circle zone drawer: aim the centre, the wheel sets the radius; saved as a polygon so every zone reader stays the same

local Rail = require 'modules.lib.rail'

local SIDES <const> = 24
local HEIGHT <const> = 4.0
local BELOW <const> = 1.0

local function aim()
    local from = GetGameplayCamCoord()
    local rot = math.rad(1) * GetGameplayCamRot(2)
    local dir = vec3(-math.sin(rot.z) * math.abs(math.cos(rot.x)), math.cos(rot.z) * math.abs(math.cos(rot.x)), math.sin(rot.x))
    local to = from + dir * 150.0
    local _, hit, coords = GetShapeTestResult(StartShapeTestRay(from.x, from.y, from.z, to.x, to.y, to.z, 1 | 16, cache.ped, 0))
    if hit == 1 or hit == true then return coords end
end

local function accent()
    local hex = GetConvar('mri:color', '#00E699'):match('^#(%x%x%x%x%x%x)') or '00E699'
    return { tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }
end

--- Ground ring around the centre
local function ring(center, radius)
    local points = {}
    for i = 1, SIDES do
        local a = (i - 1) / SIDES * math.pi * 2
        points[i] = vec3(center.x + math.cos(a) * radius, center.y + math.sin(a) * radius, center.z)
    end
    return points
end

local function drawRing(points, color)
    local up = vec3(0.0, 0.0, HEIGHT)
    for i = 1, #points do
        local p, q = points[i], points[i % #points + 1]
        local p2, q2 = p + up, q + up
        DrawPoly(p.x, p.y, p.z, q.x, q.y, q.z, q2.x, q2.y, q2.z, color[1], color[2], color[3], 50)
        DrawPoly(q2.x, q2.y, q2.z, q.x, q.y, q.z, p.x, p.y, p.z, color[1], color[2], color[3], 50)
        DrawPoly(p.x, p.y, p.z, q2.x, q2.y, q2.z, p2.x, p2.y, p2.z, color[1], color[2], color[3], 50)
        DrawPoly(p2.x, p2.y, p2.z, q2.x, q2.y, q2.z, p.x, p.y, p.z, color[1], color[2], color[3], 50)
        DrawLine(p.x, p.y, p.z, q.x, q.y, q.z, color[1], color[2], color[3], 255)
        DrawLine(p2.x, p2.y, p2.z, q2.x, q2.y, q2.z, color[1], color[2], color[3], 255)
    end
end

local function help(radius, locked)
    local keys = {
        { { 'CLICK' }, locale(locked and 'rail.move_center' or 'rail.center'), not locked },
        { { 'SCROLL' }, locale('rail.radius') },
    }
    if locked then keys[#keys + 1] = { { 'ENTER' }, locale('rail.finish'), true } end
    keys[#keys + 1] = { { 'ESC' }, locale('rail.cancel') }
    Rail.show({ title = locale('rail.circle_title'), counter = locale('rail.radius_value', radius), hint = locale('rail.circle_hint'), keys = keys })
end

local round = function(n) return math.floor(n * 100 + 0.5) / 100 end

--- Blocks until the admin confirms or cancels
---@return {points: vector3[], thickness: number}?
return function()
    local color = accent()
    local radius, center = 6.0, nil
    help(radius, false)

    local result
    while true do
        Wait(0)
        for _, control in ipairs({ 24, 25, 47, 140, 141, 142, 143, 200, 257 }) do DisableControlAction(0, control, true) end

        local cursor = aim()
        local at = center or (cursor and cursor - vec3(0.0, 0.0, BELOW))
        if cursor and not center then
            DrawMarker(28, cursor.x, cursor.y, cursor.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25, 0.25, 0.25, color[1], color[2], color[3], 220, false, false, 2, false, nil, nil, false)
        end
        if at then drawRing(ring(at, radius), color) end

        if IsDisabledControlJustReleased(0, 24) and (center or cursor) then
            center = not center and at or nil
            help(radius, center ~= nil)
        elseif IsControlJustReleased(0, 241) then
            radius = math.min(radius + 0.5, 60.0)
            help(radius, center ~= nil)
        elseif IsControlJustReleased(0, 242) then
            radius = math.max(radius - 0.5, 1.5)
            help(radius, center ~= nil)
        elseif IsControlJustReleased(0, 201) and center then
            local points = {}
            for i, p in ipairs(ring(center, radius)) do points[i] = { x = round(p.x), y = round(p.y), z = round(p.z + HEIGHT / 2) } end
            result = { points = points, thickness = HEIGHT }
            break
        elseif IsDisabledControlJustPressed(0, 200) then
            break
        end
    end

    Rail.finish()
    return result
end
