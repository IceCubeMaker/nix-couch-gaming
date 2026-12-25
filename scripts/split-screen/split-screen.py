#!/usr/bin/env python3
"""split-screen <nds|3ds> <rom> [players]: local multiplayer on one screen.
split-screen solo <rom>: a DS game for one player in the enhanced emulator;
when a guest joins, `nds` goes on from its state.

One emulator per player, tiled (2 = left/right halves, 3-4 = quadrants), player
N on Steam virtual pad N-1, so a Remote Play Together session that streams the
whole screen gives every guest their own view. Player count defaults to the
number of Steam virtual pads.

* DS: patched melonDS (`--instances N`). Its local wireless only works between
  instances of one process. [InstanceN] in melonDS.toml gets JoystickID N and an
  X-Box 360 mapping.
* 3DS: patched Azahar (`--multiplayer nick@host:port`), one process per player,
  joined to a local azahar-room under the player's name (4-20 characters). Each player gets a copy of the main
  qt-config.ini. Players 2+ also get their own data dir with a fresh NAND, since
  the room refuses two members with the same console ID and a fresh NAND makes
  a new one. Player 1 keeps the real data dir and saves.

Players are named after their Steam accounts: player 1 is the host (Steam's
PersonaName), the others are the Remote Play guests in join order, read from
the status play-together.service keeps. Anything missing, unusable or taken
falls back to PlayerN.

Paths to the emulators and tools come from the wrapper's SPLIT_* variables.
"""
import ctypes
import importlib.util
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import tomllib
import unicodedata
from pathlib import Path

HOME = Path.home()
ROOM_PORT = 24872
STATE = HOME / ".local/share/split-screen"
XDOTOOL = os.environ.get("SPLIT_XDOTOOL", "xdotool")
XPROP = os.environ.get("SPLIT_XPROP", "xprop")


LOG_PATH = None   # ~/.local/share/split-screen/split.log, set on first use


def log(message):
    """stderr (a terminal when run by hand) and a file: under Steam's tiles
    stderr goes nowhere, which made a session that did nothing hard to read."""
    print(f"split-screen: {message}", file=sys.stderr, flush=True)
    global LOG_PATH
    try:
        if LOG_PATH is None:
            LOG_PATH = STATE / "split.log"
        if LOG_PATH.exists() and LOG_PATH.stat().st_size > 200_000:
            LOG_PATH.replace(LOG_PATH.with_suffix(".old"))
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%H:%M:%S')} {message}\n")
    except OSError:
        pass


def load_prep():
    """bigpicture-controller-prep as a module, for its Steam pad and Azahar helpers."""
    spec = importlib.util.spec_from_file_location("prep", os.environ["SPLIT_PREP"])
    prep = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(prep)
    return prep


def load_screens():
    """scripts/split-screen/ds-screens.py as a module: game roles and screen layouts."""
    spec = importlib.util.spec_from_file_location("screens", os.environ["SPLIT_SCREENS"])
    screens = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(screens)
    return screens


# Steam's overlay library (in LD_PRELOAD) drops itself from the environment of
# processes it spawns, so emulators started from here would run without it.
PRELOAD = os.environ.get("LD_PRELOAD", "")


def steam_cmd(argv):
    """argv run with the launcher's original LD_PRELOAD put back (sh, which the
    overlay does not follow, re-exports it)."""
    return [os.environ.get("SPLIT_SH", "/bin/sh"), "-c", 'LD_PRELOAD="$SPLIT_LD_PRELOAD" exec "$@"', "sh", *argv]


def child_env(**extra):
    """Environment for an emulator. It must keep Steam's overlay (see steam_cmd):
    Steam only counts a focused window as the game's if the overlay is loaded in
    it. Without it Steam treated the tiles as Big Picture and kept every pad on
    Big Picture's controls (B = back), so nothing reached the emulators."""
    # SDL pads keep working while split-screen-combine's window has the focus
    env = dict(os.environ, QT_QPA_PLATFORM="xcb", SPLIT_LD_PRELOAD=PRELOAD,
               SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS="1", **extra)
    gl = os.environ.get("SPLIT_GL_LIB")
    if gl:   # the overlay needs libGL.so.1, which isn't on the loader path here
        env["LD_LIBRARY_PATH"] = ":".join(p for p in (env.get("LD_LIBRARY_PATH"), gl) if p)
    for key in [k for k, v in env.items() if k.startswith("XDG_") and not v]:
        del env[key]   # Azahar asserts on an empty XDG_DATA_HOME
    return env


def _die_with_parent():  # preexec_fn: the kernel SIGKILLs this child if the launcher's thread that started it dies
    ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGKILL)   # PR_SET_PDEATHSIG = 1


def spawn(argv, **kwargs):
    """Popen that dies with its launcher (PDEATHSIG fires when the forking
    thread exits, so only processes started from the main thread get it)."""
    if threading.current_thread() is threading.main_thread():
        kwargs["preexec_fn"] = _die_with_parent
    return subprocess.Popen(argv, **kwargs)


# ── Player names ──────────────────────────────────────────────────────────────

def host_name():
    """PersonaName of the most recent account in Steam's loginusers.vdf."""
    try:
        text = (HOME / ".local/share/Steam/config/loginusers.vdf").read_text(errors="replace")
    except OSError:
        return ""
    users = re.findall(r'"\d{17}"\s*\{(.*?)\}', text, re.S)
    def field(block, key):
        m = re.search(rf'"{key}"\s*"([^"]*)"', block)
        return m.group(1) if m else ""
    recent = [u for u in users if field(u, "MostRecent") == "1"] or users
    return field(recent[0], "PersonaName") if recent else ""


def steam_remote_play_guests():
    """Guests invited through Steam's own overlay (Steam's API lists them, in
    join order; play-together cannot see those sessions). scripts/steam-remote-
    play-guests.py asks the running Steam client; its LD_PRELOAD (the overlay
    injected into the game) has to stay out of its way."""
    tool = os.environ.get("SPLIT_RP_GUESTS")
    if not tool:
        return []
    env = {k: v for k, v in os.environ.items() if k != "LD_PRELOAD"}
    try:
        out = subprocess.run([tool], capture_output=True, text=True, timeout=5, env=env).stdout
        guests = json.loads(out.strip().splitlines()[-1]).get("guests") or []
    except (OSError, ValueError, IndexError, subprocess.TimeoutExpired):
        return []
    return [g.get("name", "") for g in guests if g.get("name")]


def guest_names():
    """Connected Remote Play guests with a controller, in join order."""
    names = steam_remote_play_guests()
    if names:
        return names
    status = None
    path = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "play-together/status.json"
    try:
        if time.time() - path.stat().st_mtime < 60:
            status = json.loads(path.read_text())
    except (OSError, ValueError):
        pass
    if status is None:   # not hosting through the service: ask once, briefly
        try:
            out = subprocess.run(["/run/current-system/sw/bin/play-together", "status"], capture_output=True, text=True, timeout=4).stdout
            status = json.loads(out.strip().splitlines()[-1])
        except (OSError, ValueError, IndexError, subprocess.TimeoutExpired):
            return []
    guests = [g for g in status.get("guests") or [] if g.get("controller", True)]
    return [g.get("name", "") for g in sorted(guests, key=lambda g: g.get("joined", 0))]


try:
    import wordninja    # English word frequencies, for names written as one word
except ImportError:
    wordninja = None


def name_parts(word):
    """Capitalised parts and digit runs, run-together lowercase words split by
    wordninja ("Pizzaman" -> Pizza, man; "darksoulsfan" -> dark, souls, fan)."""
    parts = []
    for part in re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+|[^A-Za-z\d]+", word) or [word]:
        if wordninja and len(part) > 4 and part.isascii() and part.isalpha():
            split = wordninja.split(part)
            if "".join(split) == part:   # it drops nothing here, but be sure
                parts += split
                continue
        parts.append(part)
    return parts


