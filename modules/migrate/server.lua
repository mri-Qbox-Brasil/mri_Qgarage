--- One-time imports on the first boot: garages and custom names from rhd_garage, and the custom
--- names this resource used to keep in data/vehiclesname.json (now in player_vehicles.vehicle_name).

local RESOURCE = GetCurrentResourceName()
local OLD = 'rhd_garage'
local KVP_RHD = 'migrate:rhd_garage'
local KVP_NAMES = 'migrate:vehiclesname'

-- the FiveM Lua has no package.config; a drive letter in the resource path means Windows
local function isWindows()
    return GetResourcePath(RESOURCE):match('^%a:') ~= nil
end

local function readFile(path)
    local f = io.open(path, 'r')
    if not f then return nil end
    local content = f:read('a')
    f:close()
    return content
end

local function decode(content)
    if not content or content == '' then return nil end
    local ok, data = pcall(json.decode, content)
    return ok and type(data) == 'table' and data or nil
end

--- Newest copy of rhd_garage parked in backup_disabledscripts (folders are named by date).
local function findInBackup()
    if not io.popen then return nil end
    local root = GetResourcePath(RESOURCE):match('^(.-)[/\\]resources[/\\]')
    if not root then return nil end

    local cmd = isWindows()
        and ('dir "%s\\backup_disabledscripts\\%s" /s /b /ad 2>nul'):format((root:gsub('/', '\\')), OLD)
        or ('find "%s/backup_disabledscripts" -maxdepth 6 -type d -name %s 2>/dev/null'):format(root, OLD)
    local ok, pipe = pcall(io.popen, cmd)
    if not ok or not pipe then return nil end

    local found = {}
    for line in pipe:lines() do
        line = line:gsub('[\r\n]+$', '')
        if line:match('[/\\]' .. OLD .. '$') then found[#found + 1] = line end
    end
    pipe:close()
    table.sort(found)

    for i = #found, 1, -1 do
        local sep = isWindows() and '\\' or '/'
        local garages = decode(readFile(found[i] .. sep .. 'data' .. sep .. 'garages.json'))
        if garages then
            return garages, decode(readFile(found[i] .. sep .. 'data' .. sep .. 'vehiclesname.json')), found[i]
        end
    end
end

local function loadOld()
    if GetResourceState(OLD) ~= 'missing' then
        local garages = decode(LoadResourceFile(OLD, 'data/garages.json'))
        if garages then
            return garages, decode(LoadResourceFile(OLD, 'data/vehiclesname.json')), ('resources (%s)'):format(OLD)
        end
    end
    return findInBackup()
end

--- {plate = {name = ...}} into the vehicle_name column; the json name is what the players saw
---@return integer
local function importNames(names)
    if type(names) ~= 'table' then return 0 end
    local count = 0
    for plate, data in pairs(names) do
        local name = type(data) == 'table' and data.name
        if type(plate) == 'string' and type(name) == 'string' and name ~= '' and Vehicles.setName(plate, name) then
            count += 1
        end
    end
    return count
end

local function done(key) SetResourceKvp(key, os.date('%Y-%m-%d %H:%M:%S')) end

CreateThread(function()
    while not QG.dbReady do Wait(100) end
    if not GetResourceKvpString(KVP_NAMES) then
        local count = importNames(decode(LoadResourceFile(RESOURCE, 'data/vehiclesname.json')))
        done(KVP_NAMES)
        if count > 0 then lib.print.info(('%d nomes de veiculo passaram do vehiclesname.json para o banco'):format(count)) end
    end

    if GetResourceKvpString(KVP_RHD) or QG.garagesBroken then return end
    local oldGarages, oldNames, from = loadOld()
    if not oldGarages then return done(KVP_RHD) end

    -- the server's own rhd setup wins: player cars are stored under those labels and positions
    local garages = 0
    for label, data in pairs(oldGarages) do
        if type(data) == 'table' then
            GarageZone[label] = data
            garages += 1
        end
    end
    local names = importNames(oldNames)
    if garages > 0 then
        SaveResourceFile(RESOURCE, 'data/garages.json', json.encode(GarageZone, { indent = true }), -1)
    end
    done(KVP_RHD)
    lib.print.info(('importadas %d garagens e %d nomes de veiculo do rhd_garage (%s)'):format(garages, names, from))

    -- clients read garages.json from the files sent at resource start, so restart once to ship the merged list
    if garages > 0 then
        SetTimeout(1000, function() ExecuteCommand(('ensure %s'):format(RESOURCE)) end)
    end
end)
