--- Server options edited in the admin panel; data/settings.json stays off files{} so secrets never reach players
QG.settings = {}

local FILE <const> = 'data/settings.json'
local STATE_KEY <const> = 'mri_Qgarage:settings'
local PRIVATE <const> = { logs = true }

--- The first run starts from config.lua, so a server that edited it keeps its values
local function seedPrices()
    local out = {}
    for class = 0, 21 do out[tostring(class)] = tonumber(Config.ImpoundPrice and Config.ImpoundPrice[class]) or 0 end
    return out
end

local function seedLots()
    local out = {}
    for _, loc in ipairs(Config.PoliceImpound and Config.PoliceImpound.location or {}) do
        local points = {}
        for i, point in ipairs(loc.zones and loc.zones.points or {}) do points[i] = { x = point.x, y = point.y, z = point.z } end
        local blip = loc.blip or {}
        out[#out + 1] = {
            label = loc.label,
            points = points,
            thickness = loc.zones and loc.zones.thickness or 4.0,
            blip = { enabled = blip.enable == true, sprite = blip.sprite or 473, color = blip.colour or 40 },
        }
    end
    return out
end

local function seedGroups()
    local groups = Config.PoliceImpound and Config.PoliceImpound.Target and Config.PoliceImpound.Target.groups
    return type(groups) == 'table' and groups or { police = 0 }
end

local DEFAULTS <const> = {
    general = {
        takeoutMode = Config.TakeoutMode == 'ghost' and 'ghost' or 'walk',
        fleetTakeoutMode = 'same', -- job garage fleet: 'same' follows takeoutMode
        spawnInVehicle = Config.SpawnInVehicle == true,
        allGarages = Config.VehiclesInAllGarages == true,
        vehicleCamera = Config.DisableVehicleCamera ~= true,
    },
    actions = {
        transfer = { enabled = Config.TransferVehicle.enable ~= false, price = Config.TransferVehicle.price or 0 },
        swap = { enabled = Config.SwapGarage.enable ~= false, price = Config.SwapGarage.price or 0 },
        rename = { enabled = Config.ChangeVehName.enable ~= false, price = Config.ChangeVehName.price or 0 },
        keys = {
            enabled = Config.GiveKeys.enable ~= false,
            price = Config.GiveKeys.price or 0,
            onSpawn = Config.GiveKeys.onspawn == true,
            temporary = Config.GiveKeys.tempkeys == true,
        },
    },
    depot = {
        prices = seedPrices(),
        onRestart = 'garage', -- a car left out when the server goes down: 'garage' (back, no fee) or 'depot' (pays the fee)
    },
    policeImpound = {
        enabled = Config.UsePoliceImpound == true,
        maxFine = Config.PoliceImpound and Config.PoliceImpound.maxFine or 1000000,
        groups = seedGroups(), -- {job = minimum grade}
        lots = seedLots(),
    },
    interior = {
        enabled = Config.Interior.enable == true,
        enterTime = Config.Interior.enterTime or 5000,
    },
    store = {
        blockOccupied = false,
    },
    sell = {
        enabled = false,
        percent = 50,
    },
    parking = {
        enabled = false,
        maxPerPlayer = 2,
        blockInGarageZones = true,
        zones = {}, -- no-parking polygons {label, points}
    },
    logs = {
        url = '',
        categories = {
            garage = { enabled = false, url = '' },
            economy = { enabled = true, url = '' },
            impound = { enabled = true, url = '' },
            admin = { enabled = true, url = '' },
            parking = { enabled = false, url = '' },
        },
    },
}

-- maps and lists taken whole from the panel (then cleaned), never merged key by key
local WHOLE <const> = {
    [DEFAULTS.policeImpound.groups] = true,
    [DEFAULTS.policeImpound.lots] = true,
    [DEFAULTS.parking.zones] = true,
}

local current = {}

--- Copy of the defaults taking, per key, the new value or else the previous one, only when it keeps the default's type
local function merge(defaults, new, previous)
    local out = {}
    for k, v in pairs(defaults) do
        local n, p
        if type(new) == 'table' then n = new[k] end
        if type(previous) == 'table' then p = previous[k] end
        if type(v) == 'table' and WHOLE[v] then
            out[k] = type(n) == 'table' and n or type(p) == 'table' and p or v
        elseif type(v) == 'table' then
            out[k] = merge(v, n, p)
        elseif type(n) == type(v) then
            out[k] = n
        elseif type(p) == type(v) then
            out[k] = p
        else
            out[k] = v
        end
        -- every number here is a price, a count or a time
        if type(out[k]) == 'number' then out[k] = math.max(out[k], 0) end
    end
    return out
end

