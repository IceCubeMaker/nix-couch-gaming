"""library - everything the game launcher knows about your games, and how it starts them.

Reads (never writes) the caches the Big Picture scrapers keep under ~/.cache/bigpicture, Steam's own app
manifests and the desktop entries; keeps its own small state (favourites, time played from here) in
~/.local/share/gamelauncher/state.json. Starting a game goes through Runner, which also holds the
/tmp/bigpicture-game-active marker for as long as the game runs: gamepad-nav (the pad -> keyboard/mouse
daemon) goes silent while it exists, so the pad belongs to the game and not to this menu.
"""
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import threading
import time

HOME = os.path.expanduser("~")
CACHE = os.path.join(HOME, ".cache/bigpicture")
STEAM = os.environ.get("GAMELAUNCHER_STEAM", os.path.join(HOME, ".local/share/Steam"))
STATE = os.path.join(HOME, ".local/share/gamelauncher/state.json")
MARKER = os.environ.get("GAMEPAD_GAME_MARKER", "/tmp/bigpicture-game-active")

# systems as roms.json spells them -> (label, short label)
SYSTEMS = {
    "gb": ("Game Boy", "GB"), "gbc": ("Game Boy Color", "GBC"), "gba": ("Game Boy Advance", "GBA"),
    "nes": ("NES", "NES"), "snes": ("Super Nintendo", "SNES"), "sfc": ("Super Nintendo", "SNES"),
    "n64": ("Nintendo 64", "N64"), "z64": ("Nintendo 64", "N64"), "nds": ("Nintendo DS", "NDS"),
    "3ds": ("Nintendo 3DS", "3DS"), "gc": ("GameCube", "GC"), "wii": ("Wii", "Wii"),
    "wiiu": ("Wii U", "Wii U"), "switch": ("Switch", "NSW"), "psx": ("PlayStation", "PS1"),
    "ps2": ("PlayStation 2", "PS2"), "psp": ("PSP", "PSP"), "ps3": ("PlayStation 3", "PS3"),
    "genesis": ("Mega Drive", "MD"), "md": ("Mega Drive", "MD"), "saturn": ("Saturn", "SAT"),
    "dreamcast": ("Dreamcast", "DC"),
}
NOT_GAMES = {"itch", "protonup-qt", "steam", "org.pegasus_frontend.Pegasus", "com.libretro.RetroArch"}
NOT_GAME_EXEC = re.compile(r"pokemon-tui|pokemonui|bigpicture|gamelauncher|game-mods|gamemods|steam-rom-manager")
STEAM_TOOLS = re.compile(r"^(Proton|Steam Linux Runtime|Steamworks Common|Steam Controller Configs)")


def read_json(path, fallback):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return fallback


def safe(name):
    """A game name the way the art scrapers spell it in file names."""
    return re.sub(r"_+", "_", re.sub(r"[^A-Za-z0-9_-]+", "_", name)).strip("_")


def first(*paths):
    for p in paths:
        if p and os.path.exists(p):
            return p
    return None


def system_label(code):
    return SYSTEMS.get(code, (str(code).upper(), str(code).upper()))


# ── the library ─────────────────────────────────────────────────
def steam_roots():
    roots = [STEAM]
    vdf = os.path.join(STEAM, "steamapps/libraryfolders.vdf")
    try:
        with open(vdf, encoding="utf-8", errors="replace") as f:
            for p in re.findall(r'"path"\s+"([^"]+)"', f.read()):
                if p not in roots:
                    roots.append(p)
    except OSError:
        pass
    return roots


def steam_installed():
    out = {}
    for root in steam_roots():
        for f in glob.glob(os.path.join(root, "steamapps/appmanifest_*.acf")):
            try:
                with open(f, encoding="utf-8", errors="replace") as fh:
                    t = fh.read()
            except OSError:
                continue

            def key(k):
                m = re.search(r'"%s"\s+"([^"]*)"' % k, t)
                return m.group(1) if m else ""
            name, appid = key("name"), key("appid")
            # StateFlags bit 4 = fully installed
            if not name or not appid or STEAM_TOOLS.match(name) or not (int(key("StateFlags") or 0) & 4):
                continue
            out[appid] = dict(name=name, last=int(key("LastPlayed") or 0), size=int(key("SizeOnDisk") or 0))
    return out


