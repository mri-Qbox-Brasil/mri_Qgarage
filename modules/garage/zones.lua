QG.zones = {}

local CreatedZone = {}
local ped = nil
local stui = false

--- Job & Gang Checking
---@param key string
---@param val table
---@return boolean
function QG.zones.authorize(key, val)
    if not val.impound then
        if val.gang then if not utils.GangCheck({garage = key, gang = val.gang}) then return false end end
        if val.job then if not utils.JobCheck({garage = key, job = val.job}) then return false end end
    end

    return true
end

function QG.zones.refresh ()
    if not GarageZone or type(GarageZone) ~= "table" then return end

    QG.blips.refresh(GarageZone)
    QG.markers.refresh(GarageZone)
    if next(CreatedZone) then
        for k, v in pairs(CreatedZone) do
            v:remove()
        end
    end

    for k, v in pairs(GarageZone) do
        local zoneOptions = {
            points = v.zones.points,
            thickness = v.zones.thickness,
        }

        local args = {
            garage = k,
            impound = v.impound,
            shared = v.shared,
            type = v.type,
            spawnpoint = v.spawnPoint,
            vehicles = v.vehicles,
            ignoreDist = true
        }

        if type(v.interaction) == "table" then
            
            function zoneOptions:inside()
                if not stui then
                    local dl = cache.vehicle and ('[E] - %s'):format(k) or k
                    utils.drawtext('show', dl, 'warehouse')
                    stui = true
                end
                if IsControlJustPressed(0, 38) and cache.vehicle then
                    if not QG.zones.authorize(k, v) then return end
                    exports.mri_Qgarage:storeVehicle(args)
                end
            end

            function zoneOptions:onEnter()
                if not QG.zones.authorize(k, v) then return end
                local model = v.interaction.model
                local pc = v.interaction.coords
                if ped then DeleteEntity(ped) ped = nil end
                ped = utils.createTargetPed(model, pc, {
                    {
                        name = "open_garage",
                        label = locale('garage.open_garage'),
                        icon = "fas fa-warehouse",
                        action = function ()
                            args.ignoreDist = true
                            exports.mri_Qgarage:openMenu(args)
                        end,
                        distance = 1.5
                    }
                })
                QG.zones.currentNpc = ped -- expose the (local) garage NPC for the valet
            end

            function zoneOptions:onExit()
                stui = false
                utils.drawtext('hide')
                local id = Config.Target == "ox" and "open_garage" or "Open Garage"
                utils.removeTargetPed(ped, id)
                QG.zones.currentNpc = nil
            end
        elseif v.interaction == "keypressed" then
            function zoneOptions:inside()
                if IsControlJustPressed(0, 38) then

                    if not QG.zones.authorize(k, v) then
                        return
                    end

                    if cache.vehicle then
                        return exports.mri_Qgarage:storeVehicle(args)
                    end

                    exports.mri_Qgarage:openMenu(args)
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

lib.onCache('vehicle', function(value)
    stui = false
end)

--- Send one garage to the server (the whole table is 60+ KB), nil data deletes it
---@param label string
---@param oldLabel string? previous label when renaming
function QG.zones.save ( label, oldLabel )
    TriggerServerEvent("mri_Qgarage:server:saveGarage", label, GarageZone[label], oldLabel)
end