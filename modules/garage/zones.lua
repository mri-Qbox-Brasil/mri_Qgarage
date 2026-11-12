QG.zones = {}

local CreatedZone = {}
local CreatedPoint = {} ---@type table<string, CPoint> NPC spawn range per garage
local NPC_DISTANCE = 60.0 -- far enough to see the NPC before reaching the zone
local zonePeds = {} ---@type table<string, number> garage NPC per zone
local textShown = {} ---@type table<string, boolean> interaction text per zone

--- Job & Gang Checking
---@param key string
---@param val table
---@return boolean
function QG.zones.authorize(key, val)
    if not val.impound then
        if type(val.owners) == 'table' and not val.owners[fw.player.citizenid] then return false end
        -- jobs and gangs are one list: any listed group opens the garage
        if (val.job or val.gang)
            and not (val.job and utils.JobCheck({garage = key, job = val.job}))
            and not (val.gang and utils.GangCheck({garage = key, gang = val.gang})) then
            return false
        end
    end

    return true
end

local function targetId()
    return Config.Target == "ox" and "open_garage" or "Open Garage"
end

function QG.zones.refresh ()
    if not GarageZone or type(GarageZone) ~= "table" then return end

    QG.blips.refresh(GarageZone)
    QG.markers.refresh(GarageZone)
    for _, zone in pairs(CreatedZone) do zone:remove() end
    for _, point in pairs(CreatedPoint) do point:remove() end
    -- removing a zone or point skips its onExit, so the NPCs go here
    for _, ped in pairs(zonePeds) do utils.removeTargetPed(ped, targetId()) end
    CreatedZone, CreatedPoint, zonePeds, textShown = {}, {}, {}, {}
    QG.zones.currentNpc = nil

    for k, v in pairs(GarageZone) do
        -- ox_lib reads points[i].xy on non-planar zones, so json tables must become vec3
        local points = {}
        for i, point in ipairs(v.zones.points) do points[i] = vec3(point.x, point.y, point.z) end
        local zoneOptions = {
            points = points,
            thickness = v.zones.thickness,
        }

        local args = {
            garage = k,
            impound = v.impound,
            shared = v.shared,
            type = v.type,
            spawnpoint = v.spawnPoint,
            vehicles = v.vehicles,
            job = v.job,
            ignoreDist = true
        }

        if type(v.interaction) == "table" then
            
            function zoneOptions:inside()
                if not textShown[k] then
                    local dl = cache.vehicle and ('[E] - %s'):format(k) or k
                    utils.drawtext('show', dl, 'warehouse')
                    textShown[k] = true
                end
                if IsControlJustPressed(0, 38) and cache.vehicle then
                    if not QG.zones.authorize(k, v) then return end
                    QG.garage.store(args)
                end
            end

            function zoneOptions:onEnter()
                if zonePeds[k] then QG.zones.currentNpc = zonePeds[k] end -- the (local) garage NPC the valet walks from
            end

            function zoneOptions:onExit()
                textShown[k] = nil
                utils.drawtext('hide')
                if QG.zones.currentNpc == zonePeds[k] then QG.zones.currentNpc = nil end
            end

            local pc = v.interaction.coords
            local point = lib.points.new({ coords = vec3(pc.x, pc.y, pc.z), distance = NPC_DISTANCE })
            CreatedPoint[k] = point

            function point:onEnter()
                if not QG.zones.authorize(k, v) then return end
                if zonePeds[k] then utils.removeTargetPed(zonePeds[k], targetId()) end
                local ped = utils.createTargetPed(v.interaction.model, pc, {
                    {
                        name = "open_garage",
                        label = locale('garage.open_garage'),
                        icon = "fas fa-warehouse",
                        action = function ()
                            args.ignoreDist = true
                            QG.garage.open(args)
                        end,
                        distance = 1.5
                    }
                })
                -- a refresh during the model load already replaced this point
                if CreatedPoint[k] ~= point then return utils.removeTargetPed(ped, targetId()) end
                zonePeds[k] = ped
                if CreatedZone[k] and CreatedZone[k].insideZone then QG.zones.currentNpc = ped end
            end

            function point:onExit()
                if QG.zones.currentNpc == zonePeds[k] then QG.zones.currentNpc = nil end
                if zonePeds[k] then utils.removeTargetPed(zonePeds[k], targetId()) end
                zonePeds[k] = nil
            end
        elseif v.interaction == "keypressed" then
            function zoneOptions:inside()
                if IsControlJustPressed(0, 38) then

                    if not QG.zones.authorize(k, v) then
                        return
                    end

                    if cache.vehicle then
                        return QG.garage.store(args)
                    end

                    QG.garage.open(args)
                end
            end

            function zoneOptions:onEnter()
                if not QG.zones.authorize(k, v) then return end
                local dl = ('[E] - %s'):format(k)
                utils.drawtext('show', dl, 'warehouse')
            end

            function zoneOptions:onExit()
                utils.drawtext('hide')
            end
        elseif v.interaction == "radial" then
            function zoneOptions:onEnter()
                if not QG.zones.authorize(k, v) then return end
                utils.drawtext('show', k:upper(), 'warehouse')

                radFunc.create({
                    id = "open_garage",
                    label = v.impound and locale('garage.access_impound') or locale("garage.open"),
                    icon = "warehouse",
                    event = "mri_Qgarage:radial:open",
                    args = args
                })

                if not v.impound then
                    radFunc.create({
                        id = "store_veh",
                        label = locale("garage.store"),
                        icon = "parking",
                        event = "mri_Qgarage:radial:store",
                        args = args
                    })
                end
            end

            function zoneOptions:onExit()
                utils.drawtext('hide')

                radFunc.remove("open_garage")
                radFunc.remove("store_veh")
            end
        end
        CreatedZone[k] = lib.zones.poly(zoneOptions)
    end
end

-- getting in or out changes the text ([E] only in a vehicle)
lib.onCache('vehicle', function()
    textShown = {}
end)

--- Save one garage through the server (admin only), nil data deletes it. The local copy and
--- the zones change only after the server accepted it, so the panel never shows an unsaved edit
---@param label string
---@param data GarageData?
---@param opts {create: boolean?, oldLabel: string?}?
---@return boolean ok
---@return string? err
function QG.zones.save(label, data, opts)
    local ok, err = lib.callback.await('mri_Qgarage:cb_server:saveGarage', false, label, data, opts)
    if not ok then return false, err end
    if opts and opts.oldLabel then GarageZone[opts.oldLabel] = nil end
    GarageZone[label] = data
    QG.zones.refresh()
    return true
end

--- Another admin saved a garage
RegisterNetEvent('mri_Qgarage:client:syncGarage', function(label, data, oldLabel)
    if oldLabel then GarageZone[oldLabel] = nil end
    GarageZone[label] = data
    QG.zones.refresh()
end)

CreateThread(function()
    -- set by the player-loaded event, or by the bridge when the resource restarts mid-session
    while not fw.playerLoaded do Wait(500) end
    local data = lib.callback.await('mri_Qgarage:cb_server:getGarageData', false)
    if type(data) == 'table' then
        if type(data.garages) == 'table' then QG.replaceData(GarageZone, QG.normalizeGarages(data.garages)) end
        if type(data.interiors) == 'table' then QG.replaceData(Interiors, data.interiors) end
    end
    QG.zones.refresh()
end)