def desktop_games(skip_steam=True):
    dirs = [os.path.join(HOME, ".local/share/applications"), os.path.join(HOME, ".nix-profile/share/applications"),
            "/run/current-system/sw/share/applications", f"/etc/profiles/per-user/{os.environ.get('USER', '')}/share/applications"]
    dirs += [d + "/applications" for d in os.environ.get("XDG_DATA_DIRS", "").split(":") if d]
    seen, out = set(), []
    for d in dirs:
        for f in glob.glob(os.path.join(d, "**/*.desktop"), recursive=True):
            ident = os.path.basename(f)[:-8]
            if ident in seen:
                continue
            seen.add(ident)
            try:
                with open(f, encoding="utf-8", errors="replace") as fh:
                    raw = fh.read()
            except OSError:
                continue
            sec = re.split(r"\n\[", raw.split("[Desktop Entry]", 1)[-1])[0]

            def field(k):
                m = re.search(r"^%s=(.*)$" % k, sec, re.M)
                return m.group(1).strip() if m else ""
            cats = field("Categories").split(";")
            if (field("Type") or "Application") != "Application" or field("Hidden").lower() == "true":
                continue
            if "Game" not in cats or "Emulator" in cats or ident in NOT_GAMES or not field("Exec"):
                continue
            exec_ = re.sub(r"%[fFuUdDnNickvm]", "", field("Exec")).replace("%%", "%").strip()
            if (skip_steam and "steam://" in exec_) or NOT_GAME_EXEC.search(exec_):
                continue
            out.append(dict(ident=ident, name=field("Name") or ident, exec=exec_, icon=field("Icon")))
    return out


def load():
    """Every game as a dict: id, name, kind (rom|steam|desktop), platform, installed, cover, hero, stats."""
    roms = read_json(os.path.join(CACHE, "roms.json"), [])
    owned = read_json(os.path.join(CACHE, "steam-library.json"), [])
    st_play = read_json(os.path.join(CACHE, "steam-playtime.json"), {})       # appid -> minutes
    loc_play = read_json(os.path.join(CACHE, "local-playtime.json"), {})      # id -> minutes
    recent = {r["id"]: r["ts"] for r in read_json(os.path.join(CACHE, "recently-played.json"), []) if "id" in r}
    colors = read_json(os.path.join(CACHE, "tile-colors.json"), {})
    prog = read_json(os.path.join(CACHE, "steam-progress.json"), {})
    rprog = read_json(os.path.join(CACHE, "rom-progress.json"), {})
    hltb = read_json(os.path.join(CACHE, "hltb-hours.json"), {})
    rating = read_json(os.path.join(CACHE, "steam-ratings.json"), {})
    state = load_state()
    art = lambda sub, n: os.path.join(CACHE, sub, n)

    games = []

    def finish(g, ident_keys):
        g["color"] = next((colors[k] for k in ident_keys if k in colors), None)
        g["hltb"] = next((hltb[k] for k in ident_keys if k in hltb), None)
        g["rating"] = next((rating[k] for k in ident_keys if k in rating), None)
        g["last"] = max(g.get("last", 0), recent.get(g["id"], 0), state["last"].get(g["id"], 0))
        g["hours"] = g.get("hours", 0.0) + state["secs"].get(g["id"], 0) / 3600
        g["fav"] = g["id"] in state["fav"]
        games.append(g)

    for r in roms:
        rid, label = r["id"], system_label(r.get("system"))
        g = dict(id=rid, name=r.get("displayName") or r["name"], kind="rom", platform=label[0], short=label[1],
                 system=r.get("system"), path=r["path"], installed=True,
                 cover=first(art("boxart", rid + ".jpg"), art("boxart", rid + ".png")),
                 hero=first(art("hero", rid + ".jpg"), art("hero", rid + ".png")),
                 hours=float(loc_play.get(rid) or 0) / 60)
        pr = rprog.get(rid) or {}
        if pr.get("total"):
            g["ach"] = round(100 * pr.get("earned", 0) / pr["total"])
        finish(g, [rid])

    inst = steam_installed()
    for appid, m in inst.items():
        finish(_steam(appid, m["name"], True, m["last"], st_play, prog, art), [f"steam-{appid}", m["name"]])
    for s in owned:
        appid = str(s.get("appid"))
        if appid in inst or STEAM_TOOLS.match(s.get("name", "")):
            continue
        finish(_steam(appid, s["name"], False, 0, st_play, prog, art), [f"steam-{appid}", s["name"]])

    for d in desktop_games():
        sn = safe(d["name"])
        g = dict(id="desktop-" + d["ident"], name=d["name"], kind="desktop", platform="PC", short="PC",
                 exec=d["exec"], installed=True, hours=float(loc_play.get(d["ident"]) or loc_play.get(d["name"]) or 0) / 60,
                 cover=first(art("boxart", sn + ".jpg"), art("boxart", sn + ".png")),
                 hero=first(art("hero", sn + ".jpg"), art("hero", sn + ".png")))
        finish(g, [d["ident"], d["name"], sn])
    return games


