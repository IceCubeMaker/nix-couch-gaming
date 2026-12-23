# nix-couch-gaming

A NixOS module that turns a PC into a couch console: Steam, every emulator
set up and tuned, every ROM as a Steam tile, controllers that just work, and
an optional console mode that boots straight into Steam Big Picture.

> [!WARNING]
> **This is a personal project.** It is built for my own living-room PC and
> shared so friends can use the same setup. It is provided as is, without any
> warranty: I don't take responsibility for what it does on your machine, and
> things change whenever my own setup needs them.
>
> **It is vibe coded.** Most of it was written with AI assistants and tested
> on my hardware (NVIDIA GPU, X11). Read what you enable.

## What you get

| | |
|---|---|
| **Steam** | Proton tweaks (ntsync, GameMode), Heroic for Epic/GOG; itch, Lutris and others as options |
| **Emulators** | RetroArch, Dolphin, Cemu, Ryujinx, Azahar, melonDS, Gopher64, DuckStation, PCSX2, PPSSPP, RPCS3, Switch 2 launchers, installed and configured from options |
| **ROMs as Steam tiles** | every ROM in `~/Games/ROMs/<platform>` ([folders](docs/rom-folders.md)) becomes a Steam shortcut with art, so the whole library lives in Big Picture |
| **Controllers** | drivers and udev rules, Bluetooth reconnect, wake from sleep with a pad, Wii Remotes as pads, Guide-button chords for the overlay and for quitting emulators |
| **Console mode** (optional) | log straight into Big Picture, power button sleeps, mouse pointer hidden |
| **Decky Loader** (optional) | plugins in Big Picture's Quick Access menu: Bluetooth, Time Left, Couch Settings and Voice Chat from this repo, plus the SteamGridDB plugin to pick tile art on the couch |
| **Playing together** | Steam Remote Play Together for emulated games, DS/3DS split screen |

## Install

Add the flake to your system flake and import the module:

```nix
{
  inputs.couch-gaming.url = "github:IceCubeMaker/nix-couch-gaming";

  outputs = { nixpkgs, couch-gaming, ... }: {
    nixosConfigurations.my-pc = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        couch-gaming.nixosModules.default   # brings home-manager along
        {
          nixpkgs.config.allowUnfree = true; # Steam
          gaming.user = "alex";              # the account that plays
          gaming.couchMode = true;           # a ready couch console
        }
      ];
    };
  };
}
```

Then `sudo nixos-rebuild switch`. To get my latest fixes later:

```sh
nix flake update couch-gaming && sudo nixos-rebuild switch
```

[`examples/living-room.nix`](examples/living-room.nix) is a complete console
setup to copy from; `nix flake check` in this repo evaluates it.

### Without flakes

The module works in a plain `configuration.nix` too. Point at a pinned commit
and import it directly:

```nix
let
  couch-gaming = builtins.fetchGit {
    url = "https://github.com/IceCubeMaker/nix-couch-gaming.git";
    rev = "<commit sha>";
  };
in
{
  imports = [ (couch-gaming + "/default.nix") ];
  nixpkgs.config.allowUnfree = true;
  gaming.user = "alex";
  gaming.emulation.bundle = "all";
}
```

`lib.nix` and `overlay.nix` at the repository root are the non-flake
equivalents of the flake's `lib.settingsFile` and the Decky packages. See
[`docs/install-without-flakes.md`](docs/install-without-flakes.md) for the full
walkthrough, including home-manager and nix-channel variants.

## Your desktop, or a console

Steam is the only game launcher: ROMs become ordinary Steam tiles and launch
through Steam. There is no separate Big Picture TUI, Pegasus or ES-DE frontend.

Nothing here replaces your desktop. Pick how much you want:

| You want | Set |
|---|---|
| Steam and emulators in your normal desktop (KDE, GNOME, Hyprland, ...) | nothing extra |
| Big Picture opening at login inside that desktop | `gaming.console.enable = true;` |
| A dedicated console box | the above, plus an autologin session such as openbox and `gaming.windowManager = "openbox";` (see the example) |

On NVIDIA, an X11 window manager such as openbox is what lets Steam's overlay
reach emulator windows.

## Options you will set

