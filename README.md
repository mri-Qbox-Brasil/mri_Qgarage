# mri_Qgarage

Garage system for **Qbox** (QBCore compatible through `qbx_core`), part of the MRI Qbox suite:
a showroom garage screen with the car in 3D, a take out and store scene, a police impound and an
in-game admin panel.

## Features

- **Garage types:** public, house, job and gang, shared, impound, boat and aircraft.
- **Garage screen:** the camera glides to your car in a showroom shot, with brand, plate, condition,
  performance class and the trunk and glovebox contents. Cars are a strip at the bottom; transfer,
  swap garage, rename, copy key and pay the impound happen without leaving the screen.
- **Take out and store as a scene:** the character walks into the car and drives off, or places it
  with a ghost; storing switches the car off, steps out and locks it with the key fob.
- **Police impound** with fines, release date and payment by the owner.
- **Admin panel:** `/admingarage`, or a tab inside `mri_Qadmin`. Create and edit garages, zones,
  blips, markers, jobs and gangs, slots and service vehicles, without restarting.
- **Instanced interiors** (walk-in showrooms in a private routing bucket). Shipped as "coming soon",
  see [Interiors](#interiors).
- Imports garages and custom names from **rhd_garage** on its own.
- Follows the suite theme (`mri:color`, `/uiconfig`, liquid glass). EN and PT-BR.

## Requirements

- [qbx_core](https://github.com/Qbox-project/qbx_core) and `qbx_vehicles` (the `player_vehicles` table)
- [ox_lib](https://github.com/overextended/ox_lib/releases) and [oxmysql](https://github.com/overextended/oxmysql/releases)
- Optional: `mri_Qadmin` (panel tab), `mri_Qcarkeys` (keys and the key fob), `mri_Qbox` (performance
  class, the same one the customs shop shows, and drawing garage zones in the panel through its
  `DrawZone` export), `rpemotes-reborn` (tablet emote while browsing),
  `ox_inventory` (trunk and glovebox on the screen)

## Installation

With the MRI installer it is installed and kept up to date for you; `data/garages.json`,
`data/interiors.json` and `data/vehiclesname.json` are kept on updates.

By hand:

1. Put `mri_Qgarage` in your resources and `ensure` it after the requirements.
2. Nothing to import: on start it creates what it needs (`police_impound`, `mri_garage_interiors`,
   the `vehicle_name` and `deformation` columns and the plate indexes). The `sql/` folder is only a
   reference for servers without `qbx_vehicles`.
3. Review `config.lua` and create your garages with `/admingarage`.

### Coming from rhd_garage

Nothing to do by hand. On the first start it looks for `rhd_garage` in `resources` (still
installed) or in `backup_disabledscripts` (where the MRI installer moves it, newest copy wins) and
brings over its garages and the custom vehicle names. A garage with the same name takes the
rhd version, since player cars are stored under those names; then the resource restarts once so
players get the full list. Player cars and the police impound need nothing: both scripts use the
same tables. It runs once per server (resource KVP `migrate:rhd_garage`).

## Configuration

Main options in `config.lua`:

| Option | What |
|---|---|
| `Target`, `RadialMenu` | `ox` or `qb` |
| `FuelScript` | `ox_fuel`, `LegacyFuel`, `ps-fuel` or `cdn-fuel` |
| `TakeoutMode` | `walk` (the character walks into the car) or `ghost` (the player places it) |
| `SpawnInVehicle` | put the player in the car on take out (ghost mode) |
| `VehiclesInAllGarages` | every car shows in every garage |
| `DisableVehicleCamera` | no camera on the garage screen and on storing |
| `TransferVehicle`, `SwapGarage`, `ChangeVehName`, `GiveKeys` | on/off and price of each action |
| `ImpoundPrice` | impound fee per vehicle class, when the car has no stored price |
| `UsePoliceImpound`, `PoliceImpound` | police impound: allowed jobs, lots, `maxFine` |
| `UseJobVechileShop`, `JobVehicleShop` | job vehicle shop (NPC, models, price per rank) |
| `Interior` | interiors on/off and the key used inside |

Scene timings live in `data/scene.json` and the UI sounds in `data/sounds.json`
(see [Tuning the scene](#tuning-the-scene)).

## Admin panel

Open it with `/admingarage` (ace `command.admingarage`, given to `group.admin`) or through the
Garages tab of `mri_Qadmin` (permission `mri_Qgarage.admin`).

- **New garage:** name, vehicle types, impound or shared, how it opens (radial, key or NPC), slots
  and interior. The zone is drawn in the world: aim and left click to drop points, scroll for the
  height, Backspace undoes, Enter finishes, Esc cancels.
- **Edit a garage:** rename, move the zone, teleport, blip, marker, jobs and gangs with the
  minimum grade, slots (place, list, teleport to each, delete), service vehicles and interiors.
- Every edit is checked and saved by the server, which answers before the panel shows it as saved:
  a duplicate name, a zone with fewer than 3 points or a missing permission comes back as an error
  and nothing changes. World tools (zone, NPC, slots, points) hide the panel and bring it back when
  finished or cancelled.

## Interiors

Walk-in showrooms in a private routing bucket (the player's own source), several per garage, 17
built in (auto shops, warehouses, offices, arena, bunker, clubhouses and more). IPL interiors need
their DLC through `sv_enforceGameBuild`; the underground "void" ones always work.

They ship switched off (`Config.Interior.enable = false`, "coming soon"): players go to the normal
garage screen and cannot buy, garages that require an interior open for everyone and the valet
stays home. Admins still edit and test interiors in the panel, which shows the notice. Set it to
`true` to release them.

## Garage screen

- The camera leaves the gameplay camera and glides to the car while it fades in; closing glides
  back. The car spot and the camera side are picked together to keep the player out of the shot;
  when no angle allows it, the player is hidden for this client only, mid glide. Other players see
  the character with a tablet.
- Brand, model, plate, status, condition and performance sit over the scene on the left; the cars
  are a strip at the bottom that slides so the chosen one stays in the middle, with the command bar
  under it. Garage markers and the interaction text hide while the screen is open.
- Transfer, swap garage, rename, copy key and pay impound ask for their input in a sheet on the
  right; transfer gives the car away, so it asks to hold Enter.
- Keys: left/right (or A/D) switch cars, Q/E filters, `/` search, I trunk and glovebox, Enter main
  action (take out, pay impound, GPS), T/K/R/G transfer, copy key, rename, swap garage, Esc closes
  the innermost layer.
- **Take out, `walk` mode:** the screen closes, the character walks into the car under the
  showroom camera, and the server creates the real car on that spot with the player at the wheel.
- **Take out, `ghost` mode:** a ghost of the car follows the aim (up to 15 m), green on a free spot
  and red when something is in the way. Scroll or left/right rotate, E, Enter or left click place it,
  X, Backspace or right click cancel.
- **Storing:** the camera goes to the driver side, the player switches the car off, steps out,
  walks a few steps and locks it with the key fob; the car fades and the server removes it.
- At night (fading in from 18h to 20h and out from 5h to 7h) the preview car gets showroom lights
  and its headlights on, for this client only.
- Each garage can show a marker at the zone center (car, arrow, chevron, cylinder or ring; color and
  size), drawn within 30 m and only for players allowed in that garage.

### Tuning the scene

`data/scene.json`:

| Key | Default | What |
|---|---|---|
| `camGlideIn` / `camGlideOut` | 1300 / 900 ms | camera from the gameplay camera to the car and back |
| `carReveal` | 900 ms | first car fading in during the glide |
| `carFadeIn` / `carFadeOut` | 300 / 400 ms | switching cars and closing |
| `uiEnterDelay` / `uiFadeIn` / `uiFadeOut` | 1000 / 450 / 250 ms | panels entering after the camera settles, and leaving |
| `previewDistance` | 6 m | how far from the player the car stands |
| `showroomLights` / `lightIntensity` | true / 1 | night lights on the car, and their strength |
| `swapFadeDelay` / `swapFade` | 250 / 700 ms | walk-in take out: the preview fades over the real car |
| `storeScene` / `storeGlideIn` / `storeFade` | true / 1100 / 700 ms | storing as a scene (`false` stores at once) |

`data/sounds.json` sets a native GTA frontend sound per moment (`open`, `close`, `navigate`, `tab`,
`select`, `back`, `confirm`, `success`, `error`), each `{ name, set }`; `enabled: false` mutes them.

## Theme

The screen follows the MRI suite through `@mriqbox/ui-kit`; nothing about the theme is set in the
resource.

| What | Source |
|---|---|
| Accent color | convar `mri:color` |
| Background color | convar `mri:backgroundColor` |
| Theme (dark, glass, liquid), opacity, font, radius, status colors | ox_lib `/uiconfig` |

All of them update live. With the `liquid` theme the game shows blurred behind the trunk drawer,
the action sheets and the car strip (a WebGL frame of the game, the FiveM browser cannot blur it with
CSS); the other themes use a dark tint so the screen stays readable over a bright scene.

## How it works

- **The server decides.** Owner, model, mods and state come from the database; the client only
  picks the spot. Prices come from the config. The police fine is charged by the server (the owner
  only picks cash or bank); impounding reads owner and car from the database and caps the fine at
  `PoliceImpound.maxFine`; the job shop charges, picks the plate and registers the car before
  creating it. Car details, location and garage lists are only answered to the owner or to who may
  use that garage.
- **Take out is confirmed.** The car is marked as out at once, so nobody takes it twice, and the
  client confirms when it receives it. Without that in 15 s, or if the player leaves, the server
  removes the car and puts it back; the impound fee is charged only on the confirm.
- **Custom names** live in `player_vehicles.vehicle_name`. Older versions kept them in
  `data/vehiclesname.json`; the first start moves them to the database (KVP `migrate:vehiclesname`).
- **Garages** live in `data/garages.json` and interiors in `data/interiors.json`, written by the
  server when the panel saves and synced to everyone.

## Development

Feature first: each domain lives in `modules/<feature>/` with `client.lua` and `server.lua` side by
side, and the parts call each other through `QG.*` (the exports are for other resources).

```
config.lua      configuration
data/           garages, interiors, scene, sounds, NPC models
modules/
  core/         data, utils (shared), db, storage (server)
  lib/          cam, deformation, ghost, veh_cache (require)
  bridge/       framework, houses, radial menu
  garage/       zones, blips, markers, preview, spawn, menu, store, actions
  admin/        panel, zone drawer, NPC and slot placers
  interior/ impound/ jobshop/ vehicles/ migrate/ theme/
web/            garage screen and admin panel (React, Vite)
```

Run the screen in the browser with `pnpm dev` inside `web/`: a painted street from
`web/src/lib/devBackdrop.ts` stands in for the game, and `?bg=day` uses `web/dev-bg/day.png` (a
crop of a real shot, kept out of git). `pnpm build` writes `web/build`.

## License

GPL-3.0, see [LICENSE](LICENSE).
