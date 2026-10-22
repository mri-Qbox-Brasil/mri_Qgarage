--- Fleet of job garages: service cars without an owner, one out per player, back to the fleet when stored.
--- An owned fleet keeps each car in mri_qgarage_fleet (plate, tuning, damage) and a boss can give one to a member.
QG.fleet = {}

local out = {} ---@type table<number, {entity: number, plate: string, garage: string, model: string, unit: integer?}>
local FLEET_UNITS_MAX <const> = 50 -- same cap as utils.fleetOf

local function carkeys()
    return GetResourceState('mri_Qcarkeys') == 'started'
end

---@return FleetEntry?
function QG.fleet.entry(gz, model)
    for _, e in ipairs(utils.fleetOf(gz.vehicles)) do
        if e.model == model then return e end
    end
end

--- The grade a fleet car asks for, in a job the garage lists; garages without a job only check access
function QG.fleet.allowed(src, gz, e)
    if e.grade <= 0 or not gz.job then return true end
    local player = fw.getPlayer(src)
    return utils.fleetGrade(gz.job, player and player.job) >= e.grade
end

--- Room for one more of this entry: its limit counts the cars out for the whole garage, this player's own one aside (taking another brings it back)
---@param e FleetEntry
function QG.fleet.hasRoom(src, garage, e)
    if e.limit <= 0 then return true end
    local count = 0
    for s, car in pairs(out) do
        if s ~= src and car.garage == garage and car.model == e.model and DoesEntityExist(car.entity) then count += 1 end
    end
    return count < e.limit
end

local LETTERS <const> = 'ABCDEFGHJKLMNPQRSTUVWXYZ'

