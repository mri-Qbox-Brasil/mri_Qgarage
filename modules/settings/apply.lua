--- Panel settings written over Config, on the server and on every client, so readers keep using Config
local STATE_KEY <const> = 'mri_Qgarage:settings'

local function vec3Of(p) return vec3(p.x + 0.0, p.y + 0.0, p.z + 0.0) end

---@param s table? the public settings (everything but the logs)
function QG.applySettings(s)
    if type(s) ~= 'table' then return end

    local general = s.general
    if general then
        Config.TakeoutMode = general.takeoutMode
        Config.FleetTakeoutMode = general.fleetTakeoutMode
        Config.SpawnInVehicle = general.spawnInVehicle
        Config.VehiclesInAllGarages = general.allGarages
        Config.DisableVehicleCamera = not general.vehicleCamera
    end

    local actions = s.actions
    if actions then
        Config.TransferVehicle = { enable = actions.transfer.enabled, price = actions.transfer.price }
        Config.SwapGarage = { enable = actions.swap.enabled, price = actions.swap.price }
        Config.ChangeVehName = { enable = actions.rename.enabled, price = actions.rename.price }
        Config.GiveKeys = { enable = actions.keys.enabled, price = actions.keys.price, onspawn = actions.keys.onSpawn, tempkeys = actions.keys.temporary }
    end

    if s.depot then
        local prices = {}
        for class, price in pairs(s.depot.prices) do prices[tonumber(class)] = price end
        Config.ImpoundPrice = prices
    end

    local impound = s.policeImpound
    if impound then
        local location = {}
        for i, lot in ipairs(impound.lots) do
            local points = {}
            for j, point in ipairs(lot.points) do points[j] = vec3Of(point) end
            location[i] = {
                label = lot.label,
                blip = { enable = lot.blip.enabled, sprite = lot.blip.sprite, colour = lot.blip.color },
                zones = { points = points, thickness = lot.thickness },
            }
        end
        Config.UsePoliceImpound = impound.enabled
        Config.PoliceImpound = { maxFine = impound.maxFine, Target = { groups = impound.groups }, location = location }
    end

    local interior = s.interior
    if interior then
        Config.Interior = { enable = interior.enabled, enterTime = interior.enterTime }
    end
end

if IsDuplicityVersion() then return end

QG.applySettings(GlobalState[STATE_KEY])

AddStateBagChangeHandler(STATE_KEY, 'global', function(_, _, value)
    QG.applySettings(value)
    TriggerEvent('mri_Qgarage:client:settingsApplied')
end)
