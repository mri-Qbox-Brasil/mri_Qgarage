# mri_Qgarage

Garage system for **Qbox** (QBCore-compatible via `qbx_core`), part of the MRI Qbox
suite. A complete garage solution with a modern React admin panel, purchasable
instanced interiors, and a police impound system.

## Features

- **Garage types** — public, house, job & gang, shared, depot/impound, boat and aircraft
- **Instanced interiors (showrooms)** — walk-in garages rendered in a private routing
  bucket, with multiple purchasable interiors per garage (17 built-in: auto shops,
  warehouses, offices, arena, bunker, clubhouses and more)
  - Ships switched off (`Config.Interior.enable = false`, "em breve"): players walk past
    to the normal garage screen and can't buy, gated garages open for everyone and the
    valet stays home. Admins still edit and test interiors in the panel, which shows the
    "em breve" notice. Set it to `true` to release.
- **In-game admin panel** — `/admingarage` (also a plugin tab inside `mri_Qadmin`):
  create/edit/delete garages, assign blips, jobs/gangs, spawn points and interiors,
  plus a live interior editor (edit coordinates, price/tier, and **test interiors**
  in-game)
- **Runtime-editable data** — garages and interiors live in editable JSON, no restart
  needed to change them from the panel
- **Vehicle previews** — showroom camera with performance stats (speed, handling, ...)
- **Deformation save**, custom vehicle names, garage swap and vehicle transfer
- **Multiple interactions** — radial menu, target, or key press
- **Police impound** with fines
- Localized in **EN / PT-BR**

## Dependencies

