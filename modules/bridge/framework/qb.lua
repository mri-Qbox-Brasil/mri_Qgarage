if GetResourceState('qb-core') == "missing" then return end

QBCore = exports['qb-core']:GetCoreObject()
local isServer = IsDuplicityVersion()

fw = {
    player = {
        name = "Unkown Players",
        money = {
            cash = 0,
            bank = 0
        },
        job = {
            name = "none",
            grade = 0
        },
        gang = {
            name = "none",
            grade = 0
        }
    },
    qb = true,
    playerLoaded = false
}

-- the core object is a copy taken at start: vehicles registered at runtime (mri_Qbox) arrive by qbx_core's update event
local function applyVehicle(model, vehicle)
    if type(model) == 'string' and QBCore.Shared.Vehicles then QBCore.Shared.Vehicles[model] = vehicle or nil end
end

if isServer then
    AddEventHandler('qbx_core:server:onVehicleUpdate', applyVehicle)
else
    RegisterNetEvent('qbx_core:client:onVehicleUpdate', applyVehicle)
    -- qbx_core may still be fetching the runtime changes when the copy was taken
    CreateThread(function()
        if GetResourceState('qbx_core') ~= 'started' then return end
        for model, vehicle in pairs(lib.callback.await('qbx_core:server:getVehicleChanges', false) or {}) do
            applyVehicle(model, vehicle)
        end
    end)
end

--- Get Money
---@param type string
---@return integer
function fw.getMoney(type)
    return fw.player.money?[type] or 0
end

function fw.getGroupGrades(group)
    local grades = {}
    for k, v in pairs(group.grades) do
        grades[#grades + 1] = {
            value = k,
            label = string.format("%s - %s", k, v.name)
        }
    end
    return grades
end

function fw.getBaseGroups(named)
    local jobs = exports.qbx_core:GetJobs()
    local gangs = exports.qbx_core:GetGangs()
    local groups = {}
    for k, v in pairs(jobs) do
        if v.type then
            local data = {
                value = k,
                label = v.label,
                kind = 'job',
                grades = fw.getGroupGrades(v)
            }
            if named then
                groups[k] = data
            else
                groups[#groups + 1] = data
            end
        end
    end
    for k, v in pairs(gangs) do
        if not (k == "none") then
            local data = {
                value = k,
                label = v.label,
                kind = 'gang',
                grades = fw.getGroupGrades(v)
            }
            if named then
                groups[k] = data
            else
                groups[#groups + 1] = data
            end
        end
    end
    return groups
end


---@return string
function fw.getName()
    return fw.player.name
end

--- Get Vehicle Name
---@param model string
function fw.getVehicleName(model)
    local vm, vn = fw.getVehicleNameParts(model)
    return ("%s %s"):format(vm, vn)
end

--- Brand and model name apart, for screens that set them in different sizes
---@param model string
---@return string brand
---@return string name
function fw.getVehicleNameParts(model)
    local vd = QBCore.Shared.Vehicles[model]
    local vm = vd?.brand or GetLabelText(GetMakeNameFromVehicleModel(model))
    local vn = vd?.name or GetLabelText(GetDisplayNameFromVehicleModel(model))
    if vm == 'NULL' then vm = '' end
    if vn == 'NULL' then vn = GetDisplayNameFromVehicleModel(model) end
    return vm, vn
end

local function setPlayerData(PlayerData)
    local Charinfo = PlayerData.charinfo
    local Job = PlayerData.job
    local Gang = PlayerData.gang

    fw.player.citizenid = PlayerData.citizenid
    fw.player.name = Charinfo.firstname .. " " .. Charinfo.lastname
    fw.player.money = PlayerData.money

    fw.player.job = {
        name = Job.name,
        grade = Job.grade.level
    }
    fw.player.gang = {
        name = Gang.name,
        grade = Gang.grade.level
    }
end

if not isServer then
    RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
        setPlayerData(QBCore.Functions.GetPlayerData())
        fw.playerLoaded = true
    end)

    RegisterNetEvent('QBCore:Player:SetPlayerData', setPlayerData)
end

--- Resource (re)started mid-session: QBCore:Client:OnPlayerLoaded has already
--- fired for players in-game, so read the player data directly instead of
--- waiting for an event that won't come. (Replaces the old /loaded and
--- /reloadcache dev commands.)
if not isServer then
    AddEventHandler('onClientResourceStart', function(resource)
        if resource ~= GetCurrentResourceName() then return end

        local PlayerData = QBCore.Functions.GetPlayerData()
        if not PlayerData or not PlayerData.citizenid then return end -- fresh join: the event handles it

        local charinfo = PlayerData.charinfo or {}
        fw.player.citizenid = PlayerData.citizenid
        fw.player.name = ('%s %s'):format(charinfo.firstname or '', charinfo.lastname or '')
        fw.player.money = PlayerData.money

        if PlayerData.job then
            fw.player.job = { name = PlayerData.job.name, grade = PlayerData.job.grade.level }
        end
        if PlayerData.gang then
            fw.player.gang = { name = PlayerData.gang.name, grade = PlayerData.gang.grade.level }
        end

        fw.playerLoaded = true
    end)
end

if isServer then
    --- Get Player (straight from the core: a local cache went stale on job/money changes)
    ---@param src number
    ---@return table | boolean
    function fw.getPlayer(src)
        local p = QBCore.Functions.GetPlayer(tonumber(src))
        return p and p.PlayerData or false
    end

    --- Get Identifier
    ---@param src number
    ---@param withLicense boolean?
    ---@return string | boolean
    ---@return string | boolean
    function fw.getIdentifier(src, withLicense)
        local pData = fw.getPlayer(src)
        if not pData then return false, false end
        return pData.citizenid or false, withLicense and pData.license or false
    end

    --- Get Player By Identifier
    ---@param identifier string
    ---@return table | boolean
    function fw.getPlayerByIdentifier(identifier)
        local p = QBCore.Functions.GetPlayerByCitizenId(identifier)
        return p and p.PlayerData or false
    end

    --- Player Remove Money
    ---@param src number playerid
    ---@param type string cash | bank
    ---@param amount number amount of money
    ---@return boolean
    function fw.removeMoney(src, type, amount)
        local p = QBCore.Functions.GetPlayer(src)
        if not p then return false end
        return p.Functions.RemoveMoney(type, amount, '')
    end

    function fw.addMoney(src, type, amount, reason)
        local p = QBCore.Functions.GetPlayer(src)
        if not p then return false end
        return p.Functions.AddMoney(type, amount, reason or '')
    end

    --- Get Player Name
    ---@param src number
    ---@return string
    function fw.getName(src)
        local pData = fw.getPlayer(src)
        local charinfo = pData and pData.charinfo or {}
        return next(charinfo) and ("%s %s"):format(charinfo.firstname, charinfo.lastname) or "Unkown Players"
    end

    --- Get Shared Vehicle
    ---@param model string
    ---@return table
    function fw.getSharedVehicle(model)
        return QBCore.Shared.Vehicles[model] or {}
    end

    -- Vehicle DB access now lives in server/vehicles.lua (the Vehicles module).
end