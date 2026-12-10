# lua/

Lua helpers that the NixOS modules run. Grouped by feature so related scripts
sit together. Every file starts with a header comment saying what it does and
why; [`../modules`](../modules) shows what calls what.

| Directory | What it holds | Called from |
|---|---|---|
| [`bigpicture/steam/`](bigpicture/steam/) | Writes `shortcuts.vdf` (one Steam tile per ROM), scans ROM folders, local sidecar art, the VDF codec and SteamGridDB art. | `modules/bigpicture/steam-shortcuts.nix`, `modules/bigpicture/steam-art-fit.nix` |
| [`bigpicture/pokemon/`](bigpicture/pokemon/) | Pokémon save index (`pokemon.json`) with one reader per generation. | the optional Pokémon indexer |
| [`controllers/`](controllers/) | Bluetooth trust, wake, reconnect (`autoconnect` / `chase`) and one-shot pairing. | `modules/controllers/`, `modules/console/controller-wake.nix` |
| [`steam/`](steam/) | Steam launch guard, window guard and Steam Input watchdog. | `modules/console/` |
| [`emulation/`](emulation/) | Per-emulator settings applier, Cemu graphic packs, and the game mod manager (`game-mods*`). | `modules/emulation/` |

## How ROM tiles are found

There is no separate frontend or metadata format: `bigpicture/steam/rom-list.lua`
walks each platform folder for ROM files and pairs them with conventional
sidecar art (`Game.png`, `Game-boxFront.png`, `Game-background.png`, or the same
under `.metadata/covers/`). SteamGridDB fills in anything missing.

## Why the grouping matters

Modules reference a script as `../../lua/<group>/<name>.lua`. Scripts that load
a sibling with `dofile(...)` resolve it relative to their own file, so
dependents must stay in the same directory — moving one on its own breaks it.
