--- Optional DrawMarker over each garage (set per garage in the admin panel, GarageData.marker).
QG.markers = {}

local DRAW_DISTANCE <const> = 30.0

--- Marker types offered in the panel: floating icons bob above the ground, flat ones lie on it
local STYLES <const> = {
    [36] = { lift = 1.0, bob = true, faceCamera = false, rotate = true },  -- car
    [20] = { lift = 1.0, bob = true, faceCamera = true, rotate = false },  -- arrow
    [21] = { lift = 1.0, bob = true, faceCamera = false, rotate = true },  -- chevron
    [1] = { lift = 0.0, bob = false, faceCamera = false, rotate = false }, -- cylinder
    [27] = { lift = 0.03, bob = false, faceCamera = false, rotate = true }, -- ground ring
}
QG.markers.types = STYLES

local markers = {}

local function hexToRgb(hex)
    if type(hex) ~= 'string' or not hex:match('^#%x%x%x%x%x%x$') then return end
    return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

---@param data table<string, GarageData>?
function QG.markers.refresh(data)
    markers = {}
    for label, garage in pairs(data or GarageZone) do
        local m = garage.marker
        local points = garage.zones and garage.zones.points
        if type(m) == 'table' and STYLES[m.type] and type(points) == 'table' and #points > 0 then
            local x, y, z = 0.0, 0.0, math.huge
            for _, p in ipairs(points) do
                x, y, z = x + p.x, y + p.y, math.min(z, p.z)
            end
            -- empty color follows the suite accent
            local r, g, b = hexToRgb(m.color)
            if not r then r, g, b = hexToRgb(GetConvar('mri:color', '#00E699')) end
            markers[#markers + 1] = {
                label = label,
                garage = garage,
                coords = vec3(x / #points, y / #points, z),
                style = STYLES[m.type],
                type = m.type,
                size = (tonumber(m.size) or 1.0) + 0.0, -- the panel may save 1 as an integer
                r = r or 0, g = g or 230, b = b or 153,
            }
        end
    end
end

--- Ground is only known once the area is streamed, so it is resolved when the player gets close
local function groundOf(marker)
    if marker.ground then return marker.ground end
    local c = marker.coords
    local found, z = GetGroundZFor_3dCoord(c.x, c.y, c.z + 3.0, false)
    if found then marker.ground = z end
    return marker.ground or c.z
end

CreateThread(function()
    while true do
        local pos = GetEntityCoords(cache.ped)
        local near = {}
        for i = 1, #markers do
            local m = markers[i]
            if #(pos - m.coords) <= DRAW_DISTANCE and QG.zones.authorize(m.label, m.garage) then
                near[#near + 1] = m
            end
        end

        if #near == 0 or QG.garageOpen then
            -- the open garage stands its preview car right where the marker would be
            Wait(500)
        else
            local recheckAt = GetGameTimer() + 500
            while GetGameTimer() < recheckAt and not QG.garageOpen do
                for i = 1, #near do
                    local m = near[i]
                    local s = m.style
                    local c = m.coords
                    DrawMarker(m.type, c.x, c.y, groundOf(m) + s.lift, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                        m.size, m.size, s.lift > 0.0 and m.size or 0.6 * m.size,
                        m.r, m.g, m.b, 170, s.bob, s.faceCamera, 2, s.rotate, nil, nil, false)
                end
                Wait(0)
            end
        end
    end
end)
