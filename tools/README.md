# tools/

Small apps shipped as their own packages, one directory per app. A module in
[`../modules`](../modules) registers each one (`modules/games/game-launcher.nix`
→ `game-launcher/`, `modules/games/game-settings-app.nix` → `game-settings/`,
`modules/bigpicture/decky.nix` → `decky/`, and so on).

| Directory | What it is |
|---|---|
| [`decky/`](decky/) | The three Decky Loader plugins for Big Picture's Quick Access menu: [`bluetooth/`](decky/bluetooth/) (controller pairing), [`couch-settings/`](decky/couch-settings/) (emulator settings) and [`voice-chat/`](decky/voice-chat/). |
| [`game-launcher/`](game-launcher/) | The controller-friendly launcher: `gamelauncher.py` (main), `library.py` (game list and how to start each), `kgfx.py` (images in a terminal via kitty placeholders), `look.py` (backdrop and title art). |
| [`game-settings/`](game-settings/) | The fullscreen Emulator Settings app and mod manager (`game-settings-gui.py`), plus `tile-art.py` for its Big Picture tile. |
| [`play-together/`](play-together/) | `invite-gui.py`: the Remote Play Together invite QR window. |
| [`split-screen/`](split-screen/) | `combine.c` (one window showing both screens), `labels-gui.py` (player names), `keyboard-gui.py` (on-screen keyboard). |

The GUI windows are drawn with the author's GTK helper library, **guikit**, which
is not part of this repository yet; without it those windows do not open.
