#!/usr/bin/env python3
"""gamepad-nav.py — drive the desktop and terminal TUIs from a gamepad.

Reads every gamepad (via evdev; virtual ones too, except Steam's mirrors of
another pad), follows whichever was used last, and
synthesizes two virtual devices through uinput:

  * a keyboard, so any terminal TUI -- the Setup Manager, the Big Picture TUI,
    htop, whatever -- is fully navigable from a controller. D-pad and left stick
    become the arrow keys with hold-to-repeat; face/shoulder/start buttons map
    to Enter, Escape, Tab, space and [ ].
  * a mouse, so the right stick moves the pointer and the triggers click, which
    is what makes a controller usable on the desktop itself.
The daemon is loud in one place only: while a game is running it goes silent.
If GAMEPAD_GAME_MARKER (default /tmp/bigpicture-game-active) exists, or
GAMEPAD_PAUSED=1, or Steam's own window has focus, every held key is released and
input is ignored, so the pad belongs to the game. It never grabs the real device,
so games still see it too. In games, a short Guide tap opens Steam's overlay;
long Guide+Back is a fallback for it, and Guide+RB exits the emulator recorded
in ~/.cache/bigpicture/launch.pid. Outside games Guide keeps its normal tap.

Run as a user service (see modules/controllers/controllers.nix). Diagnostic flags:
  --list    print detected gamepads and exit
  --probe PATH   print one device's resolved mapping and exit
"""

import glob
import json
import os
import select
import signal
import subprocess
import sys
import time

import evdev
from evdev import ecodes as e
from evdev import InputDevice, UInput

MARKER = os.environ.get("GAMEPAD_GAME_MARKER", "/tmp/bigpicture-game-active")
LAUNCH_PID = os.environ.get("GAMEPAD_LAUNCH_PID", os.path.expanduser("~/.cache/bigpicture/launch.pid"))
DEADZONE = int(os.environ.get("GAMEPAD_DEADZONE", "6000"))
REPEAT_DELAY = float(os.environ.get("GAMEPAD_REPEAT_DELAY", "0.40"))
REPEAT_RATE = float(os.environ.get("GAMEPAD_REPEAT_RATE", "0.08"))
POINTER_SPEED = float(os.environ.get("GAMEPAD_POINTER_SPEED", "12.0"))
ENABLE_NAV = os.environ.get("GAMEPAD_NAV", "1") != "0"
ENABLE_MOUSE = os.environ.get("GAMEPAD_MOUSE", "1") != "0"
GUIDE_OVERLAY = os.environ.get("GAMEPAD_GUIDE_OVERLAY", "0") == "1"
XDOTOOL = os.environ.get("GAMEPAD_XDOTOOL", "")

# Controller button -> keyboard key. Deliberately no quit key: B/Escape is the
# universal "back", and SELECT repeats it, so a stray press can never throw the
# user out of a TUI mid-edit.
KEYMAP = {
    e.BTN_SOUTH: e.KEY_ENTER,     # A / Cross
    e.BTN_EAST: e.KEY_ESC,        # B / Circle
    e.BTN_NORTH: e.KEY_TAB,       # X / Triangle
    e.BTN_WEST: e.KEY_SPACE,      # Y / Square
    e.BTN_START: e.KEY_ENTER,     # Start / Options
    e.BTN_SELECT: e.KEY_ESC,      # Back / Share
    e.BTN_TL: e.KEY_LEFTBRACE,    # LB / L1  -> "[" (previous section)
    e.BTN_TR: e.KEY_RIGHTBRACE,   # RB / R1  -> "]" (next section)
    e.BTN_THUMBL: e.KEY_PAGEUP,   # L3
    e.BTN_THUMBR: e.KEY_PAGEDOWN, # R3
    # Guide / PS -> "s" (save). Kept off the shoulders deliberately: "r" would
    # trigger a rebuild in the Setup Manager, and save is the one action that is
    # otherwise keyboard-only.
    e.BTN_MODE: e.KEY_S,
}

DIRKEYS = {
    "up": e.KEY_UP,
    "down": e.KEY_DOWN,
    "left": e.KEY_LEFT,
    "right": e.KEY_RIGHT,
}

# Chords: every KEYMAP button already has an instant single-tap meaning, so
# extra actions (power menu, on-screen keyboard, pairing, wifi, the kiosk
# escape hatch, and the two in-game actions) live here instead -- hold two
# buttons together for CHORD_HOLD seconds and, only then, tap a plain key,
# switch to a VT, or run an in-game action. The in-game pair is the only one
# processed while suppressed(), so the pad still reaches Steam's overlay or
# the quit chord during a ROM without typing arrows into the game. Each is
# independently configured by a Nix option; deliberately slow and two-button
# so none can fire from a stray press. A chord button's normal tap still
# happens -- deferred to release, and only if no chord completed on it.
CHORD_HOLD = float(os.environ.get("GAMEPAD_CHORD_HOLD_MS", "1200")) / 1000.0