local function letter()
    local i = math.random(1, #LETTERS)
    return LETTERS:sub(i, i)
end

local function plateTaken(plate)
    for _, car in pairs(out) do
        if car.plate == plate and DoesEntityExist(car.entity) then return true end
    end
    return MySQL.scalar.await('SELECT 1 FROM player_vehicles WHERE plate = ?', { plate }) ~= nil
        or MySQL.scalar.await('SELECT 1 FROM mri_qgarage_fleet WHERE plate = ?', { plate }) ~= nil
end

--- Numbered plate: the start and the lowest number no car out has (POL001, POL002...)
local function numberedPlate(prefix)
    for n = 1, 999 do
        local plate = ('%s%03d'):format(prefix, n)
        if not plateTaken(plate) then return plate end
    end
end

--- Plate of a fleet car, known before the car exists so the key comes first
---@return string
function QG.fleet.plate(gz)
    local prefix, numbered = utils.fleetPlateOf(gz)
    if numbered then
        local plate = numberedPlate(prefix)
        if plate then return plate end
    end
    local plate
    for _ = 1, 5 do
        if prefix ~= '' then
            local digits = 8 - #prefix
            plate = prefix .. ('%0' .. digits .. 'd'):format(math.random(0, 10 ^ digits - 1))
        else
            plate = ('%02d%s%s%s%03d'):format(math.random(0, 99), letter(), letter(), letter(), math.random(0, 999))
        end
        if not plateTaken(plate) then return plate end
    end
    return plate
end

--- Temporary key of a fleet car; mri_Qcarkeys checks it the moment the player sits
function QG.fleet.giveKeys(src, plate)
    if carkeys() then
        exports.mri_Qcarkeys:GiveTempKeys(src, plate)
    else
        TriggerClientEvent('vehiclekeys:client:SetOwner', src, plate)
    end
end

--- Takes back the car this player has out, with its keys
function QG.fleet.recall(src)
    local car = out[src]
    out[src] = nil
    if not car then return end
    if DoesEntityExist(car.entity) and Entity(car.entity).state.mriFleet then exports.qbx_core:DeleteVehicle(car.entity) end
    if carkeys() then pcall(exports.mri_Qcarkeys.RemoveTempKeys, exports.mri_Qcarkeys, src, car.plate) end
end

--- A fleet car just spawned for this player (key already given): mark it as fleet and as theirs
---@param unit integer? row of an owned fleet
function QG.fleet.handOut(src, entity, garage, plate, model, unit)
    Entity(entity).state:set('mriFleet', garage, true)
    -- on the car too: a resource restart forgets who had it, the car still knows which one it is
    if unit then Entity(entity).state:set('mriFleetUnit', unit, false) end
    out[src] = { entity = entity, plate = plate, garage = garage, model = model, unit = unit }
end

--- The owned fleet car this player still has in the world
function QG.fleet.unitOutBy(src)
    local car = out[src]
    return car and car.unit and DoesEntityExist(car.entity) and car or nil
end

local function saveUnit(id, plate, condition)
    local mods = type(condition.mods) == 'table' and condition.mods or {}
    mods.plate = plate
    MySQL.update.await('UPDATE mri_qgarage_fleet SET mods = ?, deformation = ?, fuel = ?, engine = ?, body = ? WHERE id = ?', {
        json.encode(mods),
        json.encode(type(condition.deformation) == 'table' and condition.deformation or {}),
        math.floor(tonumber(condition.fuel) or 100),
        math.floor(tonumber(condition.engine) or 1000),
        math.floor(tonumber(condition.body) or 1000),
        id,
    })
end

--- Stored back in the garage: whoever had it out no longer holds it; a car of an owned fleet keeps how it came back
---@param condition table? mods, deformation, fuel, engine and body from the client
function QG.fleet.returned(entity, condition)
    local unit = Entity(entity).state.mriFleetUnit
    if unit and type(condition) == 'table' then saveUnit(unit, utils.getPlate(entity), condition) end
    for src, car in pairs(out) do
        if car.entity == entity then
            out[src] = nil
            if carkeys() then pcall(exports.mri_Qcarkeys.RemoveTempKeys, exports.mri_Qcarkeys, src, car.plate) end
        end
    end
end

local function listed(rule, name)
    if type(rule) == 'table' then return name ~= nil and rule[name] ~= nil end
    return rule == name
end

--- A car of an owned fleet is out: handed out and still there, or its plate on the street (a restart forgets who had it)
local function unitOut(row, street)
    for _, car in pairs(out) do
        if car.unit == row.id and DoesEntityExist(car.entity) then return true end
    end
    return street[row.plate] == true
end

--- Rows of an owned fleet follow the panel: a car missing is created with the garage's plate, one too many goes
--- (free cars first, the newest first), and a car stored with another plate start takes the garage's
---@param label string
function QG.fleet.sync(label)
    local gz = GarageZone[label]
    if not utils.fleetOwned(gz) then return end
    local rows = MySQL.query.await('SELECT id, model, plate, citizenid FROM mri_qgarage_fleet WHERE garage = ? ORDER BY id', { label }) or {}
    local street = Vehicles.platesOnStreet()
    local want, have, gone = {}, {}, {}
    for _, e in ipairs(utils.fleetOf(gz.vehicles)) do want[e.model] = e.units end
    for _, r in ipairs(rows) do
        have[r.model] = have[r.model] or {}
        table.insert(have[r.model], r)
    end

    for model, list in pairs(have) do
        local extra = #list - (want[model] or 0)
        table.sort(list, function(a, b)
            if (a.citizenid == nil) ~= (b.citizenid == nil) then return a.citizenid == nil end
            return a.id > b.id
        end)
        for _, r in ipairs(list) do
            if extra <= 0 then break end
            if not unitOut(r, street) then
                MySQL.update.await('DELETE FROM mri_qgarage_fleet WHERE id = ?', { r.id })
                gone[r.id] = true
                extra -= 1
            end
        end
    end

    local prefix = utils.fleetPlateOf(gz)
    if prefix ~= '' then
        for _, r in ipairs(rows) do
            if not gone[r.id] and r.plate:sub(1, #prefix) ~= prefix and not unitOut(r, street) then
                MySQL.update.await('UPDATE mri_qgarage_fleet SET plate = ? WHERE id = ?', { QG.fleet.plate(gz), r.id })
            end
        end
    end

    for model, n in pairs(want) do
        local count = 0
        for _, r in ipairs(have[model] or {}) do
            if not gone[r.id] then count += 1 end
        end
        for _ = count + 1, n do
            MySQL.insert.await('INSERT INTO mri_qgarage_fleet (garage, model, plate) VALUES (?, ?, ?)', { label, model, QG.fleet.plate(gz) })
        end
    end
end

--- A garage renamed (label) or deleted (nil): its owned fleet goes with it
function QG.fleet.moved(oldLabel, label)
    if label then
        MySQL.update.await('UPDATE mri_qgarage_fleet SET garage = ? WHERE garage = ?', { label, oldLabel })
    else
        MySQL.update.await('DELETE FROM mri_qgarage_fleet WHERE garage = ?', { oldLabel })
    end
end

local function fullName(charinfo, fallback)
    if type(charinfo) ~= 'table' then return fallback end
    local name = ('%s %s'):format(charinfo.firstname or '', charinfo.lastname or ''):match('^%s*(.-)%s*$')
    return name ~= '' and name or fallback
end

local function decoded(v)
    local ok, t = pcall(json.decode, v or 'null')
    return ok and type(t) == 'table' and t or nil
end

--- Who holds the given cars, only while still in the garage's job (online from qbx, offline from the players table)
---@return table<string, {name: string}>
local function ownersOf(rows, gz)
    local owners, offline, seen = {}, {}, {}
    local function keep(cid, job, charinfo)
        if not gz.job or (type(job) == 'table' and listed(gz.job, job.name)) then owners[cid] = { name = fullName(charinfo, cid) } end
    end
    for _, r in ipairs(rows) do
        local cid = r.citizenid
        if cid and not seen[cid] then
            seen[cid] = true
            local p = fw.getPlayerByIdentifier(cid)
            if p then keep(cid, p.job, p.charinfo) else offline[#offline + 1] = cid end
        end
    end
    if #offline > 0 then
        for _, row in ipairs(MySQL.query.await('SELECT citizenid, job, charinfo FROM players WHERE citizenid IN (?)', { offline }) or {}) do
            keep(row.citizenid, decoded(row.job), decoded(row.charinfo))
        end
    end
    return owners
end

--- Cars of an owned fleet this player sees: the grade reaches them, or the car was given to them
---@return table[]
function QG.fleet.units(src, label)
    local gz = GarageZone[label]
    local me = fw.getIdentifier(src)
    if not utils.fleetOwned(gz) or not me then return {} end
    local rows = MySQL.query.await('SELECT id, model, plate, mods, deformation, fuel, engine, body, citizenid FROM mri_qgarage_fleet WHERE garage = ? ORDER BY model, plate', { label }) or {}
    local owners = ownersOf(rows, gz)
    local street = Vehicles.platesOnStreet()
    local list = {}
    for _, r in ipairs(rows) do
        if r.citizenid and not owners[r.citizenid] then
            -- left the job: the car goes back to everyone
            MySQL.update.await('UPDATE mri_qgarage_fleet SET citizenid = NULL WHERE id = ?', { r.id })
            r.citizenid = nil
        end
        local e = QG.fleet.entry(gz, r.model)
        local mine = r.citizenid == me
        if e and (mine or QG.fleet.allowed(src, gz, e)) then
            list[#list + 1] = {
                unit = r.id,
                model = r.model,
                plate = r.plate,
                mods = decoded(r.mods),
                deformation = decoded(r.deformation),
                fuel = r.fuel,
                engine = r.engine,
                body = r.body,
                out = unitOut(r, street),
                owner = r.citizenid and owners[r.citizenid].name or nil,
                mine = mine,
            }
        end
    end
    return list
end

--- Car of an owned fleet this player may take out now
---@return table? row
---@return FleetEntry|string? entry, or the error
function QG.fleet.unitFor(src, label, id)
    local gz = GarageZone[label]
    id = math.tointeger(tonumber(id))
    local r = id and MySQL.single.await('SELECT * FROM mri_qgarage_fleet WHERE id = ? AND garage = ?', { id, label })
    local e = r and QG.fleet.entry(gz, r.model)
    if not e then return nil, locale('garage.veh_data_invalid') end
    local me = fw.getIdentifier(src)
    if r.citizenid and r.citizenid ~= me then return nil, locale('fleet.unit_given') end
    if r.citizenid ~= me and not QG.fleet.allowed(src, gz, e) then return nil, locale('garage.veh_data_invalid') end
    if unitOut(r, Vehicles.platesOnStreet()) then return nil, locale('garage.already_out') end
    return r, e
end

--- Props of a car of an owned fleet as it leaves: how it was stored (the panel's look the first time), with the
--- livery and extras the player picked where the garage lets them
---@return table props
---@return boolean fresh never stored yet, so the panel's performance level still applies
function QG.fleet.unitProps(gz, r, e, look)
    local saved = decoded(r.mods)
    local props = saved or utils.fleetProps(e.look)
    if gz.fleetLook and look then
        for k, v in pairs(utils.fleetProps(utils.fleetLookMerge(nil, look))) do props[k] = v end
    end
    props.plate = r.plate
    props.engineHealth = (tonumber(r.engine) or 1000) + 0.0
    props.bodyHealth = (tonumber(r.body) or 1000) + 0.0
    props.fuelLevel = (tonumber(r.fuel) or 100) + 0.0
    return props, saved == nil
end

--- Boss of a job the garage lists: gives the job's cars to members
function QG.fleet.isBoss(src, gz)
    local p = fw.getPlayer(src)
    return p and p.job and p.job.isboss == true and gz and gz.job and listed(gz.job, p.job.name) or false
end

--- Members of the garage's job online, the ones a boss can give a car to
---@return {citizenid: string, name: string, grade: string?}[]
function QG.fleet.members(label)
    local gz = GarageZone[label]
    local list = {}
    if not gz or not gz.job then return list end
    for _, id in ipairs(GetPlayers()) do
        local p = fw.getPlayer(tonumber(id))
        if p and p.job and listed(gz.job, p.job.name) then
            list[#list + 1] = { citizenid = p.citizenid, name = fullName(p.charinfo, p.citizenid), grade = type(p.job.grade) == 'table' and p.job.grade.name or nil }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

--- A boss gives a car of the owned fleet to a member online, or back to everyone (no citizenid)
---@return boolean ok
---@return string? error
function QG.fleet.assign(src, label, id, citizenid)
    local gz = GarageZone[label]
    if not utils.fleetOwned(gz) or not QG.fleet.isBoss(src, gz) then return false, locale('fleet.not_boss') end
    id = math.tointeger(tonumber(id))
    if not id then return false end
    local member
    if citizenid ~= nil then
        for _, m in ipairs(QG.fleet.members(label)) do
            if m.citizenid == citizenid then member = m break end
        end
        if not member then return false, locale('fleet.not_member') end
    end
    local plate = MySQL.scalar.await('SELECT plate FROM mri_qgarage_fleet WHERE id = ? AND garage = ?', { id, label })
    if not plate then return false end
    MySQL.update.await('UPDATE mri_qgarage_fleet SET citizenid = ? WHERE id = ?', { citizenid, id })
    QG.log('garage', member and 'fleet_give' or 'fleet_take_back', src, { { 'garage', label }, { 'plate', plate }, { 'target', member and member.name or '-' } })
    return true
end

--- Job account in the bank: Renewed-Banking's contract on Qbox (ps-banking answers by that name too),
--- qb-banking or the old qb-management on QBCore. Every boss menu moves the job's money through these.
local BANKS <const> = {
    {
        name = 'Renewed-Banking',
        balance = function(b, account) return b:getAccountMoney(account) end,
        remove = function(b, account, amount, note) return b:removeAccountMoney(account, amount, note) end,
    },
    {
        name = 'qb-banking',
        balance = function(b, account) return b:GetAccountBalance(account) end,
        remove = function(b, account, amount, note) return b:RemoveMoney(account, amount, note) end,
    },
    {
        name = 'qb-management',
        balance = function(b, account) return b:GetAccount(account) end,
        remove = function(b, account, amount) return b:RemoveMoney(account, amount) end,
    },
}

local function bank()
    for _, b in ipairs(BANKS) do
        if GetResourceState(b.name) == 'started' then return b end
    end
end

--- Money in the job's account, nil with no known bank running
---@return number?
function QG.fleet.funds(job)
    local b = bank()
    if not b or type(job) ~= 'string' then return end
    local ok, balance = pcall(b.balance, exports[b.name], job:lower())
    return ok and math.floor(tonumber(balance) or 0) or 0
end

local function charge(job, amount, note)
    local b = bank()
    if not b then return false end
    local ok, done = pcall(b.remove, exports[b.name], job:lower(), amount, note)
    if not ok then lib.print.error(('fleet purchase: %s refused %s for %s: %s'):format(b.name, amount, job, done)) end
    return ok and done ~= false
end

--- Price of a new car: the server's vehicle list
---@return integer?
local function unitPrice(model)
    local price = math.floor(tonumber(fw.getSharedVehicle(model).price) or 0)
    return price > 0 and price or nil
end

--- What a boss can buy for an owned fleet: the garage's models with their price, and the job's balance
---@return {balance: number, job: string, models: {model: string, price: integer, units: integer}[]}?
function QG.fleet.shop(src, label)
    local gz = GarageZone[label]
    if not utils.fleetOwned(gz) or not QG.fleet.isBoss(src, gz) then return end
    local p = fw.getPlayer(src)
    local balance = QG.fleet.funds(p.job.name)
    if not balance then return end
    local models = {}
    for _, e in ipairs(utils.fleetOf(gz.vehicles)) do
        local price = unitPrice(e.model)
        if price and e.units < FLEET_UNITS_MAX then models[#models + 1] = { model = e.model, price = price, units = e.units } end
    end
    return { balance = balance, job = p.job.label or p.job.name, models = models }
end

--- A boss buys one more car of a model of the fleet with the job's money
---@return boolean ok
---@return string? message
local buying = {}

function QG.fleet.buy(src, label, model)
    if buying[label] then return false, locale('garage.wait_spawning') end
    buying[label] = true
    local ok, msg = QG.fleet.buyNow(src, label, model)
    buying[label] = nil
    return ok, msg
end

function QG.fleet.buyNow(src, label, model)
    local gz = GarageZone[label]
    if not utils.fleetOwned(gz) or not QG.fleet.isBoss(src, gz) then return false, locale('fleet.not_boss') end
    local e = type(model) == 'string' and QG.fleet.entry(gz, model)
    local price = e and unitPrice(e.model)
    if not price then return false, locale('garage.veh_data_invalid') end
    if e.units >= FLEET_UNITS_MAX then return false, locale('fleet.buy_full') end
    local job = fw.getPlayer(src).job.name
    if (QG.fleet.funds(job) or 0) < price then return false, locale('fleet.buy_no_funds') end
    local shared = fw.getSharedVehicle(model)
    local name = shared.brand and shared.name and ('%s %s'):format(shared.brand, shared.name) or shared.name or model
    if not charge(job, price, locale('fleet.buy_note', name)) then return false, locale('fleet.buy_no_funds') end

    local copy = lib.table.deepclone(gz)
    copy.vehicles = utils.fleetOf(copy.vehicles)
    for _, v in ipairs(copy.vehicles) do
        if v.model == model then v.units = e.units + 1 end
    end
    storage.SaveGarage(label, copy)
    QG.fleet.sync(label)
    QG.log('economy', 'fleet_buy', src, { { 'garage', label }, { 'name', model }, { 'price', price } })
    return true, locale('fleet.bought')
end

CreateThread(function()
    while not QG.dbReady do Wait(100) end
    for label in pairs(GarageZone) do QG.fleet.sync(label) end
end)

AddEventHandler('playerDropped', function()
    QG.fleet.recall(source)
end)
