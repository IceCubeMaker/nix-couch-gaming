# modules/

Every option in this project lives under `gaming.*`. This directory holds the
NixOS modules; [`default.nix`](default.nix) is the entry point imported by
`../default.nix`, and each subdirectory has its own `default.nix` that lists the
modules it pulls in.

A module declares its options next to the code that uses them and stays inert
until its own `gaming.<feature>.enable` (or equivalent) is set. Importing the
whole directory is therefore always safe: nothing turns on by itself.

## Feature subdirectories

Every module now lives in a feature directory with its own `default.nix`.
[`default.nix`](default.nix) imports these directories; nothing is enabled
unless its own `gaming.<feature>.enable` (or equivalent) is set.

| Directory | What lives there | Options |
|---|---|---|
| [`core/`](core/) | The facts every other module shares — player account, games dir, window manager, terminal — plus the global PRIME-offload tweak. | `gaming.user`, `gaming.gamesPath`, `gaming.windowManager`, … |
| [`games/`](games/) | Installable games (terminal and graphical), the controller-friendly launcher and the Emulator Settings app. Also holds `game-settings-overrides.nix`, which is *not* imported here — it is applied per setup. | `gaming.gamesTui.*`, `gaming.gamesGui.*`, `gaming.gameLauncher`, `gaming.settingsApp` |
| [`stores/`](stores/) | Game-store tweaks: Heroic download cap and the Epic EOS overlay. | `gaming.heroicDownloadLimit`, `gaming.heroicEosOverlay` |
| [`voice/`](voice/) | In-game voice chat (Element Desktop). | `gaming.voiceChat` |
| [`bigpicture/`](bigpicture/) | ROM tiles in Steam, per-platform emulator dispatch, Steam-sized artwork and Decky Loader. Steam is the only launcher — no separate TUI or frontend. | `gaming.bigpicture.steamShortcuts`, `gaming.decky` |
| [`console/`](console/) | Optional console mode: Big Picture at login, SteamOS tweaks, the Steam window guard, wake-on-pad. | `gaming.console` |
| [`controllers/`](controllers/) | Controller drivers, udev permissions, Bluetooth reconnect/wake, Wii Remotes as pads or as a sensor-bar mouse pointer. | `gaming.controllers`, `gaming.wiimote.pad`, `gaming.wiimote` |
| [`emulation/`](emulation/) | Platforms, every per-emulator settings module, mods, RetroAchievements, split screen. | `gaming.emulation.*` |
| [`streaming/`](streaming/) | Steam Remote Play and Remote Play Together. | `gaming.remotePlay`, `gaming.playTogether` |

Helpers used by a single feature live next to it (for example
[`bigpicture/bigpicture-retroarch.sh`](bigpicture/bigpicture-retroarch.sh), the
per-platform emulator dispatch that every ROM tile calls).
See the root [`README.md`](../README.md) for the option reference and install
instructions.

## How a game actually starts

```
Steam tile  .../bin/bigpicture-retroarch <platform> <rom>
  tiles are written by ../lua/bigpicture/steam/bigpicture-steam-shortcuts.lua (only writer of shortcuts.vdf)
  the script records launch.pid, prepares controllers, forces X11, then dispatches
    retroarch core      -> RetroArch
    <emulator name>     -> that emulator, standalone
  with gaming.playTogether on, a tile first exits and relaunches through the donor
  game, so Steam offers Remote Play Together; the emulator then runs with
  PLAY_TOGETHER_INNER=1 (streaming/ + play-together.nix)
```

Two consequences worth remembering: `~/.cache/bigpicture/launch.pid` is the
emulator's own pid (everything that quits or watches a game reads it), and the
Steam overlay can only draw into an X11 window the emulator made itself - Qt
front ends do not qualify, hence Dolphin's `-nogui -p x11` and the Azahar patch.

## Units you may need to restart

| Unit | Module |
|---|---|
| `steam-bigpicture-autostart` | `console/console.nix` |
| `steam-window-guard` | `console/steam-window-guard.nix` |
| `steam-input-watchdog` | `console/steam-input-watchdog.nix` |
| `steam-remote-audio` | `streaming/steam-remote-audio.nix` |
| `gamepad-nav` | `controllers/controllers.nix` |
| `play-together` | `streaming/play-together.nix` |

Symptom → log: what Steam launched and its exit codes in
`~/.local/share/Steam/logs/gameprocess_log.txt`, Steam's own errors in
`console-linux.txt` (or `journalctl --user -u steam-bigpicture-autostart`), and
an emulator's own log under its `~/.local/share/<emulator>/`.