def _chord_buttons(spec):
    codes = []
    for name in (spec or "").split("+"):
        code = getattr(e, "BTN_" + name.strip().upper(), None)
        if code is None:
            return None
        codes.append(code)
    return frozenset(codes) if len(codes) >= 2 else None


# Each: codes, optional key/vt/action, in_game (processed while suppressed).
CHORDS = []
for _buttons_var, _key_var in (
    ("GAMEPAD_CHORD_POWER_BUTTONS", "GAMEPAD_CHORD_POWER_KEY"),
    ("GAMEPAD_CHORD_OSK_BUTTONS", "GAMEPAD_CHORD_OSK_KEY"),
    ("GAMEPAD_CHORD_PAIR_BUTTONS", "GAMEPAD_CHORD_PAIR_KEY"),
    ("GAMEPAD_CHORD_WIFI_BUTTONS", "GAMEPAD_CHORD_WIFI_KEY"),
):
    _codes = _chord_buttons(os.environ.get(_buttons_var, ""))
    _keyname = os.environ.get(_key_var, "")
    _key = getattr(e, "KEY_" + _keyname.strip().upper(), None) if _keyname else None
    if _codes and _key is not None:
        CHORDS.append({"codes": _codes, "key": _key, "vt": None,
                       "action": None, "in_game": False})

_escape_vt = int(os.environ.get("GAMEPAD_ESCAPE_VT", "0") or "0")
_escape_fkey = getattr(e, "KEY_F%d" % _escape_vt, None) if _escape_vt else None
if _escape_fkey is not None:
    _codes = _chord_buttons(os.environ.get("GAMEPAD_CHORD_ESCAPE_BUTTONS", "MODE+EAST"))
    if _codes:
        CHORDS.append({"codes": _codes, "key": None, "vt": _escape_fkey,
                       "action": None, "in_game": False})

for _var, _action in (("GAMEPAD_CHORD_OVERLAY_BUTTONS", "overlay"),
                      ("GAMEPAD_CHORD_QUIT_BUTTONS", "quit"),
                      ("GAMEPAD_CHORD_INVITE_BUTTONS", "invite")):
    _codes = _chord_buttons(os.environ.get(_var, ""))
    if _codes:
        CHORDS.append({"codes": _codes, "key": None, "vt": None,
                       "action": _action, "in_game": True})

CHORD_BUTTONS = frozenset().union(*(c["codes"] for c in CHORDS)) if CHORDS else frozenset()
GAME_CHORD_BUTTONS = frozenset().union(*(c["codes"] for c in CHORDS if c["in_game"]))
_chord_extra_keys = {c["key"] for c in CHORDS if c["key"] is not None}
if any(c["vt"] is not None for c in CHORDS):
    _chord_extra_keys |= {e.KEY_LEFTCTRL, e.KEY_LEFTALT}
    _chord_extra_keys |= {c["vt"] for c in CHORDS if c["vt"] is not None}
if GUIDE_OVERLAY or any(c["action"] == "overlay" for c in CHORDS):
    _chord_extra_keys |= {e.KEY_LEFTSHIFT, e.KEY_TAB}

KEYBOARD_KEYS = sorted(set(KEYMAP.values()) | set(DIRKEYS.values()) | _chord_extra_keys)
MOUSE_KEYS = [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE]
MOUSE_RELS = [e.REL_X, e.REL_Y, e.REL_WHEEL]
TRIGGER_ON = int(os.environ.get("GAMEPAD_TRIGGER_THRESHOLD", "128"))


def is_gamepad(dev):
    """A pad exposes gamepad buttons and at least one stick or d-pad."""
    try:
        caps = dev.capabilities()
    except Exception:
        return False
    keys = set(caps.get(e.EV_KEY, []))
    abs_codes = {code for code, _ in caps.get(e.EV_ABS, [])}
    pad_buttons = bool({e.BTN_GAMEPAD, e.BTN_SOUTH, e.BTN_TRIGGER} & keys)
    has_stick = bool({e.ABS_X, e.ABS_HAT0X} & abs_codes)
    return pad_buttons and has_stick


