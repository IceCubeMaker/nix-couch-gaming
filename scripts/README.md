# scripts/

Helper programs the modules install and run. They are plain command-line tools
(Python and shell) with no packaging of their own: the module that needs one
references it by relative path. Each file starts with a docstring saying what it
does.

## Steam

| File | Role |
|---|---|
| `steam-app-install.py` | Has Steam install a game it does not own yet. |
| `steam-input-settings.py` | Pins Steam client settings in every user's `localconfig.vdf`. |
| `steam-launch-options.py` | Sets one game's launch options (with Steam Input on). |
| `steam-oobe-done.py` | Marks the SteamOS first-boot setup as done. |
| `steam-remote-play-guests.py` | Lists connected Remote Play guests from Steam's own API. |
| `steam-shortcut-playtime.py` | Adds Play-Together playtime to a ROM tile's Steam playtime. |

## Emulation

| File | Role |
|---|---|
| `dolphin-game-settings.py` | Merges per-game settings into Dolphin's `GameSettings/<ID>.ini`. |
| `emulation-retroachievements.py` | Logs every installed emulator into RetroAchievements. |
| `gopher64-controller-sync.py` | Keeps Gopher64's controller assignment in sync with the pad. |
| `ds-screens.py` | Decides where a DS/3DS game's two screens go. |
| `split-screen.py` | Local multiplayer on one screen (`split-screen <nds|3ds> <rom> [players]`). |

## Big Picture and controllers

| File | Role |
|---|---|
| `bigpicture-controller-prep.py` | Prepares controller profiles for Big Picture emulator launches. |
| `gamepad-nav.py` | Drives the desktop and terminal TUIs from a gamepad. |
| `wiimote-pad.py` | Turns each Wii Remote into a virtual Xbox 360 pad. |

## Remote Play Together

`play-together.sh` serves a game, ROM tiles included, through
RemotePlayWhatever. Its window lives in
[`../tools/play-together`](../tools/play-together).

The split-screen name labels and keyboard, and the Play Together invite window,
are in [`../tools/split-screen`](../tools/split-screen) and
[`../tools/play-together`](../tools/play-together).
