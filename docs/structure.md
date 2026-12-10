# Repository structure

A quick map of what lives where. The public surface never changes when files
move: `flake.nix` still exports `nixosModules.default`, `.plain`,
`lib.settingsFile` and the example system, and every `gaming.*` option keeps its
name. Everything below is internal layout. To use the repo without flakes, see
[install without flakes](install-without-flakes.md).

```
.
├── flake.nix                flake outputs
├── default.nix              the module — also the non-flake entry point
├── lib.nix, overlay.nix     settingsFile helper and Decky packages without flakes
├── modules/                 NixOS options and configuration, by feature
│   ├── home.nix             dotfiles/activation via home-manager or plain NixOS
│   ├── presets.nix          the gaming.couchMode one-switch preset
│   ├── core/                shared facts (user, games dir, WM) + PRIME offload
│   ├── games/               games, launcher, Emulator Settings app
│   ├── stores/              Heroic / Epic / GOG tweaks
│   ├── voice/               in-game voice chat
│   ├── bigpicture/          ROM tiles in Steam, emulator dispatch, art, Decky Loader
│   ├── console/             optional console mode, Steam guards
│   ├── controllers/         drivers, udev, Bluetooth, Wii Remotes
│   ├── emulation/           platforms, per-emulator settings, mods, split screen
│   └── streaming/           Remote Play and Remote Play Together
├── lua/                     Lua helpers, grouped by feature
│   ├── bigpicture/
│   │   ├── steam/           shortcuts.vdf writer, ROM folder scan, art, VDF codec
│   │   └── pokemon/         Pokémon save index per generation (TUI data)
│   ├── controllers/         Bluetooth trust/wake/reconnect, pairing
│   ├── steam/               launch guard, window guard, input watchdog
│   └── emulation/           settings applier, graphic packs, mod manager
├── scripts/                 CLI helpers, grouped by feature
│   ├── steam/, controllers/, emulation/, split-screen/, streaming/, voice/
├── tools/                   packaged apps
│   ├── decky/               the three Decky plugins (bluetooth, couch-settings, voice-chat)
│   ├── game-launcher/, game-settings/, play-together/, split-screen/
├── packages/                package expressions and patches for upstream software
├── assets/                  static data (DS/3DS screen layouts)
├── examples/                complete systems evaluated by `nix flake check`
└── docs/                    this guide and the getting-started walkthrough
```

## Where do I change …?

| I want to … | Start here |
|---|---|
| add or rename a `gaming.*` option | `modules/core/interface.nix` (shared) or the matching `modules/<feature>/` module |
| add an emulator or a platform | `modules/emulation/platforms.nix` and `modules/emulation/<emulator>.nix` |
| change how ROMs become Steam tiles | `lua/bigpicture/steam/` and `modules/bigpicture/steam-shortcuts.nix` |
| change how a ROM tile launches an emulator | `modules/bigpicture/emulator-launch.nix` and `modules/bigpicture/bigpicture-retroarch.sh` |
| change Bluetooth / pad behaviour | `lua/controllers/`, `scripts/controllers/`, `modules/controllers/` |
| change emulator settings from the couch | `lua/emulation/`, `scripts/emulation/`, `tools/decky/couch-settings/` |
| add a command-line helper | the matching `scripts/<feature>/` directory |
| add a Decky plugin | `tools/decky/<name>/`, then register it in `modules/bigpicture/decky.nix` and `flake.nix` |
| patch an upstream emulator | `packages/<upstream>/`, then reference the patch from `modules/emulation/` |
| change DS/3DS screen layouts | `assets/ds-games.tsv` |

Each top-level directory has its own README with a fuller file map:
[`modules/`](../modules/README.md), [`lua/`](../lua/README.md),
[`scripts/`](../scripts/README.md), [`tools/`](../tools/README.md),
[`packages/`](../packages/README.md), [`assets/`](../assets/README.md),
[`examples/`](../examples/README.md).

## Two rules when moving files

1. **Lua siblings travel together.** Scripts that `dofile` a neighbour resolve it
   relative to their own path, so keep each TUI / Steam-shortcut / Pokémon /
   mod-manager cluster inside its directory.
2. **Nix paths are relative.** After a move, update every `../../lua/...`,
   `../../scripts/...`, `../../tools/...` reference and run
   `nix flake check --no-build --show-trace`. New files must be `git add`ed
   before Nix can see them (flakes read the git tree).
