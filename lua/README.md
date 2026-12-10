# lua/

Lua helpers that the modules run. Each script is installed by the module that
needs it (paths are referenced as `../../lua/<name>.lua`); the modules in
[`../modules`](../modules) are the best place to see what calls what. Every file
starts with a header comment saying what it does and why.

Files are named by the feature they belong to, so a prefix groups them:

## Big Picture TUI and its data

| File | Role |
|---|---|
| `bigpicture-tui.lua` | Entry point of the Big Picture TUI. |
| `bigpicture-tui-render.lua` | Drawing. |
| `bigpicture-tui-data.lua` | Reading the scrapers' caches and Steam data. |
| `bigpicture-tui-launch.lua` | Picking the emulator/client for a game and launching it. |
| `bigpicture-pegasus-scrape.lua` | Scrapes ROM metadata, box art and video. |
| `bigpicture-steam-shortcuts*.lua` | Writes `shortcuts.vdf`, one Steam tile per ROM, and picks its art. |
| `bigpicture-steam-art-fit.lua` | Steam-sized artwork for the scraped ROMs. |

## Pokémon index and bank (inside Big Picture)

`bigpicture-pokemon-index.lua` builds `pokemon.json` for the TUI; the
`-index-gen*` / `-index-util` / `-index-meta` files are the per-generation save
readers and their helpers. `bigpicture-pokemon-bank.lua` is the safe storage bank,
with `-bank-gen1` / `-bank-gen3` / `-bank-util` alongside it.
`pokemon-tui-term.lua` holds the terminal primitives shared with the setup's own
copy (kept identical on purpose, see `modules/gaming-host.nix`).

## Controllers

`bt-controller-trust.lua`, `bt-controller-wake.lua`,
`bt-gamepad-autoconnect.lua` and `bt-gamepad-chase.lua` trust known pads, let a
pad wake the PC, and pull paired pads back onto the host. `pair-controller.lua`
is the one-shot pairing helper.

## Steam and emulator glue

`steam-launch-guard.lua` and `steam-window-guard.lua` keep Steam windows
recoverable. `emulation-settings.lua` merges declared settings into each
emulator's config, `cemu-graphicpacks.lua` enables the declared Cemu packs,
`game-mods*.lua` download and install mods, and `pegasus-theme.lua` points
Pegasus at the selected theme.
