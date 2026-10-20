-- Garage/vehicle data loaded from the JSON files under data/. Kept separate from
-- config.lua (which is only the Config table). Loads after config.lua.

local RESOURCE <const> = GetCurrentResourceName()

--- data/<name>.json is this server's copy (out of git, kept on updates); a missing one starts from data/<name>.default.json
---@return table? data nil when the server copy is broken, so nothing writes over it
local function loadData(name)
    local file = ('data/%s.json'):format(name)
    local raw = LoadResourceFile(RESOURCE, file)
    if not raw or raw == '' then
        raw = LoadResourceFile(RESOURCE, ('data/%s.default.json'):format(name))
        -- the client may not have the server copy yet (created after the file list was built)
        if raw and IsDuplicityVersion() then SaveResourceFile(RESOURCE, file, raw, -1) end
    end
    local ok, data = pcall(json.decode, raw or '')
    if ok and type(data) == 'table' then return data end
    lib.print.error(('%s ausente ou inválido, nada carregado (verifique a sintaxe do JSON)'):format(file))
end

--- Replace a data table's contents keeping the same table, so cached references stay valid
function QG.replaceData(target, source)
    for k in pairs(target) do target[k] = nil end
    for k, v in pairs(source) do target[k] = v end
end

-- One source of truth for a garage's interiors: the `interiors` list. Migrate the
-- legacy single `interior` field on load so no other code has to handle both shapes.
function QG.normalizeGarages(garages)
    for _, g in pairs(garages) do
        if type(g) == 'table' then
            if g.interior and not g.interiors then g.interiors = { g.interior } end
            g.interior = nil
        end
    end
    return garages
end

local garages = loadData('garages')
QG.garagesBroken = garages == nil -- a broken server copy is never written over
GarageZone = QG.normalizeGarages(garages or {}) ---@type table<string, GarageData>

-- Interiors: the interior catalog (admin edits it in-game via /admingarage; the server
-- normalizes and rewrites it on boot). Kept as ONE table mutated in place so cached
-- references stay valid across live syncs.
Interiors = loadData('interiors') or {} ---@type table<string, table>
