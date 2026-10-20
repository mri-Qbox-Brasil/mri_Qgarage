Config = {}

-- Resource namespace; declared here because config.lua is the first shared script
QG = QG or {}

--- Integrations are detected from what the server runs
local function firstStarted(list)
    for _, name in ipairs(list) do
        if GetResourceState(name) == 'started' or GetResourceState(name) == 'starting' then return name end
    end
end

Config.Target = GetResourceState('ox_target') == 'missing' and GetResourceState('qb-target') ~= 'missing' and 'qb' or 'ox'
Config.RadialMenu = GetResourceState('qb-radialmenu') ~= 'missing' and 'qb' or 'ox'
Config.FuelScript = firstStarted({ 'ox_fuel', 'cdn-fuel', 'LegacyFuel', 'ps-fuel', 'lj-fuel' }) or 'ox_fuel'

--- Everything below is edited in game (panel, Ajustes tab, saved in data/settings.json); these only seed a missing option

Config.TakeoutMode = 'walk'          -- 'walk' or 'ghost'
Config.SpawnInVehicle = false
Config.VehiclesInAllGarages = false
Config.DisableVehicleCamera = false

Config.TransferVehicle = { enable = true, price = 100 }
Config.SwapGarage = { enable = true, price = 500 }
Config.ChangeVehName = { enable = true, price = 15000 }
Config.GiveKeys = { enable = true, price = 500, onspawn = true, tempkeys = false }

Config.Interior = { enable = false, enterTime = 5000 }

-- depot fee per vehicle class (GetVehicleClass)
Config.ImpoundPrice = {
    [0] = 15000, [1] = 15000, [2] = 15000, [3] = 15000, [4] = 15000, [5] = 15000, [6] = 15000,
    [7] = 15000, [8] = 15000, [9] = 15000, [10] = 15000, [11] = 15000, [12] = 15000, [13] = 15000,
    [14] = 15000, [15] = 15000, [16] = 15000, [17] = 15000, [18] = 0, [19] = 15000, [20] = 15000, [21] = 0,
}

Config.UsePoliceImpound = true
Config.PoliceImpound = {
    maxFine = 1000000,
    Target = { groups = { police = 0 } },
    location = {
        {
            label = 'Pátio do Detran',
            blip = { enable = true, sprite = 473, colour = 40 },
            zones = {
                points = {
                    vec3(824.69, -1334.02, 26.0),
                    vec3(831.70, -1337.27, 26.0),
                    vec3(831.74, -1354.03, 26.0),
                    vec3(832.11, -1355.48, 26.0),
                    vec3(824.73, -1352.04, 26.0),
                },
                thickness = 4.0,
            },
        },
    },
}

--- Filled at runtime by the housing bridge
Config.HouseGarages = {}
