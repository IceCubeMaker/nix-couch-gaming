#!/usr/bin/env python3
"""game-settings: the emulators' graphics and performance settings and the mod manager, fullscreen and
driven with a controller (a Big Picture tile). Built on guikit (tools/guikit): never write GTK CSS or colours here.

The "Screens & saves" pages edit the DS/3DS game table (assets/ds-games.tsv) through ds-screens, straight
away and without a rebuild. What to show comes from GAME_SETTINGS_META, written at build time by modules/games/game-settings-app.nix:
every emulator option with its label, kind, choices and the value the running generation has. Changes are
saved to the setup's game-settings.json (applied by modules/games/game-settings-overrides.nix), then
GAME_SETTINGS_APPLY builds the setup for the next boot and applies it to the emulators right away.

Controller (through gamepad-nav, see kit.pad_ui): D-pad moves, A changes / opens, B goes back (closes from the
sidebar), X switches between sidebar and settings, Y saves.
"""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "guikit"))      # in the store the two files sit side by side
sys.path.insert(0, here)
import guikit  # noqa: E402
from guikit import Gtk, GLib, Pango  # noqa: E402


def log(msg):
    """Raw failure detail goes to stderr (the journal); the screen gets a plain sentence."""
    print(f"game-settings-gui: {msg}", file=sys.stderr, flush=True)


META = os.environ.get("GAME_SETTINGS_META", "")
APPLY = os.environ.get("GAME_SETTINGS_APPLY", "game-settings-apply")
GAME_MODS = "/run/current-system/sw/bin/game-mods"
DS_SCREENS = "/run/current-system/sw/bin/ds-screens"   # gaming/emulation/split-screen.nix

# DS/3DS games (assets/ds-games.tsv through ds-screens): what the bottom screen is
# for, which picks the screen layout, and what guests in split screen play on.
SCREEN_CHOICES = [("map", "Top screen main (bottom: map, items)"), ("touch", "Bottom screen main (touch)"),
                  ("extended", "One tall picture over both"), ("both", "Both screens equal")]
SAVE_CHOICES = [("copy", "Guests: copy of my save"), ("own", "Guests: own save each")]
DS_PAGES = {"ds-n3ds": ("n3ds", "3DS games"), "ds-nds": ("nds", "DS games")}

# Ranges for whole-number settings; anything not listed gets 0..100.
INT_RANGES = {
    "internalResolution": (1, 8), "resolutionFactor": (1, 10), "resScale": (1, 4), "gcControllerPorts": (1, 4),
    "cpuClock": (25, 400), "tvVolume": (0, 100), "audioDelay": (0, 10), "autosaveInterval": (0, 300),
    "inputMaxUsers": (1, 16), "menuScaleFactor": (1, 4),
}
# Float settings offered as a short list instead of free entry, by the end of the option path
# (the same name means different units in different emulators).
FLOAT_CHOICES = {
    "ryujinx.settings.maxAnisotropy": [(-1.0, "Game decides"), (2.0, "2x"), (4.0, "4x"), (8.0, "8x"), (16.0, "16x")],
    "ryujinx.settings.resScaleCustom": [(1.0, "1x"), (1.5, "1.5x"), (2.0, "2x"), (3.0, "3x")],
    "ryujinx.settings.audioVolume": [(0.0, "Muted"), (0.25, "25%"), (0.5, "50%"), (0.75, "75%"), (1.0, "100%")],
    "retroarch.settings.audioVolume": [(-20.0, "-20 dB"), (-10.0, "-10 dB"), (-6.0, "-6 dB"), (-3.0, "-3 dB"),
                                       (0.0, "0 dB (normal)"), (3.0, "+3 dB"), (6.0, "+6 dB")],
}


def leaf(key):
    return key.rsplit(".", 1)[-1]


def show_value(v):
    if isinstance(v, bool):
        return "On" if v else "Off"
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


