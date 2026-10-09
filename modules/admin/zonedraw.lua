local Zones = {}

local creatorActive = false
local xCoord, yCoord, zCoord, height
local points = {}

local function updateText()
    local text = table.concat({
        locale('createzone.title'), '  \n',
        locale('createzone.place'), '  \n',
        locale('createzone.height', ('%.1f'):format(height or 4.0)), '  \n',
        locale('createzone.undo'), '  \n',
        locale('createzone.finish'), '  \n',
        locale('createzone.cancel'), '  \n',
        locale('createzone.points', #points),
    })
    utils.drawtext('show', text)
end

--- Close Zone Creator
---@param cancel? boolean
---@param data? {onCreated: fun(zone: OxZone), onCancel: fun()?}
local function closeCreator(cancel, data)
    if cancel and data and data.onCancel then data.onCancel() end
    if not cancel and data and data.onCreated then
        ---@class OxZone
        local zoneData = { points = {}, thickness = height }
        for i = 1, #points do
            zoneData.points[i] = vec(points[i].x, points[i].y, zCoord)
        end
        data.onCreated(zoneData)
    end

    creatorActive = false
    utils.drawtext('hide')
end

---@param rec vector3[]
local function drawRectangle(rec)
    DrawPoly(rec[1].x, rec[1].y, rec[1].z, rec[2].x, rec[2].y, rec[2].z, rec[3].x, rec[3].y, rec[3].z, 240, 229, 5, 120)
    DrawPoly(rec[2].x, rec[2].y, rec[2].z, rec[1].x, rec[1].y, rec[1].z, rec[3].x, rec[3].y, rec[3].z, 240, 229, 5, 120)
    DrawPoly(rec[1].x, rec[1].y, rec[1].z, rec[4].x, rec[4].y, rec[4].z, rec[3].x, rec[3].y, rec[3].z, 240, 229, 5, 120)
    DrawPoly(rec[4].x, rec[4].y, rec[4].z, rec[1].x, rec[1].y, rec[1].z, rec[3].x, rec[3].y, rec[3].z, 240, 229, 5, 120)
end

--- Draw the polygon walls between placed points, plus a live preview edge to the
--- point currently under the crosshair (xCoord/yCoord).
local function drawLines()
    if #points == 0 then return end
    local thickness = vec(0, 0, height / 2)
    local activeA, activeB = vec(xCoord, yCoord, zCoord) + thickness, vec(xCoord, yCoord, zCoord) - thickness

    for i = 1, #points do
        points[i] = vec(points[i].x, points[i].y, zCoord)
        local a = points[i] + thickness
        local b = points[i] - thickness
        local c = (points[i + 1] and vec(points[i + 1].x, points[i + 1].y, zCoord) or points[1]) + thickness
        local d = (points[i + 1] and vec(points[i + 1].x, points[i + 1].y, zCoord) or points[1]) - thickness
        local e = points[i]
        local f = (points[i + 1] and vec(points[i + 1].x, points[i + 1].y, zCoord) or points[1])

        if i == #points then
            -- close the loop back to the first point, and preview the edge to the crosshair
            DrawLine(a.x, a.y, a.z, b.x, b.y, b.z, 255, 42, 24, 225)
            DrawLine(activeA.x, activeA.y, activeA.z, c.x, c.y, c.z, 255, 42, 24, 225)
            DrawLine(activeB.x, activeB.y, activeB.z, d.x, d.y, d.z, 255, 42, 24, 225)
            DrawLine(a.x, a.y, a.z, activeA.x, activeA.y, activeA.z, 0, 255, 0, 160)
            DrawLine(b.x, b.y, b.z, activeB.x, activeB.y, activeB.z, 0, 255, 0, 160)
            DrawLine(e.x, e.y, e.z, xCoord, yCoord, zCoord, 0, 255, 0, 160)
            DrawLine(xCoord, yCoord, zCoord, f.x, f.y, f.z, 255, 42, 24, 225)
        else
            DrawLine(a.x, a.y, a.z, b.x, b.y, b.z, 255, 42, 24, 225)
            DrawLine(a.x, a.y, a.z, c.x, c.y, c.z, 255, 42, 24, 225)
            DrawLine(b.x, b.y, b.z, d.x, d.y, d.z, 255, 42, 24, 225)
            DrawLine(e.x, e.y, e.z, f.x, f.y, f.z, 255, 42, 24, 225)
        end

        if i == #points then
            drawRectangle({a, b, activeB, activeA})
            drawRectangle({activeA, activeB, d, c})
        else
            drawRectangle({a, b, d, c})
        end
    end
end

--- Raycast-driven zone creator: aim at the ground with the crosshair and left
--- click to drop a point. Blocks the calling thread until finished or cancelled.
---@param data? {onCreated: fun(zone: OxZone), onCancel: fun()?}
function Zones.startCreator(data)
    if creatorActive then return end
    creatorActive = true

    points = {}
    height = 4.0
    -- Flat base Z at the player's feet — garage zones sit on the ground.
    zCoord = GetEntityCoords(cache.ped).z

    updateText()

    while creatorActive do
        Wait(0)

        -- Where is the player aiming? Raycast from the gameplay camera to the world.
        local _, endPos = utils.raycastCam(150.0)
        if endPos then
            xCoord = endPos.x + 0.0
            yCoord = endPos.y + 0.0
            -- Marker on the actual surface under the crosshair.
            DrawMarker(28, endPos.x, endPos.y, endPos.z, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.35, 0.35, 0.35, 240, 229, 5, 160, false, false, 2, false, nil, nil, false)
        end

        drawLines()

        -- Block shooting / aiming so the mouse is free to place points.
        DisableControlAction(0, 24, true)  -- attack (LMB)
        DisableControlAction(0, 25, true)  -- aim (RMB)
        DisableControlAction(0, 47, true)  -- weapon
        DisableControlAction(0, 257, true) -- attack2
        DisableControlAction(0, 140, true) -- melee light
        DisableControlAction(0, 141, true) -- melee heavy
        DisableControlAction(0, 142, true) -- melee alt
        DisableControlAction(0, 143, true) -- melee block

        if IsDisabledControlJustReleased(0, 24) then          -- LMB: place a point
            points[#points + 1] = vec2(xCoord, yCoord)
            updateText()
        elseif IsControlJustReleased(0, 241) then             -- scroll up: taller
            height = height + 0.5
            updateText()
        elseif IsControlJustReleased(0, 242) then             -- scroll down: shorter
            if height > 0.5 then height = height - 0.5 end
            updateText()
        elseif IsControlJustReleased(0, 194) then             -- backspace: undo
            if #points > 0 then
                points[#points] = nil
                updateText()
            end
        elseif IsControlJustReleased(0, 201) then             -- enter: finish
            if #points >= 3 then
                closeCreator(false, data)
            else
                utils.notify(locale('createzone.need3'), 'error')
            end
        elseif IsControlJustPressed(0, 200) then              -- esc: cancel
            SetPauseMenuActive(false)
            closeCreator(true, data)
        end
    end
end

return Zones
