--- Instanced interior engine (server) — one private routing bucket per player.
--- Adapted from Lunar Garage (server/interiors.lua), wired to our fw bridge.
--- The bucket isolates the player so each garage interior is private, with no
--- ambient NPCs/traffic. Display vehicles are spawned client-side (local), so
--- nothing here needs to touch the world entity pool.

local interiorData = Interiors -- defaults + runtime JSON overrides (modules/core/data.lua)

--- source -> bucketId while inside an interior
local inside = {}

local ENTER_DISTANCE <const> = 60.0

--- Is the player standing at this garage (close to any point of its zone)?
local function isNearGarage(source, gdata)
    local points = gdata.zones and gdata.zones.points
    if type(points) ~= 'table' then return false end
    local pos = GetEntityCoords(GetPlayerPed(source))
    for _, p in pairs(points) do
        if #(pos - vec3(p.x, p.y, p.z)) <= ENTER_DISTANCE then return true end
    end
    return false
end

--- Enter: move the player into their private bucket.
lib.callback.register('mri_Qgarage:interior:enter', function(source, garage)
    -- disabled ("em breve"): only the admin preview gets in
    if (not Config.Interior or not Config.Interior.enable) and garage ~= '__preview__' then return false end

    local citizenid = fw.getIdentifier(source)
    if not citizenid or type(garage) ~= 'string' then return false end

    -- a private bucket hides the player from everyone: only the owner, at the garage, or an admin testing
    if garage == '__preview__' then
        if not isGarageAdmin(source) then return false end
    else
        local gdata = GarageZone[garage]
        if not gdata or not isNearGarage(source, gdata) then return false end
        local owned = MySQL.scalar.await('SELECT 1 FROM mri_garage_interiors WHERE citizenid = ? AND garage_label = ? LIMIT 1', { citizenid, garage })
        if not owned then return false end
    end

    -- the private bucket is the player's own source: unique while connected, nothing to collide with
    local bucketId = source
    inside[source] = bucketId

    SetPlayerRoutingBucket(source, bucketId)
    SetRoutingBucketPopulationEnabled(bucketId, false)

    return true
end)

--- Phase 2 — ownership & purchase (per-garage).

--- The interior keys assigned to a garage (list, with legacy single fallback).
local function garageInteriorKeys(gdata)
    return (type(gdata.interiors) == 'table' and gdata.interiors) or {}
end

--- Which interior (if any) the player owns for this garage. Returns the key.
lib.callback.register('mri_Qgarage:interior:owns', function(source, garage)
    local citizenid = fw.getIdentifier(source)
    if not citizenid or not garage then return false end
    local key = MySQL.scalar.await(
        'SELECT interior_key FROM mri_garage_interiors WHERE citizenid = ? AND garage_label = ? LIMIT 1',
        { citizenid, garage }
    )
    return key or false
end)

--- Buy a specific interior for this garage. Price is server-authoritative and the
--- interior must be one the garage actually offers.
local interiorBuyLock = {}
local function doInteriorBuy(source, garage, interiorKey)
    local citizenid = fw.getIdentifier(source)
    if not citizenid then return false, locale('garage.interior_buy_invalid_player') end

    local gdata = GarageZone[garage]
    if not gdata then return false, locale('garage.interior_buy_invalid_garage') end

    -- The requested interior must be offered by this garage.
    local offered = false
    for _, k in ipairs(garageInteriorKeys(gdata)) do
        if k == interiorKey then offered = true break end
    end
    if not offered then return false, locale('garage.interior_buy_not_offered') end

    local template = interiorData[interiorKey]
    if not template or not template.buyable then return false, locale('garage.interior_buy_not_for_sale') end

    local price = tonumber(template.price) or 0
    if price <= 0 then return false, locale('garage.interior_buy_bad_price') end

    -- One showroom per garage per player.
    local existing = MySQL.scalar.await(
        'SELECT id FROM mri_garage_interiors WHERE citizenid = ? AND garage_label = ?',
        { citizenid, garage }
    )
    if existing then return false, locale('garage.interior_buy_owned') end

    -- Charge from bank (server-authoritative — never trust a client price).
    if not fw.removeMoney(source, 'bank', price) then
        return false, locale('garage.interior_buy_no_bank')
    end

    MySQL.insert.await(
        'INSERT INTO mri_garage_interiors (citizenid, garage_label, interior_key, tier, price_paid) VALUES (?, ?, ?, ?, ?)',
        { citizenid, garage, interiorKey, template.tier or 'basic', price }
    )
    return true
end

lib.callback.register('mri_Qgarage:interior:buy', function(source, garage, interiorKey)
    if not Config.Interior or not Config.Interior.enable then return false, locale('garage.interior_soon') end
    -- Per-player lock: a double-click must not charge twice before the row exists.
    if interiorBuyLock[source] then return false, locale('garage.interior_buy_busy') end
    interiorBuyLock[source] = true
    local ok, a, b = pcall(doInteriorBuy, source, garage, interiorKey)
    interiorBuyLock[source] = nil
    if not ok then return false, locale('garage.interior_buy_error') end
    return a, b
end)

--- data/interiors.json is the single source of truth for the interior catalog.
--- On boot the server normalizes it (plain {x,y,z,w} tables) and rewrites it only if that changed something, so
--- hand edits and in-game admin edits both persist in one place.

--- Convert vecs to plain tables so json.encode round-trips cleanly.
local function plainVec(v)
    local tv = type(v)
    if tv == 'vector4' then return { x = v.x, y = v.y, z = v.z, w = v.w } end
    if tv == 'vector3' then return { x = v.x, y = v.y, z = v.z } end
    return v -- already a plain table
