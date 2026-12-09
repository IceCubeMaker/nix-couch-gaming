# modules/

Every option in this project lives under `gaming.*`. This directory holds the
NixOS modules; [`default.nix`](default.nix) is the entry point imported by
`../default.nix`, and each subdirectory has its own `default.nix` that lists the
modules it pulls in.

A module declares its options next to the code that uses them and stays inert
until its own `gaming.<feature>.enable` (or equivalent) is set. Importing the
whole directory is therefore always safe: nothing turns on by itself.

## Top-level modules

| File | What it is | Options |
|---|---|---|
| [`interface.nix`](interface.nix) | The facts every other module shares: player account, games dir, window manager, terminal. Imported first. | `gaming.user`, `gaming.gamesPath`, `gaming.windowManager`, … |
| [`gaming.nix`](gaming.nix) | Game stores and launchers: Steam, Heroic, itch, Lutris and friends. | `gaming.steam`, `gaming.heroic`, `gaming.frontend`, … |
| [`prime-offload-games.nix`](prime-offload-games.nix) | Runs games on the discrete GPU on a PRIME-offload laptop. | — (overlay) |
| [`heroic-download-limit.nix`](heroic-download-limit.nix) | Caps Heroic's download speed. | `gaming.heroicDownloadLimit` |
| [`heroic-eos-overlay.nix`](heroic-eos-overlay.nix) | Keeps Epic's EOS overlay installed for Epic party/voice chat. | `gaming.heroicEosOverlay` |
| [`games-tui.nix`](games-tui.nix) | Terminal games as toggles. | `gaming.gamesTui.*` |
| [`games-gui.nix`](games-gui.nix) | Graphical games as toggles. | `gaming.gamesGui.*` |
| [`game-launcher.nix`](game-launcher.nix) | The controller-friendly game launcher (source in [`../tools/game-launcher`](../tools/game-launcher)). | `gaming.gameLauncher` |
| [`game-settings-app.nix`](game-settings-app.nix) | The fullscreen Emulator Settings window (source in [`../tools/game-settings`](../tools/game-settings)). | `gaming.settingsApp` |
| [`game-settings-overrides.nix`](game-settings-overrides.nix) | Applies the values that window saved (per-setup JSON). | — (imported with a path) |

## Feature subdirectories

| Directory | What lives there | Options |
|---|---|---|
| [`bigpicture/`](bigpicture/) | The console-style Big Picture TUI, the Steam-shortcut and ROM launches, Pegasus/ES-DE frontends, Decky Loader. | `gaming.bigpicture`, `gaming.decky` |
| [`console/`](console/) | Optional console mode: Big Picture at login, SteamOS tweaks, the Steam window guard, wake-on-pad. | `gaming.console` |
| [`controllers/`](controllers/) | Controller drivers, udev permissions, Bluetooth reconnect/wake, Wii Remotes as pads. | `gaming.controllers`, `gaming.wiimote.pad` |
| [`emulation/`](emulation/) | Platforms, every per-emulator settings module, mods, RetroAchievements, split screen. | `gaming.emulation.*` |
| [`streaming/`](streaming/) | Steam Remote Play and Remote Play Together. | `gaming.remotePlay`, `gaming.playTogether` |

Helpers used by a single feature live next to it (for example
[`bigpicture/terminal-runner.nix`](bigpicture/terminal-runner.nix) and
[`bigpicture/bigpicture-retroarch.sh`](bigpicture/bigpicture-retroarch.sh)).
See the root [`README.md`](../README.md) for the option reference and install
instructions.