| Option | What it does |
|---|---|
| `gaming.couchMode` | one switch for a ready couch console (Steam, every emulator as tiles, controllers, console mode; the settings tile once it is set up, see below) |
| `gaming.user` | the account that plays (required) |
| `gaming.gamesDir` | where games live, default `~/Games`; ROMs go in `ROMs/<folder>` ([folder per platform](docs/rom-folders.md)) |
| `gaming.emulation.platforms.<name>.enable` | consoles you play: `nes`, `snes`, `n64`, `gc`, `wii`, `wiiu`, `switch`, `gb`, `gbc`, `gba`, `nds`, `n3ds`, `ps1`, `ps2`, `ps3`, `psp`, `genesis`, ... |
| `gaming.emulation.bundle` | `"all"` installs every emulator at once |
| `gaming.emulation.<emulator>.settings` | resolution, renderer, ... per emulator |
| `gaming.bigpicture.steamShortcuts.enable` | ROMs as Steam tiles |
| `gaming.bigpicture.steamShortcuts.romOverrides` | run one ROM through a native recomp/port instead of the emulator |
| `gaming.console.enable` | Big Picture at login |
| `gaming.decky.enable` | Decky Loader with this repo's plugins and the SteamGridDB plugin |
| `gaming.controllers.*` | navigation, chords, drivers |
| `gaming.windowManager` | what your session runs: `"openbox"`, ... or `"none"` |
| `gaming.secrets.steamgriddbApiKey` | art for ROM tiles ([get a key](https://www.steamgriddb.com/profile/preferences/api)) |
| `gaming.secrets.retroachievements{Username,Password}` | log the emulators into RetroAchievements |

Every option has a description (`nixos-option gaming.console.enable`, for
example). The complete generated list, with real defaults, is in
[`docs/options.md`](docs/options.md); `docs/generate.nix` regenerates it and
[`docs/rom-folders.md`](docs/rom-folders.md) (see the commands at its top). Secrets set as options end up in the Nix
store.

### Emulator Settings app

`gaming.settingsApp.enable` adds an **Emulator Settings** tile to Big Picture
for changing emulator settings and mods with a controller. It saves into a
JSON file in your config, which you import:

```nix
imports = [ (couch-gaming.lib.settingsFile ./game-settings.json) ];
```

After saving it runs `sudo -n nixos-rebuild boot`, so the player needs
passwordless sudo for `nixos-rebuild` (see `gaming.settingsApp.rebuildCommand`).

The app assumes your configuration lives in `/etc/nixos` and is rebuilt
from there: in a flake the JSON path is evaluated from a store copy, which
the app maps back to `/etc/nixos/<same relative path>` to write to, and the
default `rebuildCommand` runs `nixos-rebuild boot` without `--flake`, i.e.
on `/etc/nixos` itself. If your config is elsewhere, keep the settings file
path inside `/etc/nixos` (or a symlink there) and set `rebuildCommand` to
your own rebuild.

The window itself (`tools/game-settings/game-settings-gui.py`) is built on the
guikit GTK library, which this flake does not package: install it yourself and
set `gaming.settingsApp.guiCommand` to its path. Until then the app stays off,
and `gaming.couchMode` leaves it off. The split-screen player labels and
keyboard (`tools/split-screen`) and the play-together invite popup
(`tools/play-together`) are guikit windows too: without them split screen runs
without labels or a keyboard, and the invite chord only logs a hint.

## What is in here

[`modules/README.md`](modules/README.md) maps the option namespaces, the module
import chain and what happens when a ROM tile launches.

```
flake.nix      nixosModules.default (brings home-manager) / .plain, lib, the Decky
               plugins as packages and overlays.default, an example system
default.nix    the module (imports modules/) — the non-flake entry point
lib.nix        settingsFile helper, usable with or without flakes
overlay.nix    the four Decky plugins as pkgs attributes (also overlays.default)
modules/       NixOS options and config, grouped by feature: core/, games/, stores/,
               voice/, bigpicture/, console/, controllers/, emulation/, streaming/
lua/           Lua helpers, grouped by feature: bigpicture/steam/,
               controllers/, steam/, emulation/
scripts/       command-line helpers, grouped by feature: steam/, controllers/,
               emulation/, split-screen/, streaming/, voice/
tools/         small apps (game launcher, Emulator Settings, split screen, Decky plugins)
packages/      emulator builds and patches, Decky Loader
assets/        DS/3DS screen layouts
docs/          getting started and a map of the repository
examples/      a complete living-room console
```

`docs/structure.md` is the quick "where do I change X?" index. Each top-level
directory has a README that maps its files to the feature they serve:
[`modules/`](modules/README.md), [`lua/`](lua/README.md),
[`scripts/`](scripts/README.md), [`tools/`](tools/README.md),
[`packages/`](packages/README.md), [`assets/`](assets/README.md) and
[`examples/`](examples/README.md).

A few helper windows (split-screen name labels and keyboard, the Play
Together invite, the Emulator Settings window) are drawn with my own GTK
library, guikit, which is not in this repo yet; without it those windows don't
open.

## License

GPL-3.0-or-later, see [LICENSE](LICENSE). Some patches in `packages/` modify
GPL emulators (Azahar, melonDS, Ryujinx). The Decky Loader package is adapted
from [Jovian-NixOS](https://github.com/Jovian-Experiments/Jovian-NixOS) (MIT).
Emulators, Steam, Decky and its plugins keep their own licenses.