def fit(name, max_len):
    """Shorten to whole words, inside a word to whole parts (name_parts):
    "Couch Guest" -> "Couch", "RedFoxRunner" -> "RedFox", "Pizzaman1234" ->
    "Pizzaman" for the DS's 10; cut only when even the first part is too long."""
    name = " ".join(name.split())
    if len(name) <= max_len:
        return name
    kept = ""
    for word in name.split(" "):
        for i, part in enumerate(name_parts(word)):
            sep = " " if i == 0 and kept else ""
            if len(kept) + len(sep) + len(part) > max_len:
                return kept or name[:max_len]
            kept += sep + part
    return kept


def player_names(n, clean, max_len, min_len=1):
    """n names: Steam names cleaned by `clean`, PlayerN where unusable or taken."""
    raw = [host_name()] + guest_names()
    names, seen = [], set()
    for i in range(n):
        name = fit(clean(raw[i]), max_len) if i < len(raw) else ""
        if len(name) < min_len or name.lower() in seen:
            name = f"Player{i + 1}"
        seen.add(name.lower())
        names.append(name)
    return names


def room_nick(name):
    """azahar-room only takes ^[ a-zA-Z0-9._-]{4,20}$ (accents become base letters)."""
    name = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode()
    name = re.sub(r"[^ a-zA-Z0-9._-]", "", name).strip()
    return name if len(name) >= 4 else ""


# ── Window tiling (X11, openbox) ─────────────────────────────────────────────

def xdo(*args):
    # A timeout because some xdotool calls block until a window manager reacts
    # (windowactivate --sync with none running waits forever) and the launcher
    # must never hang on one of them.
    try:
        return subprocess.run([XDOTOOL, *map(str, args)], capture_output=True, text=True,
                              timeout=10).stdout.split()
    except subprocess.TimeoutExpired:
        log(f"xdotool {' '.join(map(str, args))}: timed out")
        return []


def screen_layout(system, rom, n):
    """{(player, "top"|"bottom"): (x, y, w, h)} for this game's role, and the
    players whose two screens are apart (they get name labels)."""
    screens = load_screens()
    role = screens.role_for(system, rom)
    w, h = map(int, xdo("getdisplaygeometry"))
    if system == "nds" and WIDEMELON:
        rects, _ = screens.wide_layout(role, screens.wide_for(system, rom), n, w, h)
    else:
        rects = screens.layout("ds" if system == "nds" else "3ds", role, n, w, h)
    log(f"layout: {role}, {n} player(s)")
    return {(p, scr): (x, y, rw, rh) for p, scr, x, y, rw, rh in rects}, screens.apart(rects)


def framed(rects, n):
    """With 2+ players every screen gets a frame in its player's colour: the
    backdrop draws the screen's area in that colour and the window goes inside
    it, `b` pixels in. Returns (window rects, frames for the backdrop)."""
    if n < 2:
        return rects, []
    h = int(xdo("getdisplaygeometry")[1])
    b = max(3, round(h * 0.004))   # 4 px at 1080p
    inner = {k: (x + b, y + b, w - 2 * b, rh - 2 * b) for k, (x, y, w, rh) in rects.items()}
    frames = [{"x": x, "y": y, "w": w, "h": rh, "role": LABEL_ROLES[p % 4]}
              for (p, _), (x, y, w, rh) in sorted(rects.items())]
    return inner, frames


LABEL_ROLES = ("error", "info", "warn", "accent")   # player 1-4: red, cyan, yellow, pink (ok/mint is too close to cyan on a TV)