class Pad:
    """One gamepad, with its axes/triggers resolved for this device.

    xpad-style drivers put the right stick on ABS_RX/ABS_RY and the triggers on
    the ABS_Z/ABS_RZ axes; HID pads instead put the right stick on ABS_Z/ABS_RZ
    and the triggers on the BTN_TL2/BTN_TR2 buttons. Resolving this per device
    is what makes one mapping work across an Xbox pad, an 8BitDo in X-input and
    a DualSense without a mode switch.
    """

    def __init__(self, dev):
        self.dev = dev
        caps = dev.capabilities()
        self.keys = set(caps.get(e.EV_KEY, []))
        absmap = {code: info for code, info in caps.get(e.EV_ABS, [])}
        self.absmap = absmap
        absset = set(absmap)                    # the axis codes: sets compare with sets, not with the dict

        self.left = (e.ABS_X, e.ABS_Y) if {e.ABS_X, e.ABS_Y} <= absset else None
        self.dpad = (e.ABS_HAT0X, e.ABS_HAT0Y) if {e.ABS_HAT0X, e.ABS_HAT0Y} <= absset else None
        if {e.ABS_RX, e.ABS_RY} <= absset:
            self.right = (e.ABS_RX, e.ABS_RY)
            self.trigger_abs = {e.ABS_Z: e.BTN_RIGHT, e.ABS_RZ: e.BTN_LEFT}
        else:
            self.right = (e.ABS_Z, e.ABS_RZ) if {e.ABS_Z, e.ABS_RZ} <= absset else None
            self.trigger_abs = {}
        self.trigger_btn = {e.BTN_TL2: e.BTN_RIGHT, e.BTN_TR2: e.BTN_LEFT}

        self.axes = {}
        # Mouse buttons held down by a trigger (axis or button) and keyboard
        # keys held down by a KEYMAP button: release_all/drop_pad let go of
        # them, since a release that arrives while suppressed is dropped.
        self.trigger_down = set()
        self.keys_down = set()
        self.dir = {d: {"on": False, "next": 0.0} for d in DIRKEYS}
        self.pointer = [0.0, 0.0]

        # Chord state (see CHORDS above): buttons currently held that belong
        # to some chord, buttons whose eventual release must NOT tap (because
        # a chord fired using them), and per-chord hold-start/fired tracking.
        self.chord_held = set()
        self.chord_suppressed = set()
        self.guide_in_game = False
        self.chord_since = [None] * len(CHORDS)
        self.chord_fired = [False] * len(CHORDS)

    def name(self):
        return self.dev.name


# ── uinput output ────────────────────────────────────────────────────────────

def make_keyboard():
    return UInput({e.EV_KEY: KEYBOARD_KEYS}, name="gamepad-nav keyboard")


def make_mouse():
    return UInput(
        {e.EV_KEY: MOUSE_KEYS, e.EV_REL: MOUSE_RELS},
        name="gamepad-nav mouse",
    )


def key_down(dev, code):
    dev.write(e.EV_KEY, code, 1)
    dev.syn()


def key_up(dev, code):
    dev.write(e.EV_KEY, code, 0)
    dev.syn()


def tap(dev, code, value):
    if value:
        key_down(dev, code)
    else:
        key_up(dev, code)


def click(mouse, code):
    mouse.write(e.EV_KEY, code, 1)
    mouse.write(e.EV_KEY, code, 0)
    mouse.syn()


# ── input handling ───────────────────────────────────────────────────────────

def on_event(pad, ev, kb, mouse):
    if ev.type == e.EV_KEY:
        # A button that belongs to some chord feeds that chord instead of its
        # normal instant tap while held: held state is tracked here and the
        # hold-duration check happens in check_chords() each tick. A solo
        # press (released before any chord using it completes) still taps
        # its normal key -- just on release instead of on press, so nothing
        # is lost, only slightly delayed.
        if ev.code in CHORD_BUTTONS:
            if ev.value == 1:
                pad.chord_held.add(ev.code)
                if ev.code == e.BTN_MODE:
                    pad.guide_in_game = GUIDE_OVERLAY and game_running()
            elif ev.value == 0:
                pad.chord_held.discard(ev.code)
                if ev.code in pad.chord_suppressed:
                    pad.chord_suppressed.discard(ev.code)
                elif ENABLE_NAV and ev.code in KEYMAP:
                    # A short Guide tap in a game is the overlay, not "save".
                    if ev.code == e.BTN_MODE and pad.guide_in_game:
                        overlay_key(kb)
                    elif not suppressed():
                        tap(kb, KEYMAP[ev.code], 1)
                        tap(kb, KEYMAP[ev.code], 0)
                if ev.code == e.BTN_MODE:
                    pad.guide_in_game = False
            return
        if ENABLE_NAV and ev.code in KEYMAP:
            key = KEYMAP[ev.code]
            if ev.value:
                pad.keys_down.add(key)
            elif key not in pad.keys_down:
                return   # its press was released already (suppression)
            else:
                pad.keys_down.discard(key)
            tap(kb, key, ev.value)
        elif ENABLE_MOUSE and ev.code in pad.trigger_btn:
            code = pad.trigger_btn[ev.code]
            if ev.value:
                pad.trigger_down.add(code)
            elif code not in pad.trigger_down:
                return
            else:
                pad.trigger_down.discard(code)
            tap(mouse, code, ev.value)
    elif ev.type == e.EV_ABS:
        pad.axes[ev.code] = ev.value
        if ENABLE_MOUSE and ev.code in pad.trigger_abs:
            code = pad.trigger_abs[ev.code]
            pressed = ev.value >= TRIGGER_ON
            was = code in pad.trigger_down
            if pressed and not was:
                mouse.write(e.EV_KEY, code, 1)
                mouse.syn()
                pad.trigger_down.add(code)
            elif not pressed and was:
                mouse.write(e.EV_KEY, code, 0)
                mouse.syn()
                pad.trigger_down.discard(code)


