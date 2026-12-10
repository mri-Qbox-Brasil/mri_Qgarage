# mri_Qgarage

Garage system for **Qbox** (QBCore compatible through `qbx_core`), part of the MRI Qbox suite:
a showroom garage screen with the car in 3D, a take out and store scene, a police impound and an
in-game admin panel.

## Features

- **Garage types:** public, house, job and gang, shared, impound, boat and aircraft.
- **Garage screen:** the camera glides to your car in a showroom shot, with brand, plate, condition,
  performance class, mileage and the trunk and glovebox contents. Cars are a strip at the bottom;
  transfer, swap garage, rename, copy key, sell and pay the impound happen without leaving the screen.
- **Take out and store as a scene:** the character walks into the car and drives off, or places it
  with a ghost; storing switches the car off, steps out (the passengers too) and locks it with the
  key fob.
- **Street parking:** park the car anywhere from the radial; it stays there through restarts until
  someone drives it. See [Street parking](#street-parking).
- **Job fleet:** service cars per grade with livery, extras and colors set on the car in game,
  plates in sequence, performance level and a limit out at once; or cars owned by the job that keep
  their tuning and damage, which the boss gives to members. See [Job fleet](#job-fleet).
- **Discord logs** by category (store and take out, money, impound, admin, parking).
- **Police impound** with fines, release date and payment by the owner.
- **Admin panel:** `/admingarage`, or a tab inside `mri_Qadmin`. Create and edit garages, zones
  (polygon or circle), blips, markers, jobs and gangs, owners, slots and service vehicles, and the
  server options in the Ajustes tab, without restarting.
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
`data/interiors.json`, `data/vehiclesname.json` and `data/settings.json` are kept on updates.
The garage and interior lists that ship are `data/garages.default.json` and
`data/interiors.default.json`: on the first start the server copies them to `data/garages.json` and
`data/interiors.json`, which only the panel writes and which stay out of git.
`data/settings.json` is written by the Ajustes tab and holds the Discord webhooks: it is never sent
to players and stays out of git.

By hand:

1. Put `mri_Qgarage` in your resources and `ensure` it after the requirements.
2. Nothing to import: on start it creates what it needs (`police_impound`, `mri_garage_interiors`,
   `mri_qgarage_parked`, the `vehicle_name` and `deformation` columns and the plate indexes). The `sql/` folder is only a
   reference for servers without `qbx_vehicles`.
3. Open `/admingarage`: create the garages and set the options in the Ajustes tab.

### Coming from rhd_garage

Nothing to do by hand. On the first start it looks for `rhd_garage` in `resources` (still
installed) or in `backup_disabledscripts` (where the MRI installer moves it, newest copy wins) and
brings over its garages and the custom vehicle names. A garage with the same name takes the
rhd version, since player cars are stored under those names; then the resource restarts once so
players get the full list. Player cars and the police impound need nothing: both scripts use the
same tables. It runs once per server (resource KVP `migrate:rhd_garage`).

## Configuration

Every option is edited in game, in the **Ajustes** tab of the admin panel, and applies at once on
the server and for every player, without a restart. `config.lua` only holds the first values, used
while `data/settings.json` does not have that option yet, so a server that edited it keeps them.

Target (`ox_target` or `qb-target`), radial menu and fuel script are detected from what the
server runs.

Scene timings live in `data/scene.json` and the UI sounds in `data/sounds.json`
(see [Tuning the scene](#tuning-the-scene)).

## Admin panel

Open it with `/admingarage` (ace `command.admingarage`, given to `group.admin`) or through the
Garages tab of `mri_Qadmin` (permission `mri_Qgarage.admin`).

- **New garage:** name, vehicle types, impound or shared, how it opens (radial, key or NPC), slots
  and interior. The zone is drawn in the world, as a polygon (aim and left click to drop points,
  scroll for the height, Backspace undoes, Enter finishes, Esc cancels) or as a circle (click the
  centre, scroll for the radius, Enter finishes).
- **Edit a garage:** rename, move the zone, teleport, blip, marker, jobs and gangs with the
  minimum grade, owners, slots (place, list, teleport to each, delete), service vehicles and
  interiors. **Owners** are picked from the online players: with anyone listed, only they use the
  garage and see its blip.
- **Ajustes tab** (server options, saved in `data/settings.json`):
  - general: how the car comes out (getting into the preview car or placing it), starting inside
    the car, every car in every garage, the camera scene;
  - garage actions: transfer, move to another garage, rename and key copy, each on or off with a
    ready-made price, plus the key on take out and the temporary key;
  - depot fee: one price for every vehicle, or per vehicle type;
  - car left out on a restart: back to its last garage with no fee (default), or to the depot paying the fee. A car parked on the street stays where it is;
  - police impound: on or off, highest fine, jobs with the minimum grade, lots drawn in the world
    with name and blip, go there;
  - interiors: open to players or not, and how long the entry scene takes;
  - storing with passengers: they step out with the driver, or storing is refused while another
    player is inside;
  - selling at the garage: off by default, the garage pays a chosen percentage of the vehicle price
    in the shared vehicle list (financed cars cannot be sold);
  - street parking: on or off, cars per player, no parking inside garage zones, no-parking zones
    drawn in the world;
  - Discord logs: a main webhook and, per category, on or off and an optional own webhook, with a
    test button.
- Every edit is checked and saved by the server, which answers before the panel shows it as saved:
  a duplicate name, a zone with fewer than 3 points or a missing permission comes back as an error
  and nothing changes. World tools (zone, NPC, slots, points) hide the panel and bring it back when
  finished or cancelled.

### Job fleet

A job garage lists service cars (Fleet tab). Each player takes one at a time: taking another brings
the last one back, and storing it returns it to the fleet.

The plate is set once for the whole garage: a start of up to 4 letters, then random digits or the
lowest free number in sequence (`POL001`, `POL002`...), shared by every car of the fleet. A number is
free again when its car is stored or gone. Left empty, the start comes from the job: its short name
(`LSPD`, `EMS`), the initials of a longer one (`Real Estate` is `RE`) or its first 3 letters (`Taxi` is `TAX`).

Each car of the list opens to:

- **Minimum grade** in the garage's job.
- **Look:** "Set up in game" puts the car in front of you. Arrows change the livery and pick an extra,
  Space turns it on or off, Q/E change the primary color and Shift+Q/E the secondary, the wheel turns
  the car, Enter saves. Only what the model has shows up. Every car of that entry comes out like that.
- **Performance:** stock, half or fully tuned (engine, brakes, transmission, suspension, armor and
  turbo at the top or the middle of what the model has).
- **Out at the same time:** no limit or a total for the whole job (1, 2, 3, 5, 10).

"Players pick livery and extras" (per garage) adds a Look panel (key L) to the garage screen: the
player changes the livery and extras on the preview car, starting from the look set by the admin;
the colors stay the job's. The server applies the look, the plate and the key when it creates the car.

**Fleet type** (per garage):

- **Lent** (default): a fresh car with the look above comes out each time; what is changed on it is
  gone when it is stored.
- **Owned by the job:** each car is a row of `mri_qgarage_fleet` with its own plate. "How many the job
  owns" (per model, 1 to 20) creates or removes the cars, free ones first. Storing keeps the tuning,
  livery, fuel and damage, so a car tuned at the mechanic comes back tuned. The look and performance of
  the panel only apply to a car that never left. A car lost on the street goes back with what it had
  when last stored. A player takes one car at a time and stores it before taking another.
- **Giving a car:** the job's boss (`isboss`) presses G on a car of the garage screen and picks a
  member online, or the job (everyone). Only that member sees it as theirs and takes it out; the rest
  see "With <name>". Leaving the job gives the car back to everyone.
- **Buying a car:** the boss presses C, picks a model of the fleet and holds Enter. The price is the
  server vehicle list, paid from the job account in the bank: Renewed-Banking on Qbox (ps-banking
  answers by that name too), qb-banking or qb-management on QBCore. No bank running, no button: the
  admin sets how many in the panel.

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
- **Garage with spots:** the car is shown on the first free spot that fits its type (a boat on a
  boat spot) and comes out there in both modes, with no ghost to place. When every spot of that type
  is taken, the car is shown on the first one (the car parked there is hidden for that player while the
  screen is open) and the take out button reads "Spots taken": it never comes out elsewhere. Only a
  garage with no spot for that type uses the stage around the player.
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

## Street parking

While driving their own car, the player picks **Park here** on the radial. The server checks the
owner, the per-player limit, the distance to other parked cars, the no-parking zones and the garage
zones; then saves the condition, locks the car and keeps it in `mri_qgarage_parked`. After a
restart the car is created again when a player comes near it. Whoever takes the driver seat takes
it out of the parked state (the owner with the key, or a thief). While parked the car is out of
the garage: the garage screen shows it on the street with the GPS, and it cannot be taken out.

## Exports

Server:

```lua
exports.mri_Qgarage:IsVehicleOut(plate)                 -- boolean
exports.mri_Qgarage:IsVehicleImpounded(plate)           -- boolean
exports.mri_Qgarage:GetVehicleGarage(plate)             -- string?
exports.mri_Qgarage:ReturnVehicleToGarage(plate, garage?) -- boolean
exports.mri_Qgarage:IsPlateParked(plate)                -- boolean
exports.mri_Qgarage:GetParkedVehicles(citizenid)        -- {plate, model, coords}[]
```

Server events (`AddEventHandler`):

```lua
'mri_Qgarage:server:vehicleStored'    -- src, plate, garage
'mri_Qgarage:server:vehicleTakenOut'  -- src, plate, netId
'mri_Qgarage:server:vehicleImpounded' -- src, plate, fine, lot
```

Mileage reads `player_vehicles.drivingdistance` (meters), counted by the garage.

A car taken out carries it in `Entity(vehicle).state.mileage` (km): set on take out, live on the driver's
client and saved every minute. A car that did not come from a garage (dealership, admin) gets it once when someone
drives it; a car nobody owns has none. mri_Qhud reads it for the odometer, and mri_mechanic uses it instead of its
own count while the garage runs.

## How it works

- **The server decides.** Owner, model, mods and state come from the database; the client only
  picks the spot. Prices come from the config. The police fine is charged by the server (the owner
  only picks cash or bank); impounding reads owner and car from the database and caps the fine at
  `PoliceImpound.maxFine`. Car details, location and garage lists are only answered to the owner or to who may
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
config.lua      first values of the Ajustes options
data/           garages, interiors, scene, sounds, NPC models
modules/
  core/         data, utils (shared), db, storage (server)
  lib/          cam, deformation, ghost, veh_cache (require)
  bridge/       framework, houses, radial menu
  garage/       zones, blips, markers, preview, spawn, menu, store, actions
  admin/        panel, zone drawer, NPC and slot placers
  interior/ impound/ fleet/ vehicles/ migrate/ theme/
  settings/     server options (data/settings.json)
  logs/ mileage/ parking/ exports/
web/            garage screen and admin panel (React, Vite)
```

Run the screen in the browser with `pnpm dev` inside `web/`: a painted street from
`web/src/lib/devBackdrop.ts` stands in for the game, and `?bg=day` uses `web/dev-bg/day.png` (a
crop of a real shot, kept out of git). `pnpm build` writes `web/build`.

## License

GPL-3.0, see [LICENSE](LICENSE).