local function isPoint(p)
    return (type(p) == 'table' or type(p) == 'vector3' or type(p) == 'vector4') and tonumber(p.x) and tonumber(p.y) and tonumber(p.z)
end

local function cleanPoints(list)
    local points = {}
    for _, p in ipairs(type(list) == 'table' and list or {}) do
        if isPoint(p) then points[#points + 1] = { x = tonumber(p.x) + 0.0, y = tonumber(p.y) + 0.0, z = tonumber(p.z) + 0.0 } end
    end
    return points
end

local function text(value, fallback, max)
    value = type(value) == 'string' and value:gsub('^%s+', ''):gsub('%s+$', '') or ''
    return (value ~= '' and value or fallback):sub(1, max or 40)
end

local function whole(n) return math.max(math.floor(tonumber(n) or 0), 0) end

--- No-parking zones come whole from the panel: keep only well formed polygons
local function cleanZones(zones)
    local out = {}
    for _, z in ipairs(zones) do
        local points = cleanPoints(type(z) == 'table' and z.points)
        if #points >= 3 then out[#out + 1] = { label = text(z.label, tostring(#out + 1)), points = points } end
    end
    return out
end

local function cleanGroups(groups)
    local out = {}
    for name, grade in pairs(groups) do
        if type(name) == 'string' and name ~= '' then out[name] = whole(grade) end
    end
    return out
end

local function cleanLots(lots)
    local out = {}
    for _, lot in ipairs(lots) do
        local points = cleanPoints(type(lot) == 'table' and lot.points)
        if #points >= 3 then
            local blip = type(lot.blip) == 'table' and lot.blip or {}
            out[#out + 1] = {
                label = text(lot.label, locale('impound_lot.default_label', #out + 1)),
                points = points,
                thickness = math.min(math.max(tonumber(lot.thickness) or 4.0, 1.0), 50.0),
                blip = { enabled = blip.enabled == true, sprite = whole(blip.sprite) > 0 and whole(blip.sprite) or 473, color = whole(blip.color) },
            }
        end
    end
    return out
end

local CLEAN <const> = {
    parking = function(s) s.zones = cleanZones(s.zones) end,
    policeImpound = function(s)
        s.groups = cleanGroups(s.groups)
        s.lots = cleanLots(s.lots)
        s.maxFine = math.max(s.maxFine, 1)
    end,
    depot = function(s)
        if s.onRestart ~= 'depot' then s.onRestart = 'garage' end
    end,
    general = function(s)
        if s.takeoutMode ~= 'ghost' then s.takeoutMode = 'walk' end
        if s.fleetTakeoutMode ~= 'walk' and s.fleetTakeoutMode ~= 'ghost' then s.fleetTakeoutMode = 'same' end
    end,
}

--- Everything but the logs goes to the clients and over Config
local function publish()
    local public = {}
    for section, values in pairs(current) do
        if not PRIVATE[section] then public[section] = values end
    end
    QG.applySettings(public)
    GlobalState[STATE_KEY] = public
end

local function load()
    local raw = LoadResourceFile(GetCurrentResourceName(), FILE)
    local ok, saved = pcall(json.decode, raw or '')
    current = merge(DEFAULTS, ok and saved or nil)
    for section, clean in pairs(CLEAN) do clean(current[section]) end
    publish()
end
load()

---@param section string
---@return table
function QG.settings.get(section)
    return current[section]
end

local function write()
    if not SaveResourceFile(GetCurrentResourceName(), FILE, json.encode(current, { indent = true }), -1) then
        lib.print.error(('could not write %s'):format(FILE))
        return false
    end
    return true
end

--- Save one section from inside the resource (world tools), with the same checks as the panel
---@return boolean ok
function QG.settings.save(section, values)
    if not DEFAULTS[section] or type(values) ~= 'table' then return false end
    current[section] = merge(DEFAULTS[section], values, current[section])
    if CLEAN[section] then CLEAN[section](current[section]) end
    if not write() then return false end
    publish()
    TriggerEvent('mri_Qgarage:server:settingsChanged', section, current[section])
    return true
end

lib.callback.register('mri_Qgarage:cb_server:getSettings', function(source)
    if not isGarageAdmin(source) then return false end
    return current
end)

--- One section at a time; unknown keys and wrong types fall back to what was there
lib.callback.register('mri_Qgarage:cb_server:saveSettings', function(source, section, values)
    if not isGarageAdmin(source) then return false, locale('garage.no_admin_permission') end
    if type(section) ~= 'string' or not QG.settings.save(section, values) then
        return false, locale('garage.garage_save_failed')
    end
    QG.log('admin', 'settings_saved', source, { { 'section', section } })
    return true
end)