def desired_dirs(pad):
    out = set()
    if pad.dpad:
        hx = pad.axes.get(pad.dpad[0], 0)
        hy = pad.axes.get(pad.dpad[1], 0)
        if hx < 0:
            out.add("left")
        elif hx > 0:
            out.add("right")
        if hy < 0:
            out.add("up")
        elif hy > 0:
            out.add("down")
    if pad.left:
        lx = pad.axes.get(pad.left[0], 0)
        ly = pad.axes.get(pad.left[1], 0)
        if lx < -DEADZONE:
            out.add("left")
        elif lx > DEADZONE:
            out.add("right")
        if ly < -DEADZONE:
            out.add("up")
        elif ly > DEADZONE:
            out.add("down")
    return out


def tick_pad(pad, kb, mouse, now):
    if ENABLE_NAV:
        dirs = desired_dirs(pad)
        for name, key in DIRKEYS.items():
            st = pad.dir[name]
            if name in dirs:
                if not st["on"]:
                    key_down(kb, key)
                    st["on"] = True
                    st["next"] = now + REPEAT_DELAY
                elif now >= st["next"]:
                    key_up(kb, key)
                    key_down(kb, key)
                    st["next"] = now + REPEAT_RATE
            elif st["on"]:
                key_up(kb, key)
                st["on"] = False

    if ENABLE_MOUSE and pad.right:
        rx = pad.axes.get(pad.right[0], 0)
        ry = pad.axes.get(pad.right[1], 0)
        if abs(rx) > DEADZONE:
            pad.pointer[0] += (rx / 32768.0) * POINTER_SPEED
        if abs(ry) > DEADZONE:
            pad.pointer[1] += (ry / 32768.0) * POINTER_SPEED
        dx, dy = int(pad.pointer[0]), int(pad.pointer[1])
        if dx or dy:
            pad.pointer[0] -= dx
            pad.pointer[1] -= dy
            mouse.write(e.EV_REL, e.REL_X, dx)
            mouse.write(e.EV_REL, e.REL_Y, dy)
            mouse.syn()


def vtswitch(kb, fkey):
    for code in (e.KEY_LEFTCTRL, e.KEY_LEFTALT, fkey):
        kb.write(e.EV_KEY, code, 1)
    kb.syn()
    for code in (fkey, e.KEY_LEFTALT, e.KEY_LEFTCTRL):
        kb.write(e.EV_KEY, code, 0)
    kb.syn()


# Matched case-insensitively (is_emulator): Ryujinx runs as
# .../ryubing-1.3.3/lib/ryubing/Ryujinx, so a lowercase "ryujinx" missed it
# and B/A reached it as Escape/Enter ("close the game?" -> yes).
EMU_HINTS = (
    b"retroarch", b"dolphin-emu", b"ppsspp", b"fceux", b"ryujinx", b"cemu",
    b"gopher64", b"azahar", b"pcsx2", b"rpcs3", b"vita3k", b"melonds",
    b"mednafen", b"ares", b"flycast", b"reaper steamlaunch",
    # DS/3DS tiles exec split-screen (python), which then starts the
    # emulators: launch.pid is its pid, so without this the pads became a
    # mouse (right stick) and keys during split-screen sessions.
    b"split-screen",
)


def is_emulator(cmd):
    """Whether a /proc cmdline (bytes) is one of EMU_HINTS' emulators or Steam's reaper."""
    cmd = cmd.lower()
    return any(hint in cmd for hint in EMU_HINTS)


def quit_game():
    """End the emulator recorded by bigpicture-retroarch, then clear the game
    marker so the focus manager hands the TV back to Big Picture. Refuses to
    kill a recycled pid whose cmdline is not an emulator or Steam reaper."""
    try:
        with open(LAUNCH_PID, "r") as f:
            pid = int(f.read().strip())
    except (OSError, ValueError):
        return
    if pid <= 1:
        return
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            cmd = f.read().replace(b"\0", b" ")
    except OSError:
        return
    if not is_emulator(cmd):
        return
    # The emulator can exit on its own between these steps: a ProcessLookupError
    # here used to kill the whole daemon (the pad stopped working until restart).
    try:
        os.kill(pid, signal.SIGTERM)
        for _ in range(20):  # 2s, then force it
            if not os.path.exists(f"/proc/{pid}"):
                break
            time.sleep(0.1)
        else:
            os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    try:
        os.remove(MARKER)
    except OSError:
        pass


