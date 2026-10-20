--- Key rail of the world tools (PlaceRail on the NUI), the same bar every MRI resource shows instead of a textUI
local Rail = {}

---@class RailKey
---@field [1] string[] keys pressed together, e.g. { 'SHIFT', 'SCROLL' }; 'SCROLL' draws the mouse wheel
---@field [2] string label
---@field [3] boolean? accent, for the key that confirms

---@param data {title: string, counter: string?, hint: string?, keys: RailKey[]}
function Rail.show(data)
    local keys = {}
    for i, k in ipairs(data.keys) do keys[i] = { keys = k[1], label = k[2], accent = k[3] == true } end
    SendNUIMessage({ action = 'placeHud', data = { title = data.title, counter = data.counter, hint = data.hint, keys = keys } })
    -- escBusy: Esc belongs to this tool, so a pause menu that reads Esc even while blocked stays shut
    if not LocalPlayer.state.escBusy then LocalPlayer.state:set('escBusy', true, false) end
end

function Rail.hide()
    SendNUIMessage({ action = 'placeHud', data = false })
end

local ESC <const> = 200

--- End of a world tool: hide the rail and keep Esc blocked until it is released, or the pause menu opens on the release
function Rail.finish()
    Rail.hide()
    while IsDisabledControlPressed(0, ESC) or IsControlPressed(0, ESC) do
        DisableControlAction(0, ESC, true)
        Wait(0)
    end
    DisableControlAction(0, ESC, true)
    LocalPlayer.state:set('escBusy', false, false)
end

-- a restart in the middle of a tool must not leave the pause menu shut for good
AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.escBusy then LocalPlayer.state:set('escBusy', false, false) end
end)

return Rail