- **[ox_lib](https://github.com/overextended/ox_lib/releases)**
- **[oxmysql](https://github.com/overextended/oxmysql/releases)**
- Optional: **[mri_Qadmin](https://github.com/mri-Qbox-Brasil)** — adds the garage
  admin as a panel tab (works standalone via `/admingarage` without it)

## Getting started

1. Import the SQL for your framework from the `sql/` folder.
2. Ensure the dependencies above are started before `mri_Qgarage`.
3. Set the correct `sv_enforceGameBuild` for the DLC interiors you want to use
   (IPL-based interiors need their DLC; the underground "void" interiors always work).
4. Configure `config.lua` and use `/admingarage` to create your garages.

## Project structure

Feature-first (like `qbx_core`): each domain lives in `modules/<feature>/` with its
`client.lua` / `server.lua` side by side.

```
config.lua                     top-level config
modules/
  core/     data · utils (shared) · db · storage (server)   cross-cutting
  lib/      cam · deformation · ghost · veh_cache            reusable libs (require)
  bridge/   framework / houses / radialmenu adapters
  garage/   client · server · zones · blips · preview · spawn · menu · store · actions
  interior/ client · server · valet
  impound/ · jobshop/ · vehicles/ · admin/
```

## Garage screen and take out

- Nothing cuts: the camera leaves from the gameplay camera and glides (with a crane arc) to the
  car while it materializes; closing glides back to the gameplay camera and the car dissolves.
  The car spot and the camera side are chosen together to keep the player out of frame; when no
  free angle allows it, the player is hidden for this client only, mid-glide. Other players see
  the character on a tablet (rpemotes-reborn `tablet2`, when started).
- The camera is a showroom shot framed by the car size, right of center and above the carousel,
  with a slow drift, a handheld sway and background blur; switching cars crossfades the car and
  glides the framing.
- No side panels: brand and model, plate, status, condition gauges and performance bars sit over
  the scene on the left; the cars are a strip at the bottom that slides so the chosen one sits
  at the centre (neighbours smaller and fading), with the command bar under it. Garage markers and the interaction text hide while the screen is open.
- Transfer, swap garage, rename, copy key and pay impound ask for their input inside the garage
  screen (a sheet on the right), never through ox_lib dialogs; the screen stays open and shows
  the result. Transfer gives the car away, so it confirms by holding Enter (or the button).
- Keys: ←/→ (or A/D) switch cars, Q/E filters, `/` search, I trunk and glovebox, Enter main
  action (take out, pay impound, GPS), T/K/R/G transfer, copy key, rename, swap garage, Esc closes
  the innermost layer (search, trunk, screen).
- Taking a car out has two modes (`Config.TakeoutMode` in `config.lua`). `walk` (default), all under
  the showroom camera: the screen closes, the character walks into the preview car (it is local, so
  nothing blocks the scene; warped in after 8 s), then the server creates the real car on that spot
  with the player warped in, the preview gives way to it and the camera glides back with the player
  at the wheel. The warp makes the requester the network owner at once, so the server never waits
  for an owner or for the props, the part that fails on a full server. Others see the character
  board an empty spot for those seconds. Paying the impound works the same way.
- `ghost`: taking a car out opens a ghost of it on the aim (up to 15 m): the car keeps its paint and the
  outline turns green on a free spot, red when a car, player, NPC, prop or wall is in the way.
  scroll (15°) or ←/→ rotate, E, Enter or left click places it, X, Backspace or right click cancels.
- At night (fading in from 18h to 20h, out from 5h to 7h) the preview car gets showroom lights
  (key, fill, rim and top, placed from the car size) and its headlights on. Local only.
- Storing (garages without a valet) is a scene: the camera glides to a driver-side 3/4 shot, the
  player switches the car off and steps out, walks a few steps away and locks it with the key fob
  (same prop, animation and lock sound as mri_Qcarkeys, double blink of the indicators), the car
  dissolves and only then the server removes it; the camera glides back. `storeScene: false` keeps
  the old instant store.
- Each garage can show a marker at its zone center (panel → garage → Marcador): car, arrow,
  chevron, ground cylinder or ground ring, color (empty follows `mri:color`) and size. It is
  drawn within 30 m and only for players allowed in that garage (job/gang).

Timings live in `data/scene.json`:

| Key | Default | What |
|---|---|---|
| `camGlideIn` / `camGlideOut` | 1300 / 900 ms | camera from the gameplay camera to the car and back |
| `carReveal` | 900 ms | first car materializing during the glide in |
| `carFadeIn` / `carFadeOut` | 300 / 400 ms | car swap and close |
| `uiEnterDelay` / `uiFadeIn` / `uiFadeOut` | 1000 / 450 / 250 ms | panels entering after the camera settles, and leaving |
| `previewDistance` | 6 m | how far from the player the preview car stands |
| `showroomLights` / `lightIntensity` | true / 1 | night lights on the preview car, and their strength |
| `swapFadeDelay` / `swapFade` | 250 / 700 ms | walk-in take out: the preview dissolves over the real car once the player is in it |
| `storeScene` / `storeGlideIn` / `storeFade` | true / 1100 / 700 ms | storing as a scene, the camera glide to the car and the car dissolving |

The screen arrives with the camera: the vignette darkens over `camGlideIn`, then header, car info,
counter, car tiles (centre first, outward) and command bar enter one after another, and the
condition rings and performance bars fill from zero.

UI sounds are native GTA frontend sounds, set per moment in `data/sounds.json` (`open`, `close`,
`navigate`, `tab`, `select`, `back`, `confirm`, `success`, `error`; each `{ name, set }`,
`enabled: false` mutes them). The ghost uses them too (rotate, place, blocked spot, cancel).

## Theme

The NUI follows the MRI suite theme through `@mriqbox/ui-kit` (tokens, fonts and the glass
theme come from its CSS and Tailwind preset). Nothing theme related is set in the resource.

| What | Source | Live update |
|---|---|---|
| Accent color | convar `mri:color` | `modules/theme/server.lua` (convar listener) |
| Background color | convar `mri:backgroundColor` | same |
| Theme (dark/glass), opacity, font, radius, status colors | ox_lib `/uiconfig` | `ox_lib:uiConfigChanged` |

Standalone (the player garage) asks the Lua for these (`getConfig`, `getUiConfig` in
`modules/theme/client.lua`); inside the mri_Qadmin plugin tab the host bridge sends them.
Both paths end in `web/src/lib/useSuiteTheme.ts`.

### Game blur behind the garage screen

The suite `liquid` theme (`/uiconfig`) is supported: `startSuiteGlass` from the ui-kit (called in
`web/src/main.tsx`) draws the game blurred behind every top `.mri-surface` while that theme is on:
the trunk drawer, the action sheets and the car tiles (the selected tile stays solid white). The
game frame is a WebGL canvas under the UI; CSS `backdrop-filter` is never used (the FiveM CEF only
blurs the page). Other themes get a fixed dark tint instead, so the screen stays readable over a
bright scene (`.garage-panel` and `.garage-tile` in `web/src/index.css`).

In the browser (`pnpm dev`) a painted street from `web/src/lib/devBackdrop.ts` stands in for the
game frame; `?bg=day` uses `web/dev-bg/day.png` (a crop of a real shot, kept out of git).

## Contributing

Suggestions, improvements and new features are welcome — open an issue or a pull request.