def overlay_key(kb):
    """Steam's default overlay shortcut, synthesized as a real key press."""
    for code in (e.KEY_LEFTSHIFT, e.KEY_TAB):
        tap(kb, code, 1)
    for code in (e.KEY_TAB, e.KEY_LEFTSHIFT):
        tap(kb, code, 0)


def fire_chord(chord, kb):
    if chord["vt"] is not None:
        vtswitch(kb, chord["vt"])
    elif chord["key"] is not None:
        tap(kb, chord["key"], 1)
        tap(kb, chord["key"], 0)
    elif chord["action"] == "overlay":
        overlay_key(kb)
    elif chord["action"] == "quit":
        quit_game()
    elif chord["action"] == "invite":
        # Remote Play Together guest link popup (modules/streaming/play-together.nix).
        # A guikit window (tools/play-together/invite-gui.py) the flake does not
        # install; without it, say so instead of failing silently.
        inviteui = "/run/current-system/sw/bin/inviteui"
        if not os.access(inviteui, os.X_OK):
            print("gamepad-nav: invite chord: inviteui is not installed; "
                  "run `play-together link` for a guest link", file=sys.stderr, flush=True)
            return
        subprocess.Popen([inviteui], start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def check_chords(pad, kb, now):
    in_game = game_running()
    for i, chord in enumerate(CHORDS):
        if chord["in_game"] != in_game:
            pad.chord_since[i] = None
            pad.chord_fired[i] = False
            continue
        if chord["codes"] <= pad.chord_held:
            if pad.chord_since[i] is None:
                pad.chord_since[i] = now
            elif not pad.chord_fired[i] and now - pad.chord_since[i] >= CHORD_HOLD:
                fire_chord(chord, kb)
                pad.chord_fired[i] = True
                pad.chord_suppressed |= chord["codes"]
        else:
            pad.chord_since[i] = None
            pad.chord_fired[i] = False


def release_pad(pad, kb, mouse):
    """Let go of everything this pad holds down on the virtual devices:
    direction keys, KEYMAP keys and trigger mouse buttons."""
    for name, key in DIRKEYS.items():
        if pad.dir[name]["on"]:
            key_up(kb, key)
            pad.dir[name]["on"] = False
    for code in list(pad.keys_down):
        key_up(kb, code)
    pad.keys_down.clear()
    for code in list(pad.trigger_down):
        key_up(mouse, code)
    pad.trigger_down.clear()


def release_all(pads, kb, mouse):
    for pad in pads:
        release_pad(pad, kb, mouse)
        pad.chord_held.clear()
        pad.chord_suppressed.clear()
        pad.guide_in_game = False
        pad.chord_since = [None] * len(CHORDS)
        pad.chord_fired = [False] * len(CHORDS)


_steam_game = [False, 0.0]  # cached answer, when it was taken


def steam_game_running():
    """Whether a game is running, via Steam or umu/Proton (Heroic). Every game Steam launches -- from the
    library, Big Picture or a steam:// link -- runs under Steam's
    `reaper SteamLaunch AppId=...`, so its presence is the signal. The marker
    file only covers games started through the bigpicture frontend; without
    this, a game launched from Steam got every pad (Remote Play guests'
    virtual pads included) mirrored into one keyboard, i.e. player 1.
    Rescanned at most every 2s: /proc is cheap, but this is called per loop."""
    now = time.monotonic()
    if now - _steam_game[1] < 2.0:
        return _steam_game[0]
    found = False
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                argv = f.read().split(b"\0")
        except OSError:
            continue
        if len(argv) > 1 and argv[0].endswith(b"/reaper") and argv[1] == b"SteamLaunch":
            found = True
            break
        # Heroic (and Lutris, plain umu) run games outside Steam: umu-run, or
        # python running Proton's `waitforexitandrun`. Without this a Heroic
        # game got the pad twice, natively and as arrow keys.
        head = argv[:3]
        if (any(a.endswith((b"/umu-run", b"/.umu-run-wrapped")) for a in head)
                or (len(argv) > 2 and argv[1].endswith(b"/proton")
                    and argv[2] in (b"waitforexitandrun", b"run"))):
            found = True
            break
    _steam_game[:] = [found, now]
    return found


_launch_game = [False, 0.0]  # cached answer, when it was taken


def launch_pid_game_running():
    """Whether the emulator recorded by bigpicture-retroarch is alive.

    Steam ROM shortcuts are plain non-Steam shortcuts, so there is no
    `reaper SteamLaunch` process to spot. The launcher writes its own pid
    before exec'ing the emulator; if that pid is alive it owns the pad and
    mirroring it into keys/pointer would deliver every press twice.
    Rescanned at most every 0.5s."""
    now = time.monotonic()
    if now - _launch_game[1] < 0.5:
        return _launch_game[0]
    found = False
    try:
        with open(LAUNCH_PID, "r") as f:
            pid = int(f.read().strip())
        if pid > 1 and os.path.exists(f"/proc/{pid}"):
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                cmd = f.read().replace(b"\0", b" ")
            found = is_emulator(cmd)
    except (OSError, ValueError):
        pass
    _launch_game[:] = [found, now]
    return found


_steam_focus = [False, 0.0]  # cached answer, when it was taken


def steam_focused():
    """Whether the focused window is Steam's own (library or Big Picture).
    Steam reads the pad itself, so mirroring it into keys and a pointer there
    made every press arrive twice: once as controller input, once as arrows,
    Enter or a mouse move. mango via `mmsg`, X11 via xdotool; elsewhere False.
    Rescanned at most every 0.5s."""
    now = time.monotonic()
    if now - _steam_focus[1] < 0.5:
        return _steam_focus[0]
    focused = False
    # This service starts before mango does, so its environment has neither
    # mmsg on PATH nor MANGO_INSTANCE_SIGNATURE: find the newest mango socket.
    env = dict(os.environ)
    run_dir = env.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    socks = sorted(glob.glob(f"{run_dir}/mango-*.sock"), key=os.path.getmtime)
    if socks:
        env["MANGO_INSTANCE_SIGNATURE"] = socks[-1]
    try:
        if socks:
            out = subprocess.run(["/run/current-system/sw/bin/mmsg", "get", "focusing-client"],
                                 capture_output=True, text=True, timeout=1, env=env).stdout
            focused = json.loads(out).get("appid", "").lower() in ("steam", "steamwebhelper")
        elif XDOTOOL:
            # X11 window manager (no mango socket): ask X for the focused window's class.
            # This service starts before X, so it has no XAUTHORITY: use the
            # cookie the display manager wrote for the newest session.
            env.setdefault("DISPLAY", ":0")
            cookies = sorted(glob.glob(f"{run_dir}/xauth_*"), key=os.path.getmtime)
            if cookies and "XAUTHORITY" not in env:
                env["XAUTHORITY"] = cookies[-1]
            out = subprocess.run([XDOTOOL, "getactivewindow", "getwindowclassname"],
                                 capture_output=True, text=True, timeout=1, env=env).stdout
            focused = out.strip().lower() in ("steam", "steamwebhelper")
    except (OSError, ValueError, subprocess.SubprocessError, AttributeError):
        pass
    _steam_focus[:] = [focused, now]
    return focused


_seat_owner = [True, 0.0]  # cached answer, when it was taken


def seat_is_mine():
    """Whether this user's session is the active one on seat0. User managers
    linger (one keeps running while another profile has the screen), and a lingering
    gamepad-nav cannot see the active user's Steam, so it kept typing into the
    shared input stack on top of the native pad. Fails open: no loginctl or no
    answer means act as before. Rescanned at most every 1s."""
    now = time.monotonic()
    if now - _seat_owner[1] < 1.0:
        return _seat_owner[0]
    mine = True
    try:
        def show(*args):
            return subprocess.run(["/run/current-system/sw/bin/loginctl", *args],
                                  capture_output=True, text=True, timeout=1).stdout.strip()
        sid = show("show-seat", "seat0", "-p", "ActiveSession", "--value")
        if sid:
            uid = show("show-session", sid, "-p", "User", "--value")
            if uid.isdigit():
                mine = int(uid) == os.getuid()
    except (OSError, subprocess.SubprocessError):
        pass
    _seat_owner[:] = [mine, now]
    return mine


UI_DIR = os.path.join(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "gamepad-nav-ui")
_ui_cache = (0.0, False)


def controller_ui_running():
    """A guikit window that is navigated with the pad (kit.pad_ui, e.g. the
    Emulator Settings app) is open. Started from a Steam tile it looks like a game
    (Steam's reaper runs it), but it wants keys, not raw pad input: it marks
    itself with $XDG_RUNTIME_DIR/gamepad-nav-ui/<pid> while it is open.
    Stale markers (pid gone) are ignored. Rescanned at most every 0.5s."""
    global _ui_cache
    now = time.monotonic()
    if now - _ui_cache[0] < 0.5:
        return _ui_cache[1]
    found = False
    try:
        for name in os.listdir(UI_DIR):
            if name.isdigit() and os.path.exists(f"/proc/{name}"):
                found = True
                break
    except OSError:
        pass
    _ui_cache = (now, found)
    return found


_dialog_cache = (0.0, False)  # when last checked, answer

# Emulator pop-ups that only take keyboard/mouse: Ryujinx's (Avalonia) dialogs,
# e.g. the Controller Applet's "Your current configuration is invalid", open
# as a separate window with this title. While one is up the pad becomes keys
# again, so B (Escape) closes it and the D-pad/A move and press its buttons.
EMU_DIALOG_TITLES = ("ContentDialogOverlayWindow",)


def emulator_dialog_open():
    """A visible emulator dialog window (EMU_DIALOG_TITLES). X11 only, via
    xdotool; rescanned at most every 0.5s."""
    global _dialog_cache
    now = time.monotonic()
    if now - _dialog_cache[0] < 0.5:
        return _dialog_cache[1]
    found = False
    env = dict(os.environ)
    run_dir = env.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    # Same X access as steam_focused(): no mango socket means an X11 WM, and
    # this service starts before X, so DISPLAY and the cookie are filled in.
    if XDOTOOL and not glob.glob(f"{run_dir}/mango-*.sock"):
        env.setdefault("DISPLAY", ":0")
        cookies = sorted(glob.glob(f"{run_dir}/xauth_*"), key=os.path.getmtime)
        if cookies and "XAUTHORITY" not in env:
            env["XAUTHORITY"] = cookies[-1]
        for title in EMU_DIALOG_TITLES:
            try:
                out = subprocess.run([XDOTOOL, "search", "--onlyvisible", "--name", f"^{title}$"],
                                     capture_output=True, text=True, timeout=1, env=env).stdout
            except (OSError, subprocess.SubprocessError):
                continue
            if out.strip():
                found = True
                break
    _dialog_cache = (now, found)
    return found


def game_running():
    """A game owns the pad. Distinct from suppressed(): Steam's own focus also
    suppresses our virtual keyboard, but it must not enable in-game chords."""
    if controller_ui_running() or emulator_dialog_open():
        return False
    return os.path.exists(MARKER) or steam_game_running() or launch_pid_game_running()


def suppressed():
    return (os.environ.get("GAMEPAD_PAUSED") == "1" or game_running()
            or not seat_is_mine() or steam_focused())


# ── device discovery ─────────────────────────────────────────────────────────

def pad_active(pad):
    """Whether this pad needs periodic ticks: a direction held (key repeat),
    the right stick off-centre (pointer motion) or a chord being timed."""
    if desired_dirs(pad) or any(st["on"] for st in pad.dir.values()) or pad.chord_held:
        return True
    if ENABLE_MOUSE and pad.right:
        return any(abs(pad.axes.get(a, 0)) > DEADZONE for a in pad.right)
    return False


# Virtual pads that mirror another pad: Steam Input's (one per real pad, also
# for a Wii Remote bridge) would deliver every press a second time.
MIRROR_PAD_NAMES = ("Microsoft X-Box 360 pad", "Steam Virtual Gamepad")


def is_virtual(path, dev):
    """A uinput device (Steam's pads, Sunshine's, the Wii Remote bridges):
    under /devices/virtual in sysfs, or without a physical path."""
    try:
        real = os.path.realpath(f"/sys/class/input/{os.path.basename(path)}/device")
        if "/devices/virtual/" in real:
            return True
    except OSError:
        pass
    return not getattr(dev, "phys", "")


_not_pads = {}   # path -> ctime of input nodes already found to be no gamepad


def open_pads(known, kb, mouse):
    """Keep `known` to the pads worth reading: every gamepad, physical or
    virtual (a Moonlight stream's, Wii Remote bridges), except Steam's
    mirrors of another pad. Only one of them drives the keyboard and pointer
    at a time (the one used last, see main), so nothing is typed twice; an
    idle receiver dongle that counts as a pad never shuts the others out."""
    physical, virtual = {}, {}
    for path in evdev.list_devices():
        if path in known:
            dev = known[path].dev
        else:
            try:
                stamp = os.stat(path).st_ctime_ns   # a new node (replug) gets a new one
            except OSError:
                continue
            if _not_pads.get(path) == stamp:
                continue
            try:
                dev = InputDevice(path)
            except Exception:
                continue
            if not is_gamepad(dev):
                _not_pads[path] = stamp
                dev.close()
                continue
        if is_virtual(path, dev):
            if dev.name.startswith(MIRROR_PAD_NAMES):
                if path not in known:
                    _not_pads[path] = stamp
                    dev.close()
            else:
                virtual[path] = dev
        else:
            physical[path] = dev
    wanted = {**physical, **virtual}
    for path in list(known):
        if path not in wanted:
            drop_pad(known, path, kb, mouse)
    for path, dev in {**physical, **virtual}.items():
        if path not in wanted:
            if path not in known:
                dev.close()
        elif path not in known:
            known[path] = Pad(dev)
    return known


def significant(pad, ev):
    """An event that means someone is using this pad (not stick noise or a
    release): a button press, the D-pad, a stick past the deadzone or a
    trigger pulled."""
    if ev.type == e.EV_KEY:
        return ev.value == 1
    if ev.type != e.EV_ABS:
        return False
    if pad.dpad and ev.code in pad.dpad:
        return ev.value != 0
    if ev.code in pad.trigger_abs:
        return ev.value >= TRIGGER_ON
    sticks = (pad.left or ()) + (pad.right or ())
    return ev.code in sticks and abs(ev.value) > DEADZONE


def drop_pad(known, path, kb, mouse):
    pad = known.pop(path, None)
    if pad is None:
        return
    try:
        release_pad(pad, kb, mouse)
    except OSError:
        pass
    try:
        pad.dev.close()
    except Exception:
        pass


def cmd_list():
    found = False
    for path in evdev.list_devices():
        try:
            dev = InputDevice(path)
        except Exception:
            continue
        if is_gamepad(dev):
            pad = Pad(dev)
            found = True
            print(f"{path}: {pad.name()}")
            print(f"  left={pad.left} dpad={pad.dpad} right={pad.right} "
                  f"triggers_abs={pad.trigger_abs}")
    if not found:
        print("no gamepads found")


def cmd_probe(path):
    dev = InputDevice(path)
    pad = Pad(dev)
    print(f"{path}: {pad.name()}")
    print(f"  left={pad.left} dpad={pad.dpad} right={pad.right}")
    print(f"  trigger axes={pad.trigger_abs} trigger buttons={pad.trigger_btn}")
    bound = {code for code in KEYMAP if code in pad.keys}
    print(f"  nav buttons present: {len(bound)} of {len(KEYMAP)}")


def main(argv):
    if "--list" in argv:
        cmd_list()
        return 0
    if "--probe" in argv:
        idx = argv.index("--probe")
        cmd_probe(argv[idx + 1])
        return 0

    try:
        kb = make_keyboard()
        mouse = make_mouse()
    except Exception as exc:  # permission/ENOENT: uinput or its group not ready
        print(f"gamepad-nav: cannot create a uinput device: {exc}", file=sys.stderr)
        print("gamepad-nav: need hardware.uinput.enable and the 'uinput' group",
              file=sys.stderr)
        return 2
    known = {}
    active = None   # path of the pad that drives the keyboard and pointer

    last_scan = 0.0
    paused = False
    try:
        while True:
            now = time.monotonic()
            if now - last_scan > 2.0:
                open_pads(known, kb, mouse)
                last_scan = now
            if active not in known:
                active = next(iter(known), None)

            # No pad: nothing to suppress, so skip the mmsg/loginctl/proc
            # probes in suppressed() entirely and just wait for the next scan.
            if not known:
                time.sleep(2.0)
                continue

            ingame = game_running()
            # Anything that stops us reading the pad (a game, Steam's focus,
            # another seat) also drops its button releases. Release every key
            # then and forget the stick/D-pad positions; otherwise a direction
            # held as Big Picture took focus stayed "held", and tick_pad kept
            # sending it (Big Picture scrolled right on its own).
            supp = suppressed()
            if supp and not paused:
                release_all(list(known.values()), kb, mouse)
                for pad in known.values():
                    pad.axes.clear()
                paused = True
            elif not supp and paused:
                paused = False

            # Keep polling while a game owns the pad: only the in-game chords
            # are decoded below, every other event is dropped. The old early
            # sleep skipped select() entirely, so those chords never fired.
            timeout = 0.1 if ingame else (
                0.02 if any(map(pad_active, known.values())) else 5.0)
            fds = [p.dev.fd for p in known.values()]
            ready, _, _ = select.select(fds, [], [], timeout)
            now = time.monotonic()
            pads_by_fd = {p.dev.fd: p for p in known.values()}
            for fd in ready:
                pad = pads_by_fd.get(fd)
                if pad is None:
                    continue
                try:
                    for ev in pad.dev.read():
                        # A game owns the pad: only the in-game chords pass.
                        # Other events stay dropped so no arrows are typed
                        # into the game and Guide is never mirrored as "s".
                        if suppressed() and not (
                                ingame and ev.type == e.EV_KEY
                                and ev.code in GAME_CHORD_BUTTONS):
                            continue
                        # One pad at a time: another one taking over (a
                        # press, a stick pushed) lets go of what the last
                        # one held; until then its events are ignored.
                        path = pad.dev.path
                        if path != active:
                            if not significant(pad, ev):
                                continue
                            if active in known:
                                release_all([known[active]], kb, mouse)
                                known[active].axes.clear()
                            active = path
                        on_event(pad, ev, kb, mouse)
                except OSError:
                    drop_pad(known, pad.dev.path, kb, mouse)
            if active in known:
                if not paused:
                    tick_pad(known[active], kb, mouse, now)
                check_chords(known[active], kb, now)
    finally:
        release_all(list(known.values()), kb, mouse)
        kb.close()
        mouse.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