def start_labels(rects, apart, names):
    """Name chips (guikit, tools/split-screen/labels-gui.py) next to every
    screen (outside it where there is room, ds-screens label_spots), once any
    player's screens are apart; None if nobody's are."""
    # Everyone, once anyone's screens are apart: a pair that merely touches
    # (a top next to a column of gathered bottoms) is just as easy to misread.
    if not apart:
        return None
    w, h = map(int, xdo("getdisplaygeometry"))
    scale = h / 1080
    # a guikit chip: ~9 px per character plus padding at 1080p
    sizes = {k: (int((9 * len(names[k[0]]) + 26) * scale), int(24 * scale)) for k in rects}
    spots = load_screens().label_spots([(p, scr, *r) for (p, scr), r in sorted(rects.items())], sizes, w, h)
    spec = [{"text": names[p], "role": LABEL_ROLES[p % 4], "x": x, "y": y, "inside": inside}
            for (p, _), (x, y, inside) in sorted(spots.items())]
    path = STATE / "labels.json"
    path.write_text(json.dumps(spec))
    env = {k: v for k, v in os.environ.items() if k != "LD_PRELOAD"}
    try:
        proc = spawn([os.environ.get("SPLIT_LABELS", "split-screen-labels"), str(path)], env=env,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError as err:
        log(f"no labels: {err}")
        return None
    deadline = time.time() + 10   # unfocusable like the backdrop: raise them over the screens
    while time.time() < deadline and len(xdo("search", "--onlyvisible", "--name", "^split-screen label$")) < len(spec):
        time.sleep(0.3)
    OURS["labels"] = xdo("search", "--onlyvisible", "--name", "^split-screen label$")
    for wid in OURS["labels"]:
        xdo("windowraise", wid)
    if OURS["combine"]:
        combine_spec()
    return proc


# Our windows, bottom to top: the backdrop, the screens, the labels; and
# split-screen-combine's window once it shows them all.
OURS = {"backdrop": None, "screens": [], "labels": [], "dialogs": [], "combine": None}


def keep_stacked():
    """Big Picture raises itself over the backdrop once the game has started
    (seen on the donor tile: Steam's page showed between the screens, frames
    hidden). While one of our windows has focus, put ours back on top. Not
    while Steam has focus, so its Guide menu stays usable."""
    while True:
        time.sleep(2)
        combine = OURS["combine"]
        back = combine or OURS["backdrop"]
        ours = [w for w in (OURS["backdrop"], *OURS["screens"], *OURS["labels"], combine) if w]
        active = xdo("getactivewindow")
        if not back or not active or active[0] not in ours:
            continue
        out = subprocess.run([XPROP, "-root", "_NET_CLIENT_LIST_STACKING"], capture_output=True, text=True).stdout
        stack = [str(int(h, 16)) for h in re.findall(r"0x[0-9a-fA-F]+", out)]
        if back not in stack:
            continue
        # by title: xdotool search does not find Big Picture's window
        above = [w for w in stack[stack.index(back) + 1:] if w not in ours]
        if any(" ".join(xdo("getwindowname", w)) == "Steam Big Picture Mode" for w in above):
            for wid in ([combine] if combine else ours):
                xdo("windowraise", wid)
            if combine:
                xdo("windowactivate", combine)


# ── One window for Steam ──────────────────────────────────────────────────────
# split-screen-combine (tools/split-screen/combine.c) draws our windows into
# one fullscreen window: Steam's in-game overlay only works in a window it
# tracks (made by XCreateWindow, frames through glXSwapBuffers), which the
# emulators' Qt windows never are, so with it the Guide menu, invites and
# Remote Play's capture cover the whole screen. The emulators keep running
# under it and read their pads in the background (child_env).

def combine_spec():
    """The windows to show, bottom to top (split-screen-combine re-reads it)."""
    path = STATE / "combine.txt"
    path.parent.mkdir(parents=True, exist_ok=True)
    ids = [OURS["backdrop"], *OURS["screens"], *OURS["labels"], *OURS["dialogs"]]
    tmp = path.with_suffix(".tmp")
    tmp.write_text("".join(f"{int(w):#x}\n" for w in ids if w))
    tmp.replace(path)
    return path


def start_combine():
    """split-screen-combine over the placed windows, focused; None when it is
    not installed or does not come up (the windows then show as they are)."""
    exe = os.environ.get("SPLIT_COMBINE")
    if not exe:
        return None
    path = combine_spec()
    try:
        proc = spawn(steam_cmd([exe, str(path)]), env=child_env(),
                                stdout=subprocess.DEVNULL, stderr=open(STATE / "combine.log", "w"))
    except OSError as err:
        log(f"no combined window: {err}")
        return None
    wid = wait_window(timeout=10, pid=str(proc.pid), name="^split-screen$")
    if not wid:
        log("split-screen-combine did not open its window")
        stop([proc])
        return None
    OURS["combine"] = wid
    xdo("windowactivate", wid)
    return proc


def focus_combine():
    """Back to the combined window once everything is placed: the emulators'
    windows take the focus as they open."""
    if OURS["combine"]:
        combine_spec()
        xdo("windowactivate", OURS["combine"])


# ── Emulator dialogs ──────────────────────────────────────────────────────────
# Azahar asks for text (the 3DS software keyboard: names, nicknames) and Miis in
# Qt dialogs of its own. Under split-screen-combine they would open unseen, and
# the pads drive the game, not dialogs.
#
# A text dialog gets the on-screen keyboard of *its own player* (tools/split-
# screen/keyboard-gui.py) on that player's bottom screen, driven by that
# player's pad: a Remote Play guest's pad input is all that reaches the host,
# so Steam's keyboard (which opens on the host's screen, for the host's
# keyboard) could never be used by a guest. What the keyboard writes is typed
# into the dialog and confirmed with Return. Mii dialogs keep gamepad-nav's
# pad-as-keys marker instead (its own buttons, by pad).
PAD_UI_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "gamepad-nav-ui"


def is_dialog(wid):
    out = subprocess.run([XPROP, "-id", str(wid), "_NET_WM_WINDOW_TYPE"], capture_output=True, text=True).stdout
    return "_NET_WM_WINDOW_TYPE_DIALOG" in out


def pad_keys(on):
    """gamepad-nav's marker: pads become keys (arrows, Enter, Escape) while set."""
    marker = PAD_UI_DIR / str(os.getpid())
    try:
        if on:
            PAD_UI_DIR.mkdir(parents=True, exist_ok=True)
            marker.touch()
        else:
            marker.unlink(missing_ok=True)
    except OSError:
        pass


def type_into(wid, text):
    """Put text in the dialog's field and confirm it, as if typed (X events).
    X focus only: windowactivate waits for a window manager and blocks when
    there is none."""
    xdo("windowfocus", wid)
    time.sleep(0.2)
    xdo("key", "--clearmodifiers", "ctrl+a")
    if text:
        xdo("type", "--delay", "30", "--", text)
    xdo("key", "Return")


def handle_dialog(wid, player, state):
    """One Azahar dialog, until it closes (runs in watch_dialogs' thread).
    state is that player's layout right now: top/bottom screen rects, name,
    colour role and pad event path."""
    title = " ".join(xdo("getwindowname", wid))
    log(f"dialog: {title!r}")
    geo = xdo("getwindowgeometry", "--shell", wid)
    size = dict(g.split("=", 1) for g in geo if "=" in g)
    dw, dh = int(size.get("WIDTH", 400)), int(size.get("HEIGHT", 150))
    tx, ty, tw, th = state["top"]
    xdo("windowmove", wid, max(0, tx + (tw - dw) // 2), max(0, ty + (th - dh) // 2))
    OURS["dialogs"].append(wid)
    keyboard = out = kwin = None
    try:
        if "mii" in title.lower():   # its own buttons, by pad
            pad_keys(True)
            combine_spec()
            xdo("windowactivate", wid)
            while xdo("getwindowname", wid):
                time.sleep(0.5)
            return

        exe = os.environ.get("SPLIT_KEYBOARD")
        if not exe:
            log(f"dialog: no SPLIT_KEYBOARD set, player {player + 1} cannot type")
        out = STATE / f"keyboard-p{player + 1}.txt"
        out.unlink(missing_ok=True)
        if exe:
            bx, by, bw, bh = state["bottom"]
            env = {k: v for k, v in os.environ.items() if k != "LD_PRELOAD"}
            argv = [exe, "--x", str(bx), "--y", str(by), "--w", str(bw), "--h", str(bh),
                    "--out", str(out), "--role", state["role"], "--max", "20",
                    "--hint", "Enter text", "--name", state["name"] or f"Player {player + 1}"]
            if state["pad"]:
                argv += ["--pad", state["pad"]]
            log(f"dialog: keyboard for player {player + 1} at {bx},{by} {bw}x{bh}"
                + (f" on {state['pad']}" if state["pad"] else " (no pad)"))
            keyboard = spawn(argv, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            kwin = wait_window(timeout=10, pid=str(keyboard.pid), name="^split-screen keyboard$")
            log(f"dialog: keyboard window {'found' if kwin else 'did not appear'}")
            if kwin:
                OURS["dialogs"].append(kwin)
            combine_spec()
            if kwin:
                xdo("windowraise", kwin)
        # The dialog keeps the X focus while its keyboard is up, so nothing else
        # steals what is typed; it closes by itself once the text is confirmed.
        while keyboard is not None and keyboard.poll() is None and xdo("getwindowname", wid):
            time.sleep(0.3)
            if xdo("getwindowfocus") != [str(wid)]:
                xdo("windowfocus", wid)
        if keyboard is not None:
            log(f"dialog: keyboard exit {keyboard.poll()}, text "
                + (repr(out.read_text(encoding='utf-8')) if out.exists() else 'none'))
        if keyboard is not None and keyboard.poll() == 0 and out.exists():
            if xdo("getwindowname", wid):
                type_into(wid, out.read_text(encoding="utf-8"))
                log("dialog: text typed into the dialog")
            else:
                log("dialog: it closed before the text could be typed")
        while xdo("getwindowname", wid):   # until Azahar closes it
            time.sleep(0.5)
    finally:
        if keyboard is not None:
            stop([keyboard])
        if kwin in OURS["dialogs"]:
            OURS["dialogs"].remove(kwin)
        if wid in OURS["dialogs"]:
            OURS["dialogs"].remove(wid)
        if not OURS["dialogs"]:
            pad_keys(False)
        combine_spec()
        focus_combine()


def watch_dialogs(pids, state):
    """Daemon thread: a dialog window of any player -> handle_dialog, with that
    player's current layout (they change when someone joins or leaves)."""
    handled = set()
    while True:
        time.sleep(1)
        for player, pid in enumerate(pids()):
            for wid in xdo("search", "--all", "--onlyvisible", "--pid", str(pid), "--name", "."):
                if wid in handled or wid in OURS["screens"] or not is_dialog(wid):
                    continue
                handled.add(wid)
                threading.Thread(target=handle_dialog, args=(wid, player, state(player)),
                                 daemon=True).start()


def sound_env(combine):
    """Environment for the emulator that plays the sound. Steam's Remote Play
    records only streams of the process owning the focused game window
    (checked with test streams: one tagged with split-screen-combine's pid went
    to its SteamProcessRecording sink, one tagged with Azahar's did not), so the
    stream claims the combined window's process. PulseAudio clients take
    PULSE_PROP_OVERRIDE (PULSE_PROP would not replace the pid libpulse sets); SDL is kept on its PulseAudio backend (as for Gopher64: SDL's
    native PipeWire stream ignores it)."""
    if not combine:
        return {}
    return {"PULSE_PROP_OVERRIDE": f"application.process.id={combine.pid}", "SDL_AUDIO_DRIVER": "pulseaudio"}


def start_backdrop(frames=()):
    """The panel behind the screens with the players' frames (labels-gui.py --backdrop)."""
    env = {k: v for k, v in os.environ.items() if k != "LD_PRELOAD"}
    path = STATE / "frames.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(list(frames)))
    try:
        proc = spawn([os.environ.get("SPLIT_LABELS", "split-screen-labels"), "--backdrop", str(path)], env=env,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError as err:
        log(f"no backdrop: {err}")
        return None
    # It never takes focus, so openbox maps it under Big Picture: raise it.
    wid = wait_window(timeout=10, name="^split-screen backdrop$")
    if wid:
        xdo("windowraise", wid)
        if not OURS["backdrop"]:
            threading.Thread(target=keep_stacked, daemon=True).start()
        OURS["backdrop"] = wid
    return proc


def stop(procs):
    """TERM, then KILL what is left after 2 s (Azahar ignores TERM)."""
    procs = [p for p in procs if p is not None]
    for proc in procs:
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
    for proc in procs:
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()


def place_all(find, rects, passes=(0, 1, 2), timeout=12):
    """Move every screen window into its rect; returns where they actually are
    (the labels are drawn from that, so they sit next to the real windows even
    if an emulator resisted). Emulators re-create or resize their windows while
    the game boots, so each pass looks them up again, and a pass that found
    every window ends it (a settled session moves them once, not three times)."""
    placed = {}
    for n_pass, delay in enumerate(passes):
        time.sleep(delay)
        missing = 0
        for (p, scr), rect in sorted(rects.items()):
            wid = find(p, scr, timeout if n_pass == 0 else 2)
            if not wid:
                missing += 1
                if n_pass == 0:
                    log(f"no {scr} window for player {p + 1}")
                continue
            place(wid, rect)
            geo = dict(g.split("=", 1) for g in xdo("getwindowgeometry", "--shell", wid) if "=" in g)
            try:
                placed[(p, scr)] = (int(geo["X"]), int(geo["Y"]), int(geo["WIDTH"]), int(geo["HEIGHT"]))
            except (KeyError, ValueError):
                placed[(p, scr)] = rect
        if not missing:
            break
    return placed


def wait_window(timeout=60, **match):
    """First visible window by --pid or --name, or None."""
    args = ["search", "--all", "--onlyvisible"]   # --all: every condition, not any
    for key, value in match.items():
        args += [f"--{key}", value]
    deadline = time.time() + timeout
    while time.time() < deadline:
        found = xdo(*args)
        if found:
            return found[-1]
        time.sleep(0.5)
    return None


def place(wid, rect):
    """Undecorated (motif hints, which openbox honours) and moved into its tile."""
    x, y, w, h = rect
    subprocess.run([XPROP, "-id", wid, "-f", "_MOTIF_WM_HINTS", "32c",
                    "-set", "_MOTIF_WM_HINTS", "2, 0, 0, 0, 0"], capture_output=True)
    xdo("windowsize", wid, w, h)
    xdo("windowmove", wid, x, y)
    xdo("windowraise", wid)   # over the backdrop
    if wid not in OURS["screens"]:
        OURS["screens"].append(wid)
        if OURS["combine"]:
            combine_spec()


# ── Saves ─────────────────────────────────────────────────────────────────────
# The host (player 1) always plays on their real save, the one single player
# uses. Guests follow the game's "saves" setting (assets/ds-games.tsv): "own"
# keeps a save per Steam name in GUEST_SAVES, "copy" hands them a copy of the
# host's save each session and throws it away afterwards. A guest without a
# Steam name (PlayerN) always gets a copy. Each session first backs up the
# host's save to BACKUPS (the newest KEEP_BACKUPS sessions are kept).

GUEST_SAVES = STATE / "saves"
BACKUPS = STATE / "backups"
KEEP_BACKUPS = 30


def steam_names(n):
    """Player i's Steam name (host first, then guests in join order), or None."""
    raw = [host_name()] + guest_names()
    return [(raw[i].strip() or None) if i < len(raw) else None for i in range(n)]


def dir_name(name):
    return re.sub(r"[^\w .@+-]", "_", name).strip(" .") or "_"


def backup(src, label):
    """Copy a file or directory into a new timestamped backup; prune old ones."""
    if not src.exists():
        return
    dest = BACKUPS / f"{time.strftime('%Y%m%d-%H%M%S')}-{label}"
    dest.mkdir(parents=True, exist_ok=True)
    if src.is_dir():
        shutil.copytree(src, dest / src.name, dirs_exist_ok=True)
    else:
        shutil.copy2(src, dest / src.name)
    for old in sorted(BACKUPS.iterdir())[:-KEEP_BACKUPS]:
        shutil.rmtree(old, ignore_errors=True)


def guest_mode(mode, name):
    return "own" if mode == "own" and name else "copy"


# ── DS: melonDS ───────────────────────────────────────────────────────────────

# melonDS joystick values: low 16 bits a raw button (0xFFFF = none) or
# 0x100 | hat << 4 | direction (1 up, 2 right, 4 down, 8 left); an axis adds
# 0x10000 | axis << 24 | direction << 20 (0 positive, 1 negative).
NONE = 0xFFFF


def axis(n, negative):
    return 0x10000 | n << 24 | (1 if negative else 0) << 20


# Raw ids of the X-Box 360 layout; faces by label, as in the other emulators.
MELONDS_PAD = {
    # By position like a Nintendo pad (right = A, bottom = B, top = X, left = Y),
    # in Steam's raw numbering (A0 B1 X2 Y3 LB4 RB5 Back6 Start7); as for 3DS
    # (bigpicture-controller-prep's AZAHAR_STEAM_LAYOUT).
    "A": 1, "B": 0, "X": 3, "Y": 2, "L": 4, "R": 5, "Select": 6, "Start": 7,
    "Up": 0x101 | axis(1, True), "Right": 0x102 | axis(0, False),
    "Down": 0x104 | axis(1, False), "Left": 0x108 | axis(0, True),
}
# Steam's "Use Nintendo Button Layout" already passes a Nintendo pad on by its
# letters (its A arrives as A): by position it would be swapped a second time.
MELONDS_LETTERS = {"A": 0, "B": 1, "X": 2, "Y": 3}


def nintendo_pad(devices=Path("/proc/bus/input/devices")):
    """Is a Nintendo pad connected (also one that comes with a Moonlight stream)?"""
    try:
        blocks = devices.read_text(errors="replace").split("\n\n")
    except OSError:
        return False
    return any("Vendor=057e" in b and re.search(r"^H: Handlers=.*\bjs\d", b, re.M) for b in blocks)


def toml_value(value):
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, list):
        return "[" + ", ".join(toml_value(v) for v in value) + "]"
    return '"' + str(value).replace("\\", "\\\\").replace('"', '\\"') + '"'


def toml_dump(data, prefix=""):
    """Enough TOML for melonDS.toml: nested tables of scalars."""
    lines = [f"{k} = {toml_value(v)}" for k, v in data.items() if not isinstance(v, dict)]
    for key, value in data.items():
        if isinstance(value, dict):
            name = f"{prefix}{key}"
            lines += ["", f"[{name}]", toml_dump(value, name + ".")]
    return "\n".join(line for line in lines if line is not None)


# player windows are titled "[p1:w1] ..."; the wide one puts its name first
TITLE = "^(MultiMelon . )?"


def wait_instance(proc, i, present, timeout=15):
    """Wait until melonDS instance i (0-based; its windows are "[p<i+1>:w...]")
    has a window (present) or none left; False on timeout or exit."""
    deadline = time.time() + timeout
    while time.time() < deadline and proc.poll() is None:
        found = xdo("search", "--all", "--onlyvisible", "--pid", str(proc.pid), "--name", rf"{TITLE}\[p{i + 1}:w")
        if bool(found) == present:
            return True
        time.sleep(0.15)
    return False


def wait_settled(path, quiet=0.6, timeout=5):
    """Wait until path's size and mtime stop changing for `quiet` seconds (a
    save still being written), at most `timeout` seconds."""
    def stamp():
        try:
            st = path.stat()
            return st.st_size, st.st_mtime_ns
        except OSError:
            return None
    deadline = time.time() + timeout
    last, since = stamp(), time.time()
    while time.time() < deadline:
        time.sleep(0.15)
        now = stamp()
        if now != last:
            last, since = now, time.time()
        elif time.time() - since >= quiet:
            return True
    return False


# melonDS with widescreen and the right stick as a stylus (packages/widemelon),
# used instead of plain melonDS when the module sets it.
WIDEMELON = os.environ.get("SPLIT_WIDEMELON", "")


def widemelon_env(rom):
    """Its picture width is fixed for the whole process and shared by every
    player, so it always starts wide; each window crops it to its own shape
    (screen layout "overlay"), and players join without a restart."""
    screens = load_screens()
    wide = screens.wide_for("nds", rom)
    return {
        "WIDEMELON_VIEW_WIDTH": str(256 if wide == "off" else screens.WIDE_WIDTH),
        "WIDEMELON_WIDE_SCREEN": "top" if wide == "off" else wide,
        "WIDEMELON_SCALE": "4",
        # one render thread for the whole program: not with several windows
        "WIDEMELON_GLTHREAD": "0",
    }


# ── DS alone: the enhanced emulator ───────────────────────────────────────────
# One player gets packages/widemelon with the whole look (widescreen, rounded
# models, cel shading, sun shadows, 60 fps in-between pictures). Several players
# keep plain melonDS, which does the wireless between them. When a guest joins,
# padwatch (play-together) ends this session with SIGTERM and starts the tile
# again, now with two pads: this one writes its state first, and run_nds goes on
# from it as player 1. Both emulators read the same states.

HANDOFF = STATE / "nds" / "handoff.mln"
HANDOFF_GAME = HANDOFF.with_suffix(".rom")
RESTARTING = HOME / ".cache/play-together/restart"   # touched before padwatch's SIGTERM

SOLO_LOOK = {
    "WIDEMELON_SCALE": "8", "WIDEMELON_GLTHREAD": "0", "WIDEMELON_BACKDROP": "0",
    "WIDEMELON_TEXTURES": "xbr4", "WIDEMELON_PAINT": "4", "WIDEMELON_SOFT": "1.2", "WIDEMELON_CRISP": "1",
    "WIDEMELON_SMOOTH": "1", "WIDEMELON_SMOOTH2D": "1",
    "WIDEMELON_AO": "1", "WIDEMELON_SUN": "0.8", "WIDEMELON_RIM": "1",
    "WIDEMELON_ROUND": "0.9", "WIDEMELON_PUFF": "1",
    "WIDEMELON_FRAMES": "1", "WIDEMELON_JOIN": "1", "WIDEMELON_CORNER": "tr",
    "WIDEMELON_MIST": "0.8", "WIDEMELON_LENS": "1",   # far things paler, blur outside the sharp range
    "WIDEMELON_MOOD": "1",   # three of the scene's colours laid over it, very wide and faint
    "WIDEMELON_WATER": "1",   # water glitters
    "WIDEMELON_KEEP": "2",  # things up to this far outside the picture stay in the scene, for their shadows
    "WIDEMELON_GRADE": "1", "WIDEMELON_GLOW": "1",   # colours, glow (WIDEMELON_STRONG: deeper sun shadows, too dark for most)
}


def take_handoff(rom):
    """The state a solo session of this game left a moment ago, or None."""
    try:
        fresh = time.time() - HANDOFF.stat().st_mtime < 90
        same = HANDOFF_GAME.read_text() == str(rom)
    except OSError:
        return None
    if not (fresh and same):
        HANDOFF.unlink(missing_ok=True)
        return None
    state = HANDOFF.with_suffix(".now")
    HANDOFF.replace(state)   # once only: a later start is a new game
    return state


def hand_over(proc, rom):
    """Ask the emulator for its state; True once it is there. padwatch kills
    what is left after 2 s, so this gives up before that."""
    HANDOFF.unlink(missing_ok=True)
    HANDOFF_GAME.write_text(str(rom))
    proc.send_signal(signal.SIGHUP)
    deadline = time.time() + 1.5
    while time.time() < deadline and proc.poll() is None:
        if HANDOFF.exists():
            return True
        time.sleep(0.02)
    return False


def fall_back(rom, why):
    """This tile again, on the usual single-player emulator."""
    log(f"solo: {why}; starting the usual emulator instead")
    launcher = "/run/current-system/sw/bin/bigpicture-retroarch"
    os.execve(launcher, [launcher, "nds", str(rom)],
              dict(os.environ, DS_NO_SOLO="1", LD_PRELOAD=PRELOAD))


def run_solo(rom, prep):
    screens = load_screens()
    role = screens.role_for("nds", rom)
    wide = screens.wide_for("nds", rom)
    config_home = STATE / "solo"
    cfg_path = config_home / "WideMelon" / "melonDS.toml"
    cfg = tomllib.loads(cfg_path.read_text()) if cfg_path.exists() else {}
    states = STATE / "nds"
    states.mkdir(parents=True, exist_ok=True)
    host_save = HOME / ".config/retroarch/saves/melonDS" / f"{Path(rom).stem}.sav"
    host_save.parent.mkdir(parents=True, exist_ok=True)
    backup(host_save, "nds")

    def ds_name(value):
        return re.sub(r"[^\x20-\x7e\xa0-\xff]", "", value).strip()

    inst = cfg.setdefault("Instance0", {})
    for key in ("SavestatePath", "CheatFilePath"):
        inst[key] = str(states)
    inst["SaveFilePath"] = str(host_save.parent)
    inst["JoystickID"] = 0
    inst.setdefault("Firmware", {}).update(OverrideSettings=True, Username=player_names(1, ds_name, 10)[0])
    inst["Joystick"] = dict(MELONDS_PAD, **(MELONDS_LETTERS if nintendo_pad() else {}))
    stylus = screens.stylus_for("nds", rom)
    inst["JoystickStylus"] = stylus != "off"
    inst["JoystickWalk"] = stylus == "walk"
    if stylus == "walk":   # the left stick walks; the D-pad stays the D-pad
        inst["Joystick"].update({k: v & 0xFFFF for k, v in MELONDS_PAD.items() if k in ("Up", "Down", "Left", "Right")})
    # one window: the screen the game is played on, the other in its corner
    win = inst.setdefault("Window0", {})
    win.update(Enabled=True, ScreenLayout=4, ScreenSizing=0, ScreenSwap=role in ("touch", "extended"),
               ShowOSD=False, IntegerScaling=False)
    win.pop("Geometry", None)
    inst.setdefault("Window1", {})["Enabled"] = False
    cfg["PauseLostFocus"] = False   # split-screen-combine has the focus
    cfg.setdefault("JIT", {})["Enable"] = True   # off by default, and too slow for 60 fps then
    cfg.setdefault("Emu", {}).update(DirectBoot=True, ReduceSlowdown=False)
    cfg.setdefault("Screen", {}).update(UseGL=True, MotionSmoothing=False)
    cfg.setdefault("WideMelon", {})["BattleLayout"] = False
    td = cfg.setdefault("3D", {})
    td["Renderer"] = 1
    td.setdefault("GL", {})["ScaleFactor"] = 8
    cfg_path.parent.mkdir(parents=True, exist_ok=True)
    cfg_path.write_text(toml_dump(cfg) + "\n")

    env = {**SOLO_LOOK, "XDG_CONFIG_HOME": str(config_home), "MELONDS_HANDOFF": str(HANDOFF),
           "WIDEMELON_VIEW_WIDTH": str(256 if wide == "off" else screens.WIDE_WIDTH),
           "WIDEMELON_WIDE_SCREEN": "top" if wide == "off" else wide}
    camera = screens.camera_for("nds", rom)
    if camera == "auto":
        env["WIDEMELON_CAMERA"] = "auto"
    elif camera:
        env["WIDEMELON_DEPTH"], env["WIDEMELON_TILT"] = (str(v) for v in camera)

    backdrop = start_backdrop()
    combine = start_combine()   # Steam's overlay and Remote Play see this one window
    proc = None
    started = time.time()
    failed = None
    try:
        # The combined window has Steam's overlay. With a second one in the emulator, whose
        # window nobody sees, the two open and close against each other.
        settings = child_env(MELONDS_NO_MENUBAR="1", **env, **sound_env(combine))
        if combine:
            settings["SPLIT_LD_PRELOAD"] = ":".join(p for p in PRELOAD.split(":") if "gameoverlayrenderer" not in p)
        proc = spawn(steam_cmd([os.environ["SPLIT_SOLO"], str(rom)]), env=settings)
        wid = None
        while not wid and proc.poll() is None and time.time() - started < 20:
            wid = wait_window(timeout=1, pid=str(proc.pid), name="MultiMelon")
        if not wid:
            failed = "no window"
        else:
            w, h = (int(v) for v in xdo("getdisplaygeometry"))
            place(wid, (0, 0, w, h))
            focus_combine()
            log(f"solo: {Path(rom).stem} ({role}, wide {wide}, stylus {stylus}, camera {camera or 'off'})")
            while proc.poll() is None:
                time.sleep(0.3)
            if proc.returncode not in (0, -signal.SIGTERM) and time.time() - started < 15:
                failed = f"ended with {proc.returncode} after {time.time() - started:.0f} s"
        return proc.returncode or 0
    except SystemExit:   # SIGTERM: a guest joined, or the game is being closed
        if proc and proc.poll() is None and RESTARTING.exists():
            began = time.time()
            done = hand_over(proc, rom)
            log(f"solo: state {'saved' if done else 'NOT saved'} for split screen after {time.time() - began:.2f} s")
            if done:
                proc.kill()   # its save is in the state; a slow exit would run into padwatch's SIGKILL
        raise
    finally:
        stop([proc, backdrop, combine])
        if failed:
            fall_back(rom, failed)


def run_nds(rom, n, prep):
    """DS session that follows the pads: a guest joining gets another melonDS
    instance in the running process (SIGUSR1) and everyone's screens move to
    the new layout; one leaving closes the last player's instance (SIGUSR2).
    The game itself never restarts (padwatch used to relaunch the whole
    session on every join or leave).

    Limit: instances are only added or closed at the end. When a guest who
    is not the last one leaves, the last instance closes anyway; instance N
    keeps Steam pad N, so a guest whose pad moves up a slot carries on in the
    leaver's screen and session save, and "own" saves are copied back per
    instance (to the guest it was started for), not per guest."""
    # the wide one keeps its melonDS.toml in WideMelon/; not the user's own copy of it
    config_home = STATE / "widemelon" if WIDEMELON else HOME / ".config"
    cfg_path = config_home / ("WideMelon" if WIDEMELON else "melonDS") / "melonDS.toml"
    cfg = tomllib.loads(cfg_path.read_text()) if cfg_path.exists() else {}
    saves = STATE / "nds"
    saves.mkdir(parents=True, exist_ok=True)
    cfg.setdefault("Instance0", {})

    def ds_name(value):
        # the DS font has Latin-1 at most; anything else would show as boxes
        return re.sub(r"[^\x20-\x7e\xa0-\xff]", "", value).strip()

    names = player_names(n, ds_name, 10)
    log(f"players: {', '.join(names)}")
    rects, apart = screen_layout("nds", rom, n)
    windows, frames = framed(rects, n)
    # Saves: player 1 on the host's RetroArch save (same file name and format
    # as melonDS's), guests on session copies (melonDS adds ".2", ".3", ...).
    stem = Path(rom).stem
    host_save = HOME / ".config/retroarch/saves/melonDS" / f"{stem}.sav"
    host_save.parent.mkdir(parents=True, exist_ok=True)
    session = saves / "session"
    shutil.rmtree(session, ignore_errors=True)
    session.mkdir(parents=True)
    mode = load_screens().saves_for("nds", rom)
    owners = steam_names(n)
    backup(host_save, "nds")
    guest_files = {}   # player -> (session file, own save or None)

    def guest_save(i):
        """The session copy a player starts from, and their own save if they
        keep one (copied back when they leave)."""
        own = GUEST_SAVES / dir_name(owners[i]) / "nds" / f"{stem}.sav" if guest_mode(mode, owners[i]) == "own" else None
        src = own if own else host_save
        dst = session / f"{stem}.sav.{i + 1}"
        if src.exists():
            shutil.copy2(src, dst)
        return dst, own

    for i in range(1, n):
        guest_files[i] = guest_save(i)
    log(f"saves: {mode}; " + ", ".join(f"{names[i]}: {'own' if own else 'copy'}" for i, (_, own) in guest_files.items()))

    def write_instance(i, name):
        """Instance<i> in melonDS.toml: its pad, profile name, saves and windows."""
        inst = cfg.setdefault(f"Instance{i}", {})
        # States and cheats here, not next to the ROM; saves as above.
        for key in ("SavestatePath", "CheatFilePath"):
            inst[key] = str(saves)
        inst["SaveFilePath"] = str(host_save.parent if i == 0 else session)
        inst["JoystickID"] = i
        # The DS profile name games show (Download Play, PictoChat, ...), max 10 characters.
        inst.setdefault("Firmware", {}).update(OverrideSettings=True, Username=name)
        inst["Joystick"] = dict(MELONDS_PAD)
        # One window per screen, placed by the layout: Window0 the top screen,
        # Window1 (opened at start because it is Enabled) the bottom one.
        for w, sizing in (("Window0", 4), ("Window1", 5)):   # 4 top only, 5 bottom only
            win = inst.setdefault(w, {})
            # ScreenLayout 0 (natural): a saved Hybrid layout shows both screens whatever the sizing
            win.update(ScreenLayout=0, ScreenSizing=sizing, ScreenSwap=False, ShowOSD=False, IntegerScaling=False)
            win.pop("Geometry", None)
            if WIDEMELON:
                win["ScreenLayout"] = 4   # overlay: fills the window's height, crops the wide picture at the sides
        inst["Window1"]["Enabled"] = True
        if WIDEMELON:
            stylus = load_screens().stylus_for("nds", rom)
            inst["JoystickStylus"] = stylus != "off"
            inst["JoystickWalk"] = stylus == "walk"
            if stylus == "walk":   # the left stick walks; the D-pad stays the D-pad
                inst["Joystick"].update({k: v & 0xFFFF
                                         for k, v in MELONDS_PAD.items() if k in ("Up", "Down", "Left", "Right")})
        # Sound from player 1 only: every instance plays the same game, so the
        # rest would only double it (and drift out of step).
        if i > 0:
            inst.setdefault("Audio", {})["Volume"] = 0

    for i in range(n):
        write_instance(i, names[i])
    cfg["PauseLostFocus"] = False   # split-screen-combine has the focus
    if WIDEMELON:
        # Off for several players: a faster CPU changes the timing the wireless
        # link depends on; smoothing costs every player delay and GPU time; the
        # battle layout moves the screens inside one window, ours are apart.
        cfg.setdefault("Emu", {})["ReduceSlowdown"] = False
        cfg.setdefault("Screen", {})["MotionSmoothing"] = False
        cfg.setdefault("WideMelon", {})["BattleLayout"] = False
    cfg_path.parent.mkdir(parents=True, exist_ok=True)
    cfg_path.write_text(toml_dump(cfg) + "\n")

    backdrop = start_backdrop(frames)
    combine = start_combine()   # first: player 1's sound is tagged with its pid
    wide = {"XDG_CONFIG_HOME": str(config_home), **widemelon_env(rom)} if WIDEMELON else {}
    state = take_handoff(rom)
    if state:   # player 1 was playing this alone: go on from there
        wide["MELONDS_LOAD_STATE"] = str(state)
        log("player 1 goes on from the solo session")
    proc = spawn(steam_cmd([WIDEMELON or os.environ["SPLIT_MELONDS"], "--instances", str(n), rom]),
                            env=child_env(MELONDS_NO_MENUBAR="1", **wide, **sound_env(combine)))
    labels = None
    try:
        def find(p, scr, timeout):
            # titles: "[p1:w1] ..." with several instances, "[w1] ..." with one
            prefix = f"p{p + 1}:" if len(names) > 1 else ""
            return wait_window(timeout=timeout, pid=str(proc.pid), name=rf"{TITLE}\[{prefix}w{1 if scr == 'top' else 2}\]")

        def resize(n_new):
            """Add or drop instances in the running process, then lay everyone out."""
            nonlocal backdrop, labels
            n_old = len(names)
            fresh = player_names(n_new, ds_name, 10)
            fresh[:min(n_old, n_new)] = names[:min(n_old, n_new)]   # they keep their names
            names[:] = fresh
            owners[:] = steam_names(n_new)
            if n_new > n_old:
                for i in range(n_old, n_new):
                    if i:
                        guest_files[i] = guest_save(i)
                    write_instance(i, names[i])
                # SIGUSR1 re-reads Instance<N> from disk before booting the new screen
                cfg_path.write_text(toml_dump(cfg) + "\n")
                # One signal at a time: melonDS only raises a flag per signal
                # and handles it on its next 100 ms tick, so signals sent
                # together count as one. Wait for each new player's window.
                for i in range(n_old, n_new):
                    proc.send_signal(signal.SIGUSR1)
                    if not wait_instance(proc, i, True):
                        log(f"melonDS instance {i + 1} did not appear")
            for i in reversed(range(n_new, n_old)):   # SIGUSR2 closes the highest instance, player i + 1
                proc.send_signal(signal.SIGUSR2)
                if not wait_instance(proc, i, False):
                    log(f"melonDS instance {i + 1} did not close")
                dst, own = guest_files.pop(i, (None, None))
                if own and dst and dst.exists():
                    # copied once melonDS has closed the instance and flushed its save
                    wait_settled(dst)
                    own.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(dst, own)
            rects_new, apart_new = screen_layout("nds", rom, n_new)
            windows_new, frames_new = framed(rects_new, n_new)
            old = backdrop
            backdrop = start_backdrop(frames_new)
            stop([old])   # after the new one is up, so Big Picture never shows through
            OURS["screens"] = []
            placed = place_all(find, windows_new)
            old = labels
            labels = start_labels(placed or windows_new, apart_new, names)
            stop([old])
            focus_combine()
            log(f"players now: {', '.join(names)}")

        placed = place_all(find, windows, passes=(0, 3, 5), timeout=30)
        labels = start_labels(placed or rects, apart, names)
        focus_combine()
        while proc.poll() is None:
            time.sleep(0.4)
            if wanted_players(prep) == len(names):
                continue
            n_new = settled_player_count(len(names), prep)
            if n_new is not None and n_new != len(names) and proc.poll() is None:
                log(f"{len(names)} -> {n_new} player(s)")
                resize(n_new)
        return proc.returncode
    finally:
        stop([proc, labels, backdrop, combine])
        for dst, own in guest_files.values():   # keep "own" saves, drop copies
            if own and dst.exists():
                own.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(dst, own)
        shutil.rmtree(session, ignore_errors=True)


# ── 3DS: Azahar ───────────────────────────────────────────────────────────────

def ini_set(text, section, key, value):
    """Set key=value in [section] of a QSettings ini, adding either if missing."""
    lines = text.splitlines()
    start = next((i for i, l in enumerate(lines) if l.strip() == f"[{section}]"), None)
    if start is None:
        return "\n".join(lines + ["", f"[{section}]", f"{key}={value}"]) + "\n"
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("[")), len(lines))
    for i in range(start + 1, end):
        if lines[i].split("=", 1)[0] == key:
            lines[i] = f"{key}={value}"
            break
    else:
        lines.insert(end, f"{key}={value}")
    for i in range(start + 1, end + 1):
        if i < len(lines) and lines[i].split("=", 1)[0] == f"{key}\\default":
            lines[i] = f"{key}\\default=false"
    return "\n".join(lines) + "\n"


def udp_bound(port):
    needle = f":{port:04X} "
    return any(needle in line.split()[1] + " " for line in Path("/proc/net/udp").read_text().splitlines()[1:])


def azahar_player(prep, i, n, pads, nick, owner=None):
    """Config (and for players 2+ data) dir of player i; returns the env for it.
    owner: the guest's Steam name when they keep their own save, else None
    (they get a fresh copy of the host's saves)."""
    pdir = STATE / "3ds" / f"p{i + 1}"
    conf = pdir / ".config/azahar-emu"
    conf.mkdir(parents=True, exist_ok=True)
    main_cfg = HOME / ".config/azahar-emu/qt-config.ini"
    text = main_cfg.read_text(encoding="utf-8", errors="replace") if main_cfg.exists() else ""
    # Saved window geometry would undo the tiling once Azahar restores it.
    text = "\n".join(l for l in text.splitlines()
                     if not l.startswith(("UILayout\\geometry", "UILayout\\state"))) + "\n"
    for section, key, value in [
        ("UI", "fullscreen", "false"),
        ("UI", "confirmClose", "false"),
        # The game in its own bare windows (no menu or status bar), which is
        # what gets placed; the main window is minimised.
        ("UI", "singleWindowMode", "false"),
        ("UI", "showStatusBar", "false"),
        ("UI", "pauseWhenInBackground", "false"),   # split-screen-combine has the focus
        ("UI", "Multiplayer\\nickname", nick),
        # 4 = separate windows: the top screen in the "Primary Window", the
        # bottom one in the "Secondary Window"; the layout places both.
        ("Layout", "layout_option", "4"),
        ("Layout", "swap_screen", "false"),
    ] + ([
        # Sound from player 1 only: the others would play it again, out of step.
        ("Audio", "output_type", "1"),   # AudioCore::SinkType::Null
    ] if i > 0 else []) + ([
        # Every Vulkan instance takes ~70 MiB of the GPU's 256 MiB CPU-visible
        # memory (BAR1, no ReBAR); a third one fails with "Failed to allocate
        # Stream buffer" and crashes. OpenGL has no such limit.
        ("Renderer", "graphics_api", "1"),
    ] if i >= 2 else []):   # players 3-4; 1-2 keep Vulkan, also when 3-4 join later
        text = ini_set(text, section, key, value)
    (conf / "qt-config.ini").write_text(text, encoding="utf-8")
    if i < len(pads):
        prep.HOME = pdir          # patch_azahar_steam edits $HOME/.config/azahar-emu
        prep.patch_azahar_steam([pads[i]])

    env = child_env(XDG_CONFIG_HOME=str(pdir / ".config"))
    if i > 0:
        # Own saves: a data dir per Steam name, kept (its NAND, so also its
        # console ID, stays the same). Copies: this slot's dir, its SD saves
        # replaced by the host's (all of them are tiny) every session.
        root = GUEST_SAVES / dir_name(owner) / "3ds" if owner else pdir
        data = root / ".local/share/azahar-emu"
        sysdata = HOME / ".local/share/azahar-emu/sysdata"
        if not (data / "sysdata").exists() and sysdata.is_dir():
            # keys yes; mac.txt and nand no, so this player gets its own MAC and console ID
            shutil.copytree(sysdata, data / "sysdata", ignore=shutil.ignore_patterns("mac.txt"))
        if not owner:
            sd = data / "sdmc/Nintendo 3DS"
            shutil.rmtree(sd, ignore_errors=True)
            host_sd = HOME / ".local/share/azahar-emu/sdmc/Nintendo 3DS"
            if host_sd.is_dir():
                shutil.copytree(host_sd, sd)
        env["XDG_DATA_HOME"] = str(root / ".local/share")
    return env


def wanted_players(prep):
    """Players for the Steam virtual pads now there (one each, 1-4)."""
    return max(1, min(len(prep.steam_virtual_pads()), 4))


def settled_player_count(current, prep, stable=1.2, limit=15):
    """The pad count once it has held still for a moment. Steam recreates every
    virtual pad when someone joins or leaves, so readings in between (a guest's
    pad gone before their replacement appears) are not a real player count.
    None if it never settled away from current."""
    last, since = None, time.time()
    deadline = time.time() + limit
    while time.time() < deadline:
        count = wanted_players(prep)
        if count != last:
            last, since = count, time.time()
        elif count != current and time.time() - since >= stable:
            return count
        time.sleep(0.4)
    return None


def run_3ds(rom, n, prep, pads):
    """3DS session that follows the pads: a guest joining gets their own Azahar
    in the running room and everyone's screens move to the new layout; one
    leaving closes the last player's. Nobody else's game restarts (padwatch
    used to relaunch the whole session on every join or leave). Steam
    recreates all virtual pads when that happens; Azahar binds them again by
    name and port. With pads renumbered on a leave, the last player's
    instance is the one closed."""
    exe = os.environ["SPLIT_AZAHAR"]
    (STATE / "3ds").mkdir(parents=True, exist_ok=True)
    room_log = open(STATE / "3ds/room.log", "w")
    room = spawn([os.environ["SPLIT_AZAHAR_ROOM"], "--room-name", "split-screen",
                             "--preferred-app", "split-screen",   # it refuses to open without one
                             "--port", str(ROOM_PORT), "--max_members", "4"],   # room for later joins
                            stdin=subprocess.DEVNULL, stdout=room_log, stderr=subprocess.STDOUT,
                            env=child_env())
    # Players who join before the room is up get "Unable to connect" and stay out.
    # Its output is block-buffered into a pipe, so watch for the bound port instead.
    deadline = time.time() + 10
    while not udp_bound(ROOM_PORT) and time.time() < deadline and room.poll() is None:
        time.sleep(0.2)
    if not udp_bound(ROOM_PORT):
        log("azahar-room did not open its port")
    procs, nicks = [], []
    parts = {"labels": None, "backdrop": None, "combine": None}
    # what a dialog needs of its player: their screens, name, colour and pad
    current = {"rects": {}, "names": [], "pads": prep.steam_pad_event_paths()}

    def dialog_state(player):
        rects, names, pads = current["rects"], current["names"], current["pads"]
        fallback = (0, 0, 1920, 1080)
        return {"top": rects.get((player, "top"), fallback),
                "bottom": rects.get((player, "bottom"), fallback),
                "name": names[player] if player < len(names) else None,
                "role": LABEL_ROLES[player % 4],
                "pad": pads[player] if player < len(pads) else None}
    try:
        mode = load_screens().saves_for("3ds", rom)
        backup(HOME / ".local/share/azahar-emu/sdmc/Nintendo 3DS", "3ds")

        def find(p, scr, timeout):
            pid = procs[p].pid
            wid = wait_window(timeout=timeout, pid=str(pid), name=f"{'Primary' if scr == 'top' else 'Secondary'} Window$")
            if scr == "top":   # out of the way: the menu window (minimised, and off-screen in case it isn't)
                for main in xdo("search", "--all", "--onlyvisible", "--pid", pid, "--name", "^Azahar"):
                    if not " ".join(xdo("getwindowname", main)).endswith(" Window"):
                        xdo("windowminimize", main)
                        xdo("windowmove", main, -10000, -10000)
            return wid

        def resize(n_new, pads, passes=(0, 1, 2), timeout=12):
            """n_new players: start or stop instances, then lay everyone out again."""
            n_old = len(procs)
            names = player_names(n_new, room_nick, 20, min_len=4)
            names[:min(n_old, n_new)] = nicks[:min(n_old, n_new)]   # their room nicks are fixed
            rects, apart = screen_layout("3ds", rom, n_new)
            windows, frames = framed(rects, n_new)
            old = parts["backdrop"]
            parts["backdrop"] = start_backdrop(frames)
            stop([old])   # after the new one is up, so Big Picture never shows through
            if parts["combine"] is None:
                parts["combine"] = start_combine()   # before player 1: its sound is tagged with its pid
            owners = [o if guest_mode(mode, o) == "own" else None for o in steam_names(n_new)]
            for i in range(n_old, n_new):
                env = azahar_player(prep, i, n_new, pads, names[i], owners[i] if i > 0 else None)
                if i == 0:
                    env.update(sound_env(parts["combine"]))
                procs.append(spawn(steam_cmd([exe, "--multiplayer", f"{names[i]}@127.0.0.1:{ROOM_PORT}", rom]), env=env))
            stop(procs[n_new:])
            del procs[n_new:]
            nicks[:] = names
            log(f"players: {', '.join(nicks)}; saves: {mode}; "
                + ", ".join(f"{nicks[i]}: {'own' if owners[i] else 'copy'}" for i in range(1, n_new)))
            OURS["screens"] = []   # found again below; closed players' windows drop out
            placed = place_all(find, windows, passes=passes, timeout=timeout)   # where the screens really are
            old = parts["labels"]
            parts["labels"] = start_labels(placed or windows, apart, nicks)
            stop([old])
            focus_combine()
            current.update(rects=windows, names=list(nicks), pads=prep.steam_pad_event_paths())

        resize(n, pads, passes=(0, 3, 5), timeout=30)   # first boot: windows take a while
        threading.Thread(target=watch_dialogs,
                         args=(lambda: [p.pid for p in procs], dialog_state), daemon=True).start()
        while procs[0].poll() is None:   # player 1 closing ends the session
            time.sleep(0.4)
            if wanted_players(prep) == len(procs):
                continue
            n_new = settled_player_count(len(procs), prep)
            if n_new != len(procs) and n_new and procs[0].poll() is None:
                log(f"{len(procs)} -> {n_new} player(s)")
                resize(n_new, prep.steam_virtual_pads())
        return procs[0].returncode
    finally:
        pad_keys(False)
        stop(procs + [room, parts["labels"], parts["backdrop"], parts["combine"]])


def main():
    # padwatch (play-together) restarts a session with SIGTERM when a guest
    # joins or leaves: exit through the finally blocks, which stop the
    # emulators and keep the guests' own saves.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    if len(sys.argv) < 3 or sys.argv[1] not in ("nds", "3ds", "solo"):
        sys.exit(__doc__.split("\n\n")[0])
    system, rom = sys.argv[1], sys.argv[2]
    prep = load_prep()
    if system == "solo":
        sys.exit(run_solo(rom, prep))
    pads = prep.steam_virtual_pads()
    n = int(sys.argv[3]) if len(sys.argv) > 3 else max(1, len(pads))
    n = max(1, min(n, 4))
    log(f"{system}: {n} player(s), Steam pads: {', '.join(pads) or 'none'}")
    sys.exit(run_nds(rom, n, prep) if system == "nds" else run_3ds(rom, n, prep, pads))


if __name__ == "__main__":
    main()