def _steam(appid, name, installed, last, st_play, prog, art):
    lc = os.path.join(STEAM, "appcache/librarycache", appid)
    sn = safe(name)
    g = dict(id=f"steam-{appid}", name=name, kind="steam", platform="Steam", short="Steam", appid=appid,
             installed=installed, last=last, hours=(st_play.get(appid) or 0) / 60,
             cover=first(os.path.join(lc, "library_600x900.jpg"), art("boxart", f"steam-{appid}.jpg"),
                         art("boxart", sn + ".jpg")),
             hero=first(*(glob.glob(os.path.join(lc, "*/library_hero.jpg")) + [art("hero", f"steam-{appid}.jpg"),
                                                                              art("hero", sn + ".jpg")])))
    if name in prog:
        g["ach"] = prog[name]
    return g


# ── our own state ───────────────────────────────────────────────
def load_state():
    s = read_json(STATE, {})
    return dict(fav=set(s.get("fav", [])), secs=dict(s.get("secs", {})), last=dict(s.get("last", {})))


def save_state(state):
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    tmp = STATE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(dict(fav=sorted(state["fav"]), secs=state["secs"], last=state["last"]), f)
    os.replace(tmp, STATE)


def mark_recent(gid, ts):
    """Keep the shared recently-played list (read by the other Big Picture pieces) current."""
    path = os.path.join(CACHE, "recently-played.json")
    items = [r for r in read_json(path, []) if r.get("id") != gid]
    items.insert(0, dict(id=gid, ts=int(ts)))
    try:
        with open(path + ".tmp", "w", encoding="utf-8") as f:
            json.dump(items[:30], f)
        os.replace(path + ".tmp", path)
    except OSError:
        pass


# ── starting games ──────────────────────────────────────────────
def command(g):
    """The argv (or shell line) that starts a game, or None."""
    if g["kind"] == "rom":
        return [os.environ.get("BIGPICTURE_RETROARCH", "bigpicture-retroarch"), g.get("system") or "", g["path"]]
    if g["kind"] == "steam":
        return ["steam", ("steam://rungameid/" if g["installed"] else "steam://install/") + g["appid"]]
    if g["kind"] == "desktop":
        return shlex.split(g["exec"])
    return None


def describe(g):
    c = command(g)
    return " ".join(shlex.quote(x) for x in c) if c else ""


def steam_pids(appid):
    """Processes belonging to a running Steam game (they all carry SteamGameId in their environment)."""
    want = f"SteamGameId={appid}".encode()
    out = []
    for d in glob.glob("/proc/[0-9]*"):
        try:
            with open(d + "/environ", "rb") as f:
                if want in f.read().split(b"\0"):
                    out.append(int(d[6:]))
        except OSError:
            continue
    return out


