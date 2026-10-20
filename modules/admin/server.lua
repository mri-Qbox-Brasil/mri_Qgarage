--- Registers the garage admin UI as a plugin/tab inside the mri_Qadmin panel.
--- Pattern mirrored from mri_Qspawn (server/main.lua): soft dependency, guarded
--- by GetResourceState + pcall, retried on both start orders. If mri_Qadmin is
--- absent the garage admin still works standalone via /admingarage.

local function registerPlugin()
    if GetResourceState('mri_Qadmin') ~= 'started' then return end

    local ok, result = pcall(function()
        return exports['mri_Qadmin']:RegisterPlugin({
            id            = 'garage',
            label         = 'Garagens',
            icon          = 'car', -- lucide-react
            resource      = 'mri_Qgarage',
            htmlPath      = 'web/build/index.html', -- must match ui_page / files{}
            requiredPerms = { 'mri_Qgarage.admin', 'command' },
            permDefs = {
                { id = 'mri_Qgarage.admin', label = 'Administrador', desc = 'Acesso total ao painel de garagens' },
            },
            description = 'Gerenciar garagens, spawns, interiores, jobs/gangs e blips',
        })
    end)

    if not ok or result == false then
        print(('[mri_Qgarage] Falha ao registrar plugin no mri_Qadmin: %s'):format(tostring(result)))
    end
end

-- 1) Boot: wait up to 10s for mri_Qadmin to be started, then register.
CreateThread(function()
    local deadline = GetGameTimer() + 10000
    while GetResourceState('mri_Qadmin') ~= 'started' and GetGameTimer() < deadline do
        Wait(200)
    end
    registerPlugin()
end)

-- Sinal oficial do Qadmin: emitido sempre que o registry dele fica pronto.
-- Complementa o onResourceStart abaixo, que depende do timing do start; este
-- dispara quando o registry esta de fato aceitando plugins. RegisterPlugin e
-- idempotente por `id`, entao os dois caminhos juntos sao seguros.
AddEventHandler('mri_Qadmin:server:pluginsReady', registerPlugin)

-- 2) If mri_Qadmin (re)starts later, re-register once its exports are bound.
AddEventHandler('onResourceStart', function(resource)
    if resource == 'mri_Qadmin' then
        Wait(500)
        registerPlugin()
    end
end)

--- Opener for the garage admin panel (was server/command.lua). Also available as
--- a plugin tab inside mri_Qadmin (registerPlugin above).
lib.addCommand('admingarage', {
    help = 'Abrir o painel administrativo de garagens',
    restricted = 'group.admin'
}, function(source)
    TriggerClientEvent("mri_Qgarage:client:garagelist", source)
end)

--- Online players for the garage owner picker in the panel
lib.callback.register('mri_Qgarage:cb_server:onlinePlayers', function(source)
    if not isGarageAdmin(source) then return {} end
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local citizenid = fw.getIdentifier(src)
        if citizenid then
            list[#list + 1] = { citizenid = citizenid, name = fw.getName(src), source = src }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end)
