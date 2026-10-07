-- Garage/vehicle data loaded from the JSON files under data/. Kept separate from
-- config.lua (which is only the Config table). Loads after config.lua.

GarageZone = lib.loadJson('data.garages') ---@type table<string, GarageData>

-- One source of truth for a garage's interiors: the `interiors` list. Migrate the
-- legacy single `interior` field on load so no other code has to handle both shapes.
for _, g in pairs(GarageZone) do
    if type(g) == 'table' then
        if g.interior and not g.interiors then g.interiors = { g.interior } end
        g.interior = nil
    end
end

CNV = lib.loadJson('data.vehiclesname') ---@type table<string, CustomName>

-- Interiors: data/interiors.json is the single source of truth for the interior
-- catalog (admin edits it in-game via /admingarage; the server normalizes and
-- rewrites it on boot). Kept as ONE table mutated in place so cached references
-- stay valid across live syncs.
Interiors = {} ---@type table<string, table>
do
    local ok, data = pcall(lib.loadJson, 'data.interiors')
    if ok and type(data) == 'table' then
        Interiors = data
    else
        lib.print.error('data/interiors.json ausente ou inválido — nenhum interior carregado')
    end
end
