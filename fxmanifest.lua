fx_version 'cerulean'
game 'gta5'
version '2.6.1'
author 'MRI Qbox Brasil'
description 'Garage system with purchasable instanced interiors for Qbox (QBCore-compatible via qbx_core)'

-- Arquitetura feature-first: cada feature vive em modules/<feature>/{client,server,shared}.lua,
-- carregada pelos globs abaixo. modules/core = cross-cutting (data/utils shared, db/storage server);
-- modules/lib = libs reusáveis puras (require). Não há mais client/ server/ shared/ na raiz.

shared_scripts {
    '@ox_lib/init.lua',
    '@qbx_core/modules/lib.lua',
    'config.lua',
    'modules/settings/apply.lua',
    'modules/core/data.lua',
    'modules/core/utils.lua',
    'modules/bridge/houses/*.lua',
    'modules/bridge/framework/*.lua'
}

client_scripts {
    'modules/bridge/radialmenu/*.lua',
    'modules/garage/zones.lua',
    'modules/garage/blips.lua',
    'modules/garage/markers.lua',
    'modules/**/client.lua'
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'modules/core/db.lua',
    'modules/core/storage.lua',
    'modules/**/server.lua'
}

files {
    'locales/*.json',
    'data/peds.json',
    'data/garages.json',
    'data/garages.default.json',
    'data/interiors.json',
    'data/interiors.default.json',
    'data/scene.json',
    'data/sounds.json',
    -- libs reusáveis (require) + ferramentas do criador (require, admin) + valet (require)
    'modules/lib/*.lua',
    'modules/admin/debugzone.lua',
    'modules/admin/circlezone.lua',
    'modules/admin/polyzone.lua',
    'modules/admin/spawnpoint.lua',
    'modules/admin/pedcreator.lua',
    'modules/fleet/look.lua',
    'modules/interior/valet.lua',
    -- sub-módulos NUI da garagem (require pelo garage/client.lua)
    'modules/garage/preview.lua',
    'modules/garage/spawn.lua',
    'modules/garage/menu.lua',
    'modules/garage/store.lua',
    'modules/garage/actions.lua',
    'web/build/index.html',
    'web/build/assets/*'
}

ui_page 'web/build/index.html'

ox_lib "locale"

dependencies {
    'ox_lib'
}

lua54 'yes'
