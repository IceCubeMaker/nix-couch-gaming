# scripts/

Command-line helpers the modules install and run (Python and shell), grouped by
feature. They have no packaging of their own: the module that needs one
references it as `../../scripts/<group>/<name>`. Each file starts with a
docstring saying what it does; [`../modules`](../modules) shows what calls what.

| Directory | Files | Role |
|---|---|---|
| [`steam/`](steam/) | `steam-app-install.py`, `steam-input-settings.py`, `steam-launch-options.py`, `steam-oobe-done.py`, `steam-sgdb-hero-install.py`, `steam-shortcut-playtime.py` | Install Steam games, pin client settings and launch options, skip first-boot setup, fetch tile art and add Play-Together playtime. |
| [`controllers/`](controllers/) | `bigpicture-controller-prep.py`, `gamepad-nav.py`, `wiimote-mouse.py`, `wiimote-pad.py` | Prepare controller profiles, drive TUIs with a gamepad, and turn Wii Remotes into a pad or a pointer. |
| [`emulation/`](emulation/) | `couch-settings.py`, `dolphin-game-settings.py`, `emulation-retroachievements.py`, `gopher64-controller-sync.py` | Edit emulator settings from the couch, merge per-game Dolphin settings, log into RetroAchievements, sync Gopher64 pads. |
| [`split-screen/`](split-screen/) | `ds-screens.py`, `split-screen.py` | Decide where a DS/3DS game's two screens go and run local multiplayer on one screen. |
| [`streaming/`](streaming/) | `play-together.sh`, `steam-remote-play-guests.py` | Serve a game (ROM tiles included) through RemotePlayWhatever and list connected guests. |
| [`voice/`](voice/) | `couch-voice.py` | Background voice-chat client used by Element Desktop. |

`ds-screens.py` / `split-screen.py` and `steam-shortcut-playtime.py` /
`steam-launch-options.py` load each other as modules, so each pair stays in one
directory.

The GUI windows used here (split-screen labels and keyboard, Play Together
invite) live in [`../tools/split-screen`](../tools/split-screen) and
[`../tools/play-together`](../tools/play-together).
