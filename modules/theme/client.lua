--- Suite theme for the standalone NUI (inside mri_Qadmin the host bridge sends it instead).

RegisterNUICallback('getConfig', function(_, cb)
    cb({ accentColor = GetConvar('mri:color', '#00E699'), backgroundColor = GetConvar('mri:backgroundColor', '') })
end)

RegisterNUICallback('getUiConfig', function(_, cb)
    if GetResourceState('ox_lib') ~= 'started' then return cb(false) end
    local ok, cfg = pcall(function() return exports.ox_lib:getUiConfig() end)
    cb(ok and type(cfg) == 'table' and cfg or false)
end)

RegisterNetEvent('mri_Qgarage:accentColorChanged', function(color)
    SendNUIMessage({ action = 'updateAccentColor', data = { accentColor = color } })
end)

RegisterNetEvent('mri_Qgarage:backgroundColorChanged', function(color)
    SendNUIMessage({ action = 'updateBackgroundColor', data = { backgroundColor = color or '' } })
end)

RegisterNetEvent('ox_lib:uiConfigChanged', function(cfg)
    if type(cfg) ~= 'table' then return end
    SendNUIMessage({ action = 'applyUiConfig', data = cfg })
end)