class App:
    def __init__(self, app, kit):
        self.kit = kit
        with open(META) as f:
            meta = json.load(f)
        self.sections = meta["sections"]
        self.overrides_file = meta["overridesFile"]
        self.mods_enabled = meta.get("mods", False)
        self.n64_emulator = meta.get("n64Emulator", "")
        self.native_ports = meta.get("nativePorts", False)
        self.saved = self.read_overrides()
        self.pending = {}
        self.applying = False

        win = self.win = kit.app_window(app, "Emulator Settings", 1280, 800)
        win.fullscreen()
        # Fullscreen, the window's own title bar only repeats the header below; its close button
        # moves into the header (and asks first when there are unsaved changes).
        win.titlebar.set_no_show_all(True)
        win.titlebar.hide()
        kit.pad_ui(win)
        kit.keys(win, {"esc": self.back, "tab": self.switch_panel, "space": self.save, "ctrl+q": self.quit,
                       "ctrl+s": self.save})
        self.toast = kit.toast()

        entries = [("--", "Emulators")]
        entries += [(s["id"], "⚙", s["title"]) for s in self.sections]
        if self.mods_enabled:
            entries += [("--", "Mods"), ("mods", "✦", "Mod manager")]
        self.ds_enabled = os.path.exists(DS_SCREENS)
        if self.ds_enabled:
            entries += [("--", "Screens & saves")] + [(key, "▣", title) for key, (_, title) in DS_PAGES.items()]
        self.side = kit.sidebar(entries, self.pick, follow_focus=True)
        self.page_key = None

        self.scrollers = []
        self.stack = kit.stack()
        for s in self.sections:
            self.stack.add_named(self.section_page(s), s["id"])
        if self.mods_enabled:
            self.mods_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=kit.token("gap"))
            msc = kit.scrolled(self.mods_box, 400, 4000)
            self.scrollers.append(msc)
            self.mods_page = kit.page(msc)
            self.stack.add_named(self.mods_page, "mods")

        self.ds_boxes = {}
        if self.ds_enabled:
            for key in DS_PAGES:
                box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=kit.token("gap"))
                sc = kit.scrolled(box, 400, 4000)
                self.scrollers.append(sc)
                self.ds_boxes[key] = box
                self.stack.add_named(kit.page(sc), key)

        self.save_btn = kit.button("Save & apply", lambda *_: self.save(), "primary")
        self.status = kit.label("", "gk-caption")
        close = kit.button("✕", lambda *_: self.quit(), "ghost icon danger")
        close.set_tooltip_text("Close")
        top = kit.header("Emulator Settings", "Graphics, performance and mods", self.status, self.save_btn, close)
        win.box.pack_start(top, False, False, 0)
        win.box.pack_start(kit.split(self.side, self.stack, pos=340), True, True, 0)
        win.box.pack_start(self.toast, False, False, 0)
        win.box.pack_start(kit.hints([("A", "change"), ("B", "back"), ("X", "sidebar / settings"), ("Y", "save")]),
                           False, False, 0)
        self.update_status()
        if self.sections:
            self.pick(self.sections[0]["id"])
        kit.open_anim(win)
        win.connect("set-focus", self.follow_focus)
        # start in the sidebar, so the D-pad first picks a page
        GLib.idle_add(lambda: (self.side.focus(self.page_key), False)[1])

    # ---------------------------------------------------------------- data

    def read_overrides(self):
        try:
            with open(self.overrides_file) as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}

    def current(self, opt):
        key = opt["key"]
        if key in self.pending:
            return self.pending[key]
        if key in self.saved:
            return self.saved[key]
        return opt["value"]

    def change(self, opt, value):
        base = self.saved.get(opt["key"], opt["value"])
        if value == base:
            self.pending.pop(opt["key"], None)
        else:
            self.pending[opt["key"]] = value
        self.update_status()

    def update_status(self):
        n = len(self.pending)
        self.status.set_text(f"{n} unsaved change{'s' if n != 1 else ''}" if n else "")
        self.save_btn.set_sensitive(bool(n) and not self.applying)

    # ---------------------------------------------------------------- pages

    def wrapped(self, row):
        """A setting() row whose description wraps onto more lines instead of ending in "…"."""
        sub = row.sub
        sub.set_ellipsize(Pango.EllipsizeMode.NONE)
        sub.set_line_wrap(True)
        sub.set_line_wrap_mode(Pango.WrapMode.WORD_CHAR)
        sub.set_max_width_chars(90)
        sub.set_xalign(0.0)
        return row

    def control(self, opt):
        k = self.kit
        kind, value, name = opt["kind"], self.current(opt), leaf(opt["key"])
        choices = opt.get("choices")
        if kind == "bool":
            return k.switch(bool(value), lambda on, o=opt: self.change(o, bool(on)))
        # The same words as Couch Settings: its menu labels (menu-setting.nix) where it has them.
        labels = {str(v): label for v, label in (opt.get("labels") or [])}
        if choices:
            keyed = [(str(c), labels.get(str(c), show_value(c))) for c in choices]
            by_key = {str(c): c for c in choices}
            return k.dropdown(keyed, str(value), lambda key, o=opt: self.change(o, by_key[key]))
        fkey = ".".join(opt["key"].split(".")[-3:])
        if kind == "float" and fkey in FLOAT_CHOICES:
            opts = FLOAT_CHOICES[fkey]
            if float(value) not in [v for v, _ in opts]:
                opts = opts + [(float(value), show_value(value))]
            keyed = [(str(v), labels.get(str(v), label)) for v, label in opts]
            by_key = {str(v): v for v, _ in opts}
            return k.dropdown(keyed, str(float(value)), lambda key, o=opt: self.change(o, by_key[key]))
        if kind == "int" and isinstance(value, int):
            lo, hi = INT_RANGES.get(name, (0, 100))
            return k.spin(min(lo, value), max(hi, value), value, lambda v, o=opt: self.change(o, int(v)))
        # free text and unusual kinds: shown, changed in configuration.nix
        return k.chip(show_value(value))

    def section_page(self, s):
        k = self.kit
        rows = []
        for opt in s["options"]:
            rows.append(self.wrapped(k.setting(opt["label"], opt.get("description", ""), self.control(opt))))
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=k.token("gap"))
        box.pack_start(k.group(f"{s['title']}  ·  {s['sub']}", rows), False, False, 0)
        sc = k.scrolled(box, 400, 4000)
        self.scrollers.append(sc)
        return k.page(sc)

    def pick(self, key):
        if key == "--":
            return
        if key == self.page_key:
            return
        self.page_key = key
        self.side.current(key)
        if key == "mods":
            self.load_mods()
        if key in self.ds_boxes:
            self.load_ds(key)
        self.stack.set_visible_child_name(key)

    # ---------------------------------------------------------------- DS / 3DS games

    def load_ds(self, key):
        box = self.ds_boxes[key]
        if box.get_children():
            return   # built once; changes are written straight away
        box.pack_start(self.kit.spinner(), False, False, 0)
        box.show_all()
        guikit.bg(lambda: guikit.sh(DS_SCREENS, "list", timeout=20), lambda r, key=key: self.show_ds(key, r))

    def show_ds(self, key, r):
        k = self.kit
        box = self.ds_boxes[key]
        for child in box.get_children():
            box.remove(child)
        code, out = r
        try:
            games = [g for g in json.loads(out) if g["platform"] == DS_PAGES[key][0]] if code == 0 else []
        except ValueError:
            games = []
        if code != 0:
            log(f"ds-screens list failed ({code}): {out.strip()}")
        if not games:
            box.pack_start(k.empty("▣", "No games in the table" if code == 0 else "Screen layouts couldn't be loaded"), True, True, 0)
            box.show_all()
            return
        intro = k.label("Screen layout picks where the two screens go (alone and in split screen). Guest saves: "
                        "a copy of your save each time (unlocked multiplayer, nothing kept), or a save of their "
                        "own kept under their Steam name. You always play on your own save. Changes count from "
                        "the next launch.", "gk-caption")
        intro.set_line_wrap(True)
        box.pack_start(intro, False, False, 0)
        groups = {}
        for g in sorted(games, key=lambda g: g["name"].lower()):
            first = g["name"][:1].upper()
            groups.setdefault(first if first.isalpha() else "#", []).append(g)
        for letter, rows in groups.items():
            box.pack_start(k.group(letter, [self.ds_row(g) for g in rows]), False, False, 0)
        box.show_all()

    def ds_row(self, g):
        k = self.kit
        controls = Gtk.Box(spacing=k.token("gap"))
        controls.pack_start(k.dropdown(SCREEN_CHOICES, g["screens"],
                                       lambda v, g=g: self.set_ds(g, "screens", v)), False, False, 0)
        controls.pack_start(k.dropdown(SAVE_CHOICES, g["saves"],
                                       lambda v, g=g: self.set_ds(g, "saves", v)), False, False, 0)
        sub = "screen layout guessed from the name, check it" if g.get("tagged") == "guess" else ""
        return k.setting(g["name"], sub, controls)

    def set_ds(self, g, field, value):
        if g.get(field) == value:
            return
        g[field] = value

        def done(r):
            code, out = r
            if code == 0:
                self.toast.say(f"{g['name']}: saved", "ok")
            else:
                log(f"ds-screens set failed ({code}): {out.strip()}")
                self.toast.say(f"Couldn't save {g['name']}. Try again.", "error")
        guikit.bg(lambda: guikit.sh(DS_SCREENS, "set", g["platform"], g["name"], f"{field}={value}", timeout=10), done)

    # ---------------------------------------------------------------- mods

    def load_mods(self):
        for child in self.mods_box.get_children():
            self.mods_box.remove(child)
        self.mods_box.pack_start(self.kit.spinner(), False, False, 0)
        self.mods_box.show_all()
        guikit.bg(lambda: guikit.sh(GAME_MODS, "list", "--json", timeout=30), self.show_mods)

    def usable(self, game, mod):
        """None if the mod can take effect on this setup, else why not."""
        target = mod.get("target", "")
        if target.startswith("retroarch") and game.get("platform") == "N64" and self.n64_emulator not in ("", "RetroArch (Mupen64Plus-Next)"):
            return f"For RetroArch's N64 core; N64 games here run in {self.n64_emulator}"
        if target == "port-mods" and not self.native_ports:
            return "For the native PC port, which isn't installed"
        return None

    def show_mods(self, r):
        k = self.kit
        for child in self.mods_box.get_children():
            self.mods_box.remove(child)
        code, out = r
        try:
            games = json.loads(out) if code == 0 else None
        except ValueError:
            games = None
        if code != 0:
            log(f"game-mods list failed ({code}): {out.strip()}")
        if not games:
            self.mods_box.pack_start(k.empty("✦", "No mods available" if code == 0 else "Mods couldn't be loaded"),
                                     True, True, 0)
            self.mods_box.show_all()
            return
        for g in games:
            rows = []
            for m in g["mods"]:
                why = self.usable(g, m)
                if m.get("installed"):
                    right = k.chip("Installed", "ok")
                elif why:
                    right = k.chip("Not used here", "warn")
                else:
                    variant = (m.get("variants") or [None])[-1] if "hd" not in (m.get("variants") or []) else "hd"
                    right = k.button("Install", lambda *_, g=g, m=m, v=variant: self.install(g, m, v), "tonal")
                rows.append(self.wrapped(k.setting(m["name"], why or (m.get("note") or ""), right)))
            self.mods_box.pack_start(k.group(f"{g['name']}  ·  {g['platform']}", rows), False, False, 0)
        self.mods_box.show_all()

    def install(self, game, mod, variant):
        argv = [GAME_MODS, "install", game["key"], mod["id"]]
        if variant:
            argv += ["--variant", variant]
        self.toast.say(f"Downloading {mod['name']}…")
        last = []

        def line(text):
            text = text.strip()
            if text:
                last.append(text)
                self.toast.say(text[:120])

        def done(code):
            if code == 0:
                self.toast.say(f"{mod['name']} installed", "ok")
            else:
                log(f"game-mods install {mod['id']} failed ({code}): {last[-1] if last else ''}")
                self.toast.say(f"Couldn't install {mod['name']}. Try again.", "error")
            self.load_mods()
        guikit.stream(argv, line, done)

    # ---------------------------------------------------------------- save / navigation

    def save(self, *_):
        if not self.pending or self.applying:
            return True
        data = dict(self.saved)
        data.update(self.pending)
        tmp = self.overrides_file + ".tmp"
        try:
            with open(tmp, "w") as f:
                json.dump(data, f, indent=2, sort_keys=True)
                f.write("\n")
            os.replace(tmp, self.overrides_file)
        except OSError as e:
            log(f"writing {self.overrides_file} failed: {e}")
            self.toast.say("Couldn't save the settings. Try again.", "error")
            return True
        self.saved, self.pending = data, {}
        self.applying = True
        self.update_status()
        self.status.set_text("Saving…")

        def line(text):
            kind, _, msg = text.strip().partition(": ")
            if kind == "step":
                self.status.set_text(msg)
            elif kind == "progress":
                self.status.set_text(msg[:80])
            elif kind == "done":
                self.toast.say(msg, "ok")
            elif kind == "error":
                self.toast.say(msg[:200], "error")

        def finished(code):
            self.applying = False
            self.update_status()
            if code != 0:
                self.status.set_text("Saved, but not applied yet")
        guikit.stream([APPLY], line, finished)
        return True

    def in_sidebar(self):
        w = self.win.get_focus()
        while w is not None:
            if w is self.side:
                return True
            w = w.get_parent()
        return False

    def first_focusable(self, w):
        if not (w.get_visible() and w.get_sensitive()):
            return None
        # a dropdown's own button is internal (not in get_children); grab_focus on the combo reaches it
        if isinstance(w, Gtk.ComboBox) or (w.get_can_focus() and not isinstance(w, Gtk.ScrolledWindow)):
            return w
        if isinstance(w, Gtk.Container):
            for child in w.get_children():
                found = self.first_focusable(child)
                if found is not None:
                    return found
        return None

    def follow_focus(self, win, widget):
        """Keep the focused control on screen: scroll its page so it is visible."""
        if widget is None:
            return
        for sc in self.scrollers:
            if widget.is_ancestor(sc):
                child = sc.get_child()
                if isinstance(child, Gtk.Viewport):
                    child = child.get_child()
                pos = widget.translate_coordinates(child, 0, 0)
                if pos is None:
                    return
                adj, y, h = sc.get_vadjustment(), pos[1], widget.get_allocated_height()
                margin = 40
                if y - margin < adj.get_value():
                    adj.set_value(max(0, y - margin))
                elif y + h + margin > adj.get_value() + adj.get_page_size():
                    adj.set_value(y + h + margin - adj.get_page_size())
                return

    def switch_panel(self):
        if self.in_sidebar():
            page = self.stack.get_visible_child()
            target = self.first_focusable(page) if page is not None else None
            if target is not None:
                target.grab_focus()
        else:
            self.side.focus(self.page_key)
        return True

    def back(self):
        if not self.in_sidebar():
            self.side.focus(self.page_key)
            return True
        self.quit()
        return True

    def quit(self):
        if self.applying:
            self.toast.say("Still applying the settings, one moment", "warn")
            return True
        if self.pending:
            self.kit.confirm(self.win, "Discard changes?", f"{len(self.pending)} setting(s) aren't saved.",
                             self.win.close, ok="Discard", danger=True)
            return True
        self.win.close()
        return True


def build(app):
    kit = guikit.Kit("game-settings")        # window class / app id used by the compositor
    return App(app, kit).win


if __name__ == "__main__":
    guikit.run_app("local.game-settings", build)