end

local interiorOverrides = {}

--- Same data regardless of key order (json.encode does not keep it)
local function sameData(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) == 'number' then return math.abs(a - b) < 1e-6 end
    if type(a) ~= 'table' then return a == b end
    for k, v in pairs(a) do
        if not sameData(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function seedInteriorsJson()
    -- Guard: if the catalog failed to load (empty), do NOT rewrite interiors.json
    -- with {} — a transient parse error would otherwise wipe the whole catalog.
    if not next(Interiors) then
        lib.print.error('Interiors vazio — não sobrescrevendo data/interiors.json (verifique a sintaxe do JSON).')
        return
    end
    local snapshot = {}
    for key, tpl in pairs(Interiors) do
        local out = {}
        for f, val in pairs(tpl) do
            if f == 'insideSpawn' or f == 'customizationMenu' then
                out[f] = plainVec(val)
            elseif f == 'Vehicles' and type(val) == 'table' then
                local spots = {}
                for k2, entry in pairs(val) do
                    if type(entry) == 'table' and entry.x == nil then
                        local row = {}
                        for i, s in ipairs(entry) do row[i] = plainVec(s) end
                        spots[k2] = row
                    else
                        spots[k2] = plainVec(entry)
                    end
                end
                out[f] = spots
            else
                out[f] = val
            end
        end
        snapshot[key] = out
    end
    interiorOverrides = snapshot
    -- rewrite only when normalizing changed something: a plain reorder showed up as a modified file on every boot
    local raw = LoadResourceFile(GetCurrentResourceName(), 'data/interiors.json')
    local ok, current = pcall(json.decode, raw or '')
    if ok and type(current) == 'table' and sameData(current, snapshot) then return end
    SaveResourceFile(GetCurrentResourceName(), 'data/interiors.json', json.encode(snapshot, { indent = true }), -1)
end
seedInteriorsJson()

--- Admin: edit an interior (price/tier/buyable/ipl/insideSpawn/exitSpawn). Persists it to
--- data/interiors.json, applies it in memory and syncs everyone.
lib.callback.register('mri_Qgarage:cb_server:saveInterior', function(source, payload)
    if not isGarageAdmin(source) then return false, locale('garage.no_admin_permission') end
    if type(payload) ~= 'table' or type(payload.key) ~= 'string' or not Interiors[payload.key] then return false, locale('garage.interior_not_found') end

    local key = payload.key
    local ov = interiorOverrides[key] or {}

    if payload.price ~= nil then ov.price = math.floor(tonumber(payload.price) or 0) end
    if payload.tier ~= nil then ov.tier = tostring(payload.tier) end
    if payload.buyable ~= nil then ov.buyable = payload.buyable == true end
    if payload.ipl ~= nil then ov.ipl = (payload.ipl ~= '' and payload.ipl) or nil end
    if type(payload.insideSpawn) == 'table' then
        ov.insideSpawn = {
            x = tonumber(payload.insideSpawn.x) or 0.0,
            y = tonumber(payload.insideSpawn.y) or 0.0,
            z = tonumber(payload.insideSpawn.z) or 0.0,
            w = tonumber(payload.insideSpawn.w) or 0.0,
        }
    end
    if type(payload.exitSpawn) == 'table' then
        ov.exitSpawn = {
            x = tonumber(payload.exitSpawn.x) or 0.0,
            y = tonumber(payload.exitSpawn.y) or 0.0,
            z = tonumber(payload.exitSpawn.z) or 0.0,
            w = tonumber(payload.exitSpawn.w) or 0.0,
        }
    end

    interiorOverrides[key] = ov
    SaveResourceFile(GetCurrentResourceName(), 'data/interiors.json', json.encode(interiorOverrides, { indent = true }), -1)

    -- Apply on top of defaults in memory + broadcast to everyone.
    Interiors[key] = Interiors[key] or {}
    for f, val in pairs(ov) do Interiors[key][f] = val end
    TriggerClientEvent('mri_Qgarage:client:syncInteriors', -1, key, ov)
    return true
end)

--- Admin: delete an interior from the catalog. Persists to interiors.json and
--- removes it everywhere. (Garages still referencing it just skip it; ownership
--- rows are left as-is.)
lib.callback.register('mri_Qgarage:cb_server:deleteInterior', function(source, key)
    if not isGarageAdmin(source) then return false, locale('garage.no_admin_permission') end
    if type(key) ~= 'string' or not Interiors[key] then return false, locale('garage.interior_not_found') end

    Interiors[key] = nil
    interiorOverrides[key] = nil
    SaveResourceFile(GetCurrentResourceName(), 'data/interiors.json', json.encode(interiorOverrides, { indent = true }), -1)
    TriggerClientEvent('mri_Qgarage:client:syncInteriors', -1, key, false)
    return true
end)

--- Reset the player back to the default world bucket.
local function releaseBucket(source)
    if inside[source] then
        SetPlayerRoutingBucket(source, 0)
        inside[source] = nil
    end
end

RegisterNetEvent('mri_Qgarage:interior:exit', function()
    releaseBucket(source)
end)

--- Safety: never leave a dropped player stuck in a bucket.
AddEventHandler('playerDropped', function()
    releaseBucket(source)
end)

--- Safety: on resource stop, release everyone still inside.
AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for src in pairs(inside) do
        SetPlayerRoutingBucket(src, 0)
    end
end)
