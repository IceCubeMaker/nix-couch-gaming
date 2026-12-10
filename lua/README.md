# lua/

Lua helpers that the NixOS modules run. Grouped by feature so related scripts
sit together. Every file starts with a header comment saying what it does and
why; [`../modules`](../modules) shows what calls what.

| Directory | What it holds | Called from |
|---|---|---|
| [`bigpicture/tui/`](bigpicture/tui/) | Big Picture TUI entry point, drawing, cache data access, launch dispatch, and shared terminal primitives. | `modules/bigpicture/bigpicture.nix`, `modules/bigpicture/emulator-launch.nix` |
| [`bigpicture/steam/`](bigpicture/steam/) | Writes `shortcuts.vdf` (one Steam tile per ROM), the VDF codec, SteamGridDB art and art fitting. | `modules/bigpicture/steam-shortcuts.nix`, `modules/bigpicture/steam-art-fit.nix` |
| [`bigpicture/pokemon/`](bigpicture/pokemon/) | Pokémon save index (`pokemon.json`) with one reader per generation, and the safe storage bank. | the Pokémon section of the TUI |
| [`bigpicture/scrape/`](bigpicture/scrape/) | ROM metadata/box-art/video scraper and Pegasus theme selection. | `modules/bigpicture/pegasus-themes.nix` |
| [`controllers/`](controllers/) | Bluetooth trust, wake, reconnect (`autoconnect` / `chase`) and one-shot pairing. | `modules/controllers/`, `modules/console/controller-wake.nix` |
| [`steam/`](steam/) | Steam launch guard, window guard and Steam Input watchdog. | `modules/console/` |
| [`emulation/`](emulation/) | Per-emulator settings applier, Cemu graphic packs, and the game mod manager (`game-mods*`). | `modules/emulation/` |

## Why the grouping matters

Modules reference a script as `../../lua/<group>/<name>.lua`. Scripts that load
a sibling with `dofile(...)` resolve it relative to their own file, so
dependents must stay in the same directory — moving one on its own breaks it.
That is why the TUI, Steam-shortcut and Pokémon clusters are whole directories
rather than loose files.