class Runner:
    """Starts games, watches them, and keeps the gamepad marker and the play-time books."""

    def __init__(self, state, notify):
        self.state, self.notify = state, notify
        self.sessions = {}                       # game id -> dict(t0, phase, game)
        self.lock = threading.Lock()

    def running(self, gid=None):
        with self.lock:
            return gid in self.sessions if gid else bool(self.sessions)

    def info(self, gid):
        with self.lock:
            return dict(self.sessions[gid]) if gid in self.sessions else None

    def start(self, g):
        cmd = command(g)
        if not cmd:
            return False, "no way to start this one"
        if shutil.which(cmd[0]) is None and not os.path.isabs(cmd[0]):
            return False, f"{cmd[0]} is not installed"
        with self.lock:
            if g["id"] in self.sessions:
                return False, "already running"
            self.sessions[g["id"]] = dict(t0=time.time(), phase="starting", game=g["name"])
            self.touch_marker()
        threading.Thread(target=self.watch, args=(g, cmd), daemon=True).start()
        return True, ("installing " if g["kind"] == "steam" and not g["installed"] else "starting ") + g["name"]

    def touch_marker(self):
        try:
            with open(MARKER, "w"):
                pass
        except OSError:
            pass

    def watch(self, g, cmd):
        gid, t0 = g["id"], time.time()
        steam_game = g["kind"] == "steam" and g["installed"]
        try:
            p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                 start_new_session=True)
            if steam_game:
                self.steam_wait(g, p)
            elif g["kind"] == "steam":
                p.wait()                          # an install request: nothing to watch
            else:
                self.sessions[gid]["phase"] = "running"
                p.wait()
        except OSError as e:
            self.notify(f"could not start {g['name']}: {e}", "error")
        elapsed = time.time() - t0
        with self.lock:
            self.sessions.pop(gid, None)
            if not self.sessions:
                try:
                    os.remove(MARKER)
                except OSError:
                    pass
        if g["kind"] == "steam" and not g["installed"]:
            self.notify(f"asked Steam to install {g['name']}", "ok")
            return
        if elapsed >= 20:                          # a launcher that handed off and exited at once isn't a session
            self.state["secs"][gid] = self.state["secs"].get(gid, 0) + elapsed
            self.state["last"][gid] = int(t0)
            save_state(self.state)
            mark_recent(gid, t0)
            self.notify(f"{g['name']} closed after {fmt_dur(elapsed)}", "ok")
        else:
            self.notify(f"{g['name']} exited right away", "warn")

    def steam_wait(self, g, p):
        gid = g["id"]
        deadline = time.time() + 150            # Steam may have to start (and update) first
        while time.time() < deadline and not steam_pids(g["appid"]):
            time.sleep(2)
        if not steam_pids(g["appid"]):
            return
        self.sessions[gid]["phase"] = "running"
        self.sessions[gid]["t0"] = time.time()
        while steam_pids(g["appid"]):
            time.sleep(3)

    def release_on_exit(self):
        """The launcher is closing while games run: leave a detached watcher that clears the marker for it."""
        with self.lock:
            if not self.sessions:
                return
        script = f'while pgrep -f "SteamLaunch|reaper|bigpicture-retroarch" >/dev/null; do sleep 3; done; rm -f {shlex.quote(MARKER)}'
        subprocess.Popen(["sh", "-c", script], start_new_session=True, stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def fmt_dur(sec):
    sec = int(sec)
    h, m = sec // 3600, sec % 3600 // 60
    return f"{h}h {m:02d}m" if h else f"{m}m" if m else f"{sec}s"


def fmt_hours(h):
    if h <= 0:
        return "never played"
    return f"{h:.1f} h" if h >= 1 else f"{round(h * 60)} min"


def ago(ts):
    if not ts:
        return "never"
    d = time.time() - ts
    for span, unit in ((86400 * 365, "y"), (86400 * 30, "mo"), (86400 * 7, "w"), (86400, "d"), (3600, "h"), (60, "m")):
        if d >= span:
            return f"{int(d // span)}{unit} ago"
    return "just now"
