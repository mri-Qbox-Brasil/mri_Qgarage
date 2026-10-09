--- Garage feature entry (client). Requires the NUI sub-modules (each registers
--- its own callbacks when required) and exposes the public exports. The world
--- bootstrap (zones/blips) loads as its own client scripts — see fxmanifest.
---
--- preview  — showroom preview vehicle + preview/stats/close NUI (owns state)
--- spawn    — spawn a stored car + take-out / pay-impound NUI
--- menu     — build the vehicle list + open NUI + i18n + name sync
--- store    — store a car (valet or on the spot)
--- actions  — transfer / swap / rename / copy-key / locate NUI

require 'modules.garage.preview'
require 'modules.garage.spawn'
local Menu = require 'modules.garage.menu'
local Store = require 'modules.garage.store'
require 'modules.garage.actions'

QG.garage = { open = Menu.openMenu, store = Store.storeVeh }

--- exports
exports('openMenu', Menu.openMenu)
exports('storeVehicle', Store.storeVeh)
