--- Polygon zone drawer of the garage: each corner marked with the aim, with the key rail and numbered corners

local Rail = require 'modules.lib.rail'

local BELOW <const> = 1.0 -- the zone starts this far under the floor, so a point on the ground is always inside
local MIN_POINTS <const> = 3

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

local function quad(a, b, c, d, color, alpha)
    DrawPoly(a.x, a.y, a.z, b.x, b.y, b.z, c.x, c.y, c.z, color[1], color[2], color[3], alpha)
    DrawPoly(c.x, c.y, c.z, b.x, b.y, b.z, a.x, a.y, a.z, color[1], color[2], color[3], alpha)
    DrawPoly(a.x, a.y, a.z, c.x, c.y, c.z, d.x, d.y, d.z, color[1], color[2], color[3], alpha)
    DrawPoly(d.x, d.y, d.z, c.x, c.y, c.z, a.x, a.y, a.z, color[1], color[2], color[3], alpha)
end

local function wall(p, q, height, color, alpha)
    local up = vec3(0.0, 0.0, height)
    quad(p, q, q + up, p + up, color, alpha)
    DrawLine(p.x, p.y, p.z, q.x, q.y, q.z, color[1], color[2], color[3], 255)
    DrawLine(p.x + up.x, p.y + up.y, p.z + up.z, q.x + up.x, q.y + up.y, q.z + up.z, color[1], color[2], color[3], 255)
end

--- Corner number floating over each marked corner
local function label(p, text)
    local onScreen, x, y = World3dToScreen2d(p.x, p.y, p.z + BELOW + 0.6)
    if not onScreen then return end
    SetTextFont(4)
    SetTextScale(0.0, 0.4)
    SetTextCentre(true)
    SetTextOutline()
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(x, y)
end

local function help(count, height)
    Rail.show({
        title = locale('rail.polygon_title'),
        counter = locale('rail.polygon_count', count, height),
        hint = locale('rail.polygon_hint'),
        keys = {
            { { 'E' }, locale('rail.corner'), true },
            { { 'SCROLL' }, locale('rail.height') },
            { { 'BACKSPACE' }, locale('rail.undo') },
            { { 'R' }, locale('rail.restart') },
            { { 'ENTER' }, locale('rail.finish') },
            { { 'ESC' }, locale('rail.cancel') },
        },
    })
end

local round = function(n) return math.floor(n * 100 + 0.5) / 100 end

--- Blocks until the admin finishes or cancels
---@param height number? zone height in meters
---@return {points: vector3[], thickness: number}?
return function(height)
    height = height or 4.0
    local color = accent()
    local corners = {} ---@type vector3[] bottom of each corner
    help(0, height)

    local result
    while true do
        Wait(0)
        for _, control in ipairs({ 24, 25, 38, 45, 47, 140, 141, 142, 143, 177, 194, 200, 257 }) do DisableControlAction(0, control, true) end

        local cursor = aim()
        local cursorBottom = cursor and cursor - vec3(0.0, 0.0, BELOW)
        if cursor then
            DrawMarker(28, cursor.x, cursor.y, cursor.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25, 0.25, 0.25, color[1], color[2], color[3], 220, false, false, 2, false, nil, nil, false)
        end

        local n = #corners
        for i = 1, n - 1 do wall(corners[i], corners[i + 1], height, color, 60) end
        if n > 0 and cursorBottom then
            wall(corners[n], cursorBottom, height, { 255, 255, 255 }, 35)
            if n > 1 then wall(cursorBottom, corners[1], height, { 255, 255, 255 }, 20) end
        elseif n > 2 then
            wall(corners[n], corners[1], height, color, 60)
        end
        for i = 1, n do label(corners[i], tostring(i)) end

        if (IsDisabledControlJustPressed(0, 38) or IsDisabledControlJustPressed(0, 24)) and cursorBottom then
            corners[n + 1] = cursorBottom
            utils.uiSound('select')
            help(#corners, height)
        elseif IsControlJustPressed(0, 241) then
            height = math.min(height + 0.5, 50.0)
            help(n, height)
        elseif IsControlJustPressed(0, 242) then
            height = math.max(height - 0.5, 1.0)
            help(n, height)
        elseif (IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 194)) and n > 0 then
            corners[n] = nil
            utils.uiSound('back')
            help(#corners, height)
        elseif IsDisabledControlJustPressed(0, 45) and n > 0 then
            corners = {}
            help(0, height)
        elseif IsControlJustPressed(0, 201) or IsControlJustPressed(0, 191) then
            if n >= MIN_POINTS then
                local points = {}
                -- ox_lib poly zones take the points at mid height; plain tables, a vector3 does not survive the JSON answer to the panel
                for i, p in ipairs(corners) do points[i] = { x = round(p.x), y = round(p.y), z = round(p.z + height / 2) } end
                result = { points = points, thickness = height }
                break
            end
            utils.uiSound('error')
            utils.notify(locale('createzone.min_points', MIN_POINTS), 'error')
        elseif IsDisabledControlJustPressed(0, 200) then
            break
        end
    end

    Rail.finish()
    return result
end
