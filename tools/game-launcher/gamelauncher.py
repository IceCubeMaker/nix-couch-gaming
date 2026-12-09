#!/usr/bin/env python3
"""gamelauncher - a controller-friendly game launcher that doesn't look like a terminal.

One library for everything you can play: emulated ROMs, installed and owned Steam games, desktop games.
The selected game's artwork fills the whole screen behind everything (kitty graphics, drawn below the text),
its name is set in real type, and the covers sit on a shelf along the bottom where the selected one grows and
everything slides into place. Enter starts the game.

The pad needs no code of its own: gamepad-nav (gaming.controllers) turns it into keys, and this
program is laid out for exactly those keys. It also tells gamepad-nav to stand down while a game runs.

  d-pad / stick   left/right move along the shelf, up/down jump        A  (enter)   play / install
  B  (esc)        back; twice = quit                                   X  (tab)     options
  Y  (space)      favourite                                            LB / RB      previous / next category
  L3 / R3         page up / down                                       Guide (s)    change the sort order
  mouse           click selects, double-click plays, wheel scrolls

  keyboard extras  / search   v shelf or grid   r rescan the library   o store page   q quit

GAMELAUNCHER_ANIM=0 turns the animations off, GAMELAUNCHER_GFX=0 the images (coloured tiles on a flat background),
GAMELAUNCHER_QUIT_ON_LAUNCH=1 closes the launcher when a game starts. Colours come from the shared palette
(~/.config/theme/colors.json), Catppuccin Mocha otherwise.
"""
import asyncio
import glob
import json
import math
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))

from rich.cells import cell_len                      # noqa: E402
from rich.color import Color                         # noqa: E402
from rich.style import Style                         # noqa: E402
from rich.text import Text                           # noqa: E402
from textual.app import App, ComposeResult           # noqa: E402
from textual.binding import Binding                  # noqa: E402
from textual.widget import Widget                    # noqa: E402

import kgfx                                          # noqa: E402
import library as lib                                # noqa: E402

PAL = dict(accent="cba6f7", accent2="b4befe", bg="1e1e2e", border="585b70", dim="6c7086", error="f38ba8",
           fg="cdd6f4", ok="a6e3a1", onAccent="11111b", panel="181825", peach="fab387", selection="313244",
           sub="a6adc8", warn="f9e2af", info="89dceb", link="89b4fa", teal="94e2d5")
try:
    with open(os.path.expanduser("~/.config/theme/colors.json")) as _f:
        PAL.update(json.load(_f).get("tui", {}))
except (OSError, ValueError):
    pass


def _rgb(h):
    h = h.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


P = {k: _rgb(v) for k, v in PAL.items()}
BG, SEL = P["bg"], P["selection"]
ANIM = os.environ.get("GAMELAUNCHER_ANIM", "1") != "0"
QUIT_ON_LAUNCH = os.environ.get("GAMELAUNCHER_QUIT_ON_LAUNCH", "0") == "1"
GFX = kgfx.wanted()
INTRO = ANIM and os.environ.get("GAMELAUNCHER_INTRO", "1") != "0"     # the startup animation
INTRO_LEN = 2.4                                 # seconds during which things still enter
PILL_L, PILL_R = "", ""
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
SORTS = (("name", "A-Z"), ("recent", "recent"), ("played", "most played"))
PLATFORM = dict(Steam="89b4fa", GBA="b4befe", GB="a6e3a1", GBC="94e2d5", NES="f38ba8", SNES="cba6f7", N64="f9e2af",
                NDS="89dceb", GC="b4a7f5", Wii="89dceb", PC="fab387")
PLATFORM = {k: _rgb(v) for k, v in PLATFORM.items()}
SLIDE = 0.34                                    # seconds a shelf slide takes
MARGIN = 4


def lerp(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(round(a[k] + (b[k] - a[k]) * t) for k in range(3))


def ease(x):
    x = max(0.0, min(1.0, x))
    return 1 - (1 - x) ** 3


def clip(s, n):
    if n <= 0:
        return ""
    if cell_len(s) <= n:
        return s
    out, w = "", 0
    for ch in s:
        c = cell_len(ch)
        if w + c > n - 1:
            break
        out, w = out + ch, w + c
    return out + "…"


def pcol(short):
    return PLATFORM.get(short) or lerp(P["accent"], P["teal"], (sum(map(ord, short)) % 100) / 100)


def tile_color(g):
    """A calm colour for a game without art: its dominant cover colour when known, else from the name."""
    if g.get("color"):
        try:
            return _rgb(g["color"])
        except ValueError:
            pass
    h = sum(ord(c) * (i + 3) for i, c in enumerate(g["name"]))
    return lerp(SEL, pcol(g["short"]), 0.35 + (h % 30) / 100)


class Ln:
    """One screen line under construction. alpha fades every colour toward the background."""

    def __init__(self, alpha=1.0):
        self.t = Text(no_wrap=True, overflow="crop")
        self.w, self.a, self.hits = 0, alpha, []

    def add(self, txt, fg=None, bg=None, bold=False, italic=False, raw=False):
        fg = (fg if raw else lerp(BG, fg, self.a)) if fg else None      # raw: a kitty image id, not a colour
        bg = lerp(BG, bg, self.a) if bg else None
        self.t.append(txt, Style(color=Color.from_rgb(*fg) if fg else None,
                                 bgcolor=Color.from_rgb(*bg) if bg else None,
                                 bold=bold or None, italic=italic or None))
        self.w += cell_len(txt)
        return self

    def pill(self, txt, bg, fg, bold=False, act=None):
        w0 = self.w
        self.add(PILL_L, fg=bg).add(txt, fg=fg, bg=bg, bold=bold).add(PILL_R, fg=bg)
        if act:
            self.hits.append((w0, self.w, act))
        return self

    def pad(self, n, bg=None):
        if n > self.w:
            self.add(" " * (n - self.w), bg=bg)
        return self

    def append(self, other):
        self.hits += [(a + self.w, b + self.w, act) for a, b, act in other.hits]
        self.t.append_text(other.t)
        self.w += other.w
        return self


class Canvas(Widget):
    can_focus = False
    ALLOW_SELECT = False
    DEFAULT_CSS = "Canvas { width: 100%; height: 100%; background: transparent; }"

    def render(self):
        return self.app.build(self.size.width, self.size.height)

    def on_click(self, event):
        self.app.clicked(event.x, event.y, event.chain)

    def on_mouse_move(self, event):
        self.app.hover_at(event.x, event.y)

    def on_leave(self, event):
        self.app.hover = None

    def on_mouse_scroll_down(self, event):
        self.app.scroll(1)
        event.stop()

    def on_mouse_scroll_up(self, event):
        self.app.scroll(-1)
        event.stop()


class GameUi(App):
    # with the picture behind everything, cells must not paint their own background: default (transparent)
    CSS = ("Screen { background: ansi_default; }" if GFX else "Screen { background: #%02x%02x%02x; }" % BG)
    ENABLE_COMMAND_PALETTE = False
    ALLOW_SELECT = False   # no drag-highlighting: it fights the mouse handling
    BINDINGS = [("q", "quit_app", ""), ("escape", "back", ""), ("down,j,ctrl+n", "move(0,1)", ""),
                ("up,k,ctrl+p", "move(0,-1)", ""), ("right,l", "move(1,0)", ""), ("left,h", "move(-1,0)", ""),
                ("pagedown", "page(1)", ""), ("pageup", "page(-1)", ""), ("home", "jump(0)", ""),
                ("end", "jump(-1)", ""), ("left_square_bracket", "cat(-1)", ""),
                ("right_square_bracket", "cat(1)", ""), ("enter", "play", ""), ("space,f", "fav", ""),
                Binding("tab", "menu", "", priority=True), ("s", "sort", ""), ("v", "view", ""),
                ("slash", "filter", ""), ("r", "scan", ""), ("o", "store", "")]

    def __init__(self):
        super().__init__(ansi_color=GFX)
        self.state = lib.load_state()
        self.games, self.cats = [], []
        self.cat, self.sort, self.view = 0, 0, "shelf"
        self.sel, self.top, self.follow = 0, 0, True
        self.flt, self.typing = "", False
        self.menu = None                         # {"game": g, "items": [...], "sel": 0}
        self.cols, self.vis = 1, 1
        self.note, self.note_t, self.note_kind = "", 0.0, "sub"
        self.quit_armed = 0.0
        self.pad = False
        self.hits, self.hover = {}, None
        self.gfx, self.bd, self.layer = None, None, None
        self.targets = {}                        # what the free-floating images (covers, underline) should show
        self.target_pos, self.disp_pos, self.slide = {}, {}, None
        self.ul = None                           # [x, w] of the category underline as drawn
        self.ul_goal, self.ul_t = None, 0.0
        self.cstart = 0
        self.runner = lib.Runner(self.state, lambda m, k="sub": self.call_from_thread(self.session_note, m, k))
        self.t0 = self.last_draw = self.pad_checked = time.time()

    def compose(self) -> ComposeResult:
        yield Canvas()

    async def on_mount(self):
        if GFX and self.console.color_system == "truecolor":
            from look import backdrop
            self.gfx = kgfx.Gfx(self._driver.write, lambda: self.call_from_thread(self.refresh_canvas))
            self.bd = kgfx.Backdrop(self._driver.write, lambda key, bw, bh: backdrop(key[0], bw, bh, key[1]), INTRO)
            self.layer = kgfx.Layer(self._driver.write)
        self.set_interval(1 / 30, self.tick)
        self.reload()

    # ── data ────────────────────────────────────────────────────
    def reload(self):
        keep = self.selected()["id"] if self.selected() else None
        self.games = lib.load()
        counts = {}
        for g in self.games:
            if g["kind"] == "rom":
                counts[g["short"]] = counts.get(g["short"], 0) + 1
        self.cats = [("all", "All"), ("recent", "Recent"), ("fav", "Favorites"), ("steam", "Steam")]
        self.cats += [("sys:" + s, s) for s, _ in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))]
        if any(g["kind"] == "desktop" for g in self.games):
            self.cats.append(("pc", "PC"))
        self.cat = min(self.cat, len(self.cats) - 1)
        if keep:
            for i, g in enumerate(self.items()):
                if g["id"] == keep:
                    self.sel = i
        self.refresh_canvas()

    def in_cat(self, g, key):
        return (key == "all" or (key == "recent" and g["last"] > 0) or (key == "fav" and g["fav"])
                or (key == "steam" and g["kind"] == "steam") or (key == "pc" and g["kind"] == "desktop")
                or (key.startswith("sys:") and g["kind"] == "rom" and g["short"] == key[4:]))

    def items(self):
        key = self.cats[self.cat][0] if self.cats else "all"
        out = [g for g in self.games if self.in_cat(g, key) and self.match(g)]
        mode = "recent" if key == "recent" else SORTS[self.sort][0]
        if mode == "recent":
            out.sort(key=lambda g: (-g["last"], g["name"].lower()))
        elif mode == "played":
            out.sort(key=lambda g: (-g["hours"], g["name"].lower()))
        else:
            out.sort(key=lambda g: (not g["installed"], re.sub(r"^(the|a|an) ", "", g["name"].lower())))
        return out

    def match(self, g):
        q = self.flt.lower().strip()
        return not q or all(w in f"{g['name']} {g['platform']} {g['short']}".lower() for w in q.split())

    def selected(self):
        it = self.items() if self.cats else []
        return it[self.sel] if 0 <= self.sel < len(it) else None

    # ── clock ───────────────────────────────────────────────────
    def alpha(self, delay, dur=0.22):
        return ease((time.time() - self.t0 - delay) / dur) if ANIM else 1.0

    def tick(self):
        now = time.time()
        if now - self.pad_checked > 3:
            self.pad_checked = now
            self.pad = bool(glob.glob("/dev/input/js*"))
        text_anim = not self.layer          # with the image layer, covers and underline move on their own
        moving = ANIM and (now - self.t0 < INTRO_LEN or self.typing or (self.note and now - self.note_t < 4.0)
                           or (text_anim and ((self.slide and now - self.slide["t0"] < SLIDE + 0.05) or self.ul_moving())))
        if moving or self.runner.running() or now - self.last_draw > 0.5:
            self.refresh_canvas()

    def ul_moving(self):
        return bool(self.ul) and self.ul_goal is not None and (abs(self.ul[0] - self.ul_goal[0]) > 0.3
                                                                or abs(self.ul[1] - self.ul_goal[1]) > 0.3)

    def refresh_canvas(self):
        self.last_draw = time.time()
        for c in self.query(Canvas):
            c.refresh()

    def say(self, text, kind="sub"):
        self.note, self.note_t, self.note_kind = text, time.time(), kind
        self.refresh_canvas()

    def session_note(self, msg, kind):
        """A game started or ended: show it, and re-read play time / last played."""
        self.reload()
        self.say(msg, kind)

    def intro_on(self, now=None):
        return INTRO and (now or time.time()) - self.t0 < INTRO_LEN

    def enter(self, at, dur, now=None):
        """Timing for something that enters during the intro: absolute start `at` seconds after launch."""
        now = now or time.time()
        return dict(delay=max(0.0, self.t0 + at - now), dur=dur)

    # ── drawing ─────────────────────────────────────────────────
    def build(self, W, H):
        now = time.time()
        W, H = max(W, 60), max(H, 20)
        g = ease((now - self.t0) / 0.4) if ANIM else 1.0
        items = self.items()
        self.sel = max(0, min(self.sel, len(items) - 1))
        cur = items[self.sel] if items else None
        compact = H < 32
        lines = [Ln()]
        self.targets = {}

        # top bar: categories with a sliding underline, clock
        bar, under = self.top_bar(W, g, now)
        lines += [bar, under, Ln()]

        # the selected game: title, facts, buttons
        title = self.title_zone(cur, W, g, compact)
        lines += title

        # shelf / grid / menu
        SH = max(H - 1 - 3 - len(title) - 3, 6)
        hit_rows = {}
        y0 = len(lines)
        if self.menu:
            body = self.menu_lines(W, SH, g)
        elif self.view == "grid":
            body, hit_rows = self.grid_body(items, W, SH, g)
        else:
            body = self.shelf(items, W, SH, g, now, y0)
        lines += body[:SH]
        while len(lines) < y0 + SH:
            lines.append(Ln())

        # toast / now playing, hints
        lines.append(self.toast_line(W, now))
        lines.append(self.hint_line(W, g, len(items)))
        lines.append(Ln())

        self.backdrop_for(cur, W, H)
        if self.layer:
            self.layer.set(self.targets, self.gfx.cell, W * self.gfx.cell[0], SLIDE)
        self.hits = {y: l.hits for y, l in enumerate(lines) if l.hits}
        for k, hs in hit_rows.items():
            self.hits.setdefault(y0 + k, []).extend(hs)
        out = Text(no_wrap=True, overflow="crop")
        for n, l in enumerate(lines[:H]):
            if n:
                out.append("\n")
            l.t.truncate(W, overflow="crop")          # a line a cell too wide wraps in a real terminal
            out.append_text(l.t)
        return out

    def backdrop_for(self, cur, W, H):
        if self.bd:
            self.bd.show(((cur["hero"] or cur["cover"]) if cur else None, tile_color(cur) if cur else None),
                         W, H, self.gfx.cell)

    # ── top bar ─────────────────────────────────────────────────
    def top_bar(self, W, g, now):
        ln = Ln(g * self.alpha(0, 0.2)).add(" " * MARGIN)
        under = Ln(g * self.alpha(0.05, 0.2)).add(" " * MARGIN)
        clock = Ln(ln.a)
        clock.add(time.strftime("%H:%M"), fg=P["fg"], bold=True).add("  " + time.strftime("%a %d %b"), fg=P["sub"])
        if self.pad:
            clock.add("   󰊴", fg=P["ok"])
        room = W - MARGIN * 2 - clock.w - 2
        labels = []
        for i, (key, label) in enumerate(self.cats):
            n = sum(1 for x in self.games if self.in_cat(x, key))
            labels.append((i, label, str(n)))
        widths = [cell_len(label) + 1 + len(n) + 4 for _, label, n in labels]
        start = min(self.cstart, self.cat)
        while start < self.cat and sum(widths[start:self.cat + 1]) > room:
            start += 1
        self.cstart = start
        if start:
            ln.add("‹ ", fg=P["sub"])
        goal = None
        for (i, label, n), w in zip(labels[start:], widths[start:]):
            if ln.w + w > MARGIN + room:
                ln.add("›", fg=P["sub"])
                break
            sel = i == self.cat
            w0 = ln.w
            ln.add(label, fg=P["fg"] if (sel or self.hover == ("cat", i)) else P["sub"], bold=sel)
            ln.add(" " + n, fg=P["sub"] if sel else P["dim"])
            ln.hits.append((w0, ln.w, ("cat", i)))
            if sel:
                goal = (float(w0), float(cell_len(label) + 1 + len(n)))
            ln.add("    ")
        if goal is not None:
            self.ul_goal = goal
            if self.ul is None or not ANIM:
                self.ul = list(goal)
            else:
                a = 1 - math.exp(-(now - self.ul_t) * 22) if self.ul_t else 1.0
                self.ul = [self.ul[0] + (goal[0] - self.ul[0]) * a, self.ul[1] + (goal[1] - self.ul[1]) * a]
            self.ul_t = now
            if self.layer:
                cw, ch = self.gfx.cell
                self.targets["ul"] = dict(img=self.gfx.solid_id(60 * cw, 3, P["accent"]), iw=60 * cw, ih=3, z=3,
                                          x=int(goal[0] * cw), y=2 * ch + ch // 2 - 1, w=int(goal[1] * cw))
                if self.intro_on(now):
                    self.targets["ul"].update(from_w=0, **self.enter(0.3, 0.55, now))
            else:
                under.pad(round(self.ul[0])).add("━" * max(round(self.ul[1]), 1), fg=P["accent"])
        if self.typing or self.flt:
            ln = Ln(ln.a).add(" " * MARGIN)
            cursor = "▏" if self.typing and int(now * 2) % 2 == 0 else " "
            n = len(self.items())
            ln.add("󰍉  ", fg=P["accent"]).add(clip(self.flt, W // 2) + cursor, fg=P["fg"], bold=True)
            ln.add(f"   {n} match" + ("es" if n != 1 else ""), fg=P["sub"])
        ln.pad(W - MARGIN - clock.w)
        ln.append(clock)
        return ln, under

    # ── title zone ──────────────────────────────────────────────
    def title_zone(self, x, W, g, compact):
        if x is None:
            return [Ln(g).add(" " * MARGIN + self.empty_msg(), fg=P["sub"], italic=True)] + [Ln() for _ in range(3 if compact else 6)]
        out = []
        tr = 2 if compact else 3
        cols = min(W - MARGIN * 2, kgfx.MAXCELLS)
        tid = None
        if self.layer:
            from look import title as make_title
            cw, ch = self.gfx.cell
            tid = self.gfx.art_id(("title", x["name"]), cols * cw, tr * ch, lambda w, h: make_title(x["name"], w, h))
        if tid is not None:
            self.targets["title"] = dict(img=tid, iw=cols * self.gfx.cell[0], ih=tr * self.gfx.cell[1], z=2,
                                         x=MARGIN * self.gfx.cell[0], y=4 * self.gfx.cell[1])
            if self.intro_on():
                self.targets["title"].update(from_x=-cols * self.gfx.cell[0], **self.enter(0.4, 0.75))
            out += [Ln() for _ in range(tr)]
        else:
            out += [Ln() for _ in range(tr - 1)]
            out.append(Ln(g).add(" " * MARGIN + clip(x["name"], W - 8), fg=P["fg"], bold=True))
        ln = Ln(g).add(" " * MARGIN)
        ln.add(x["platform"].upper(), fg=pcol(x["short"]), bold=True)
        facts = []
        if not x["installed"]:
            facts.append("not installed")
        if x["hours"]:
            facts.append(lib.fmt_hours(x["hours"]) + " played")
        if x["last"]:
            facts.append("last played " + lib.ago(x["last"]))
        if x.get("ach") is not None:
            facts.append(f"{x['ach']}% achievements")
        if isinstance(x.get("rating"), dict) and x["rating"].get("percent"):
            facts.append(f"{x['rating']['percent']}% positive")
        if x.get("hltb"):
            facts.append(f"~{x['hltb']:.0f} h to beat")
        for f in facts:
            if ln.w + 7 + cell_len(f) > W - MARGIN:
                break
            ln.add("   ·   ", fg=P["dim"]).add(f, fg=P["sub"])
        out.append(ln)
        if not compact:
            out.append(Ln())
        ln = Ln(g).add(" " * MARGIN)
        running = self.runner.running(x["id"])
        label = "  ▶  Playing  " if running else "  ▶  Play  " if x["installed"] else "  󰇚  Install  "
        ln.pill(label, P["ok"] if x["installed"] else P["info"], P["onAccent"], bold=True, act=("act", "play")).add("  ")
        ln.pill("  ★  Favorite  " if x["fav"] else "  ☆  Favorite  ", P["warn"] if x["fav"] else SEL,
                P["onAccent"] if x["fav"] else P["fg"], bold=x["fav"], act=("act", "fav")).add("  ")
        ln.pill("  ⋯  ", SEL, P["fg"], act=("act", "menu"))
        out.append(ln)
        if not compact:
            out.append(Ln())
        return out

    def empty_msg(self):
        if self.flt:
            return f"nothing matches “{self.flt}”  ·  esc to clear"
        key = self.cats[self.cat][0] if self.cats else ""
        return {"recent": "Nothing played yet  ·  start a game and it shows up here",
                "fav": "No favourites yet  ·  press Y (space) on a game"}.get(key, "No games found  ·  press r to rescan")

    # ── the shelf ───────────────────────────────────────────────
    def cover_width(self, r):
        cw, ch = (self.gfx.cell if self.gfx else (10, 20))
        return max(5, round(r * (ch / cw) * 2 / 3))               # a 2:3 cover, in cells

    def sizes(self, SH):
        rb = max(6, min(24, SH - 3))
        rs = max(5, round(rb * 0.72))
        return self.cover_width(rs), rs, self.cover_width(rb), rb

    _ar = {}

    def aspect(self, it):
        """Width / height of a game's cover, kept within what a shelf can hold. Read from the file header once."""
        path = it["cover"]
        if not path:
            return 2 / 3
        ar = self._ar.get(path)
        if ar is None:
            try:
                from PIL import Image
                with Image.open(path) as im:
                    ar = im.size[0] / im.size[1]
            except (OSError, ValueError, ImportError):
                ar = 2 / 3
            self._ar[path] = ar
        return min(max(ar, 0.55), 1.9)

    def shelf_layer(self, items, W, SH, g, y0):
        """The shelf as free-floating images the Layer slides by the pixel; the text here is blank except for
        the click regions. Every cover keeps its own shape at the shelf height (a wide N64 box is wide, a GBA box
        square); the selected one sits at a fixed spot, taller, and the shelf moves under it."""
        cs, rs, cb, rb = self.sizes(SH)
        cw, ch = self.gfx.cell
        hs, hb = rs * ch, rb * ch                                        # tile heights in pixels
        gap, n = 2 * cw, len(items)
        self.cols, self.vis = 1, max((W - MARGIN) // (cs + 2), 1)
        lines = [Ln(g) for _ in range(SH)]
        if not n:
            return lines
        ws = lambda it: max(round(hs * self.aspect(it)), 2)             # small / big tile widths, in pixels
        wb = lambda it: max(round(hb * self.aspect(it)), 2)
        x0 = MARGIN * cw + round(hs * 2 / 3) + gap                       # where the selected cover sits
        layout = {self.sel: (x0, "b")}
        x = x0
        for off in (1, 2):                                               # the covers before it, sliding off left
            if self.sel - off >= 0:
                x -= gap + ws(items[self.sel - off])
                layout[self.sel - off] = (x, "s")
        x, i = x0 + wb(items[self.sel]) + gap, self.sel + 1
        while i < n and x < W * cw:
            layout[i] = (x, "s")
            x += ws(items[i]) + gap
            i += 1
        sel_it = items[self.sel]
        # have the covers around the selection ready in advance, at both sizes
        for j in range(max(0, self.sel - 2), min(n, self.sel + 14)):
            self.cover_px(items[j], ws(items[j]), hs)
        for j in range(max(0, self.sel - 2), min(n, self.sel + 4)):
            self.cover_px(items[j], wb(items[j]), hb)
        bottom, hits = SH - 2, {}
        base = (y0 + bottom) * ch
        for idx, (tx, kind) in sorted(layout.items()):
            it = items[idx]
            w, h = (wb(it), hb) if kind == "b" else (ws(it), hs)
            iid = self.cover_px(it, w, h)
            if iid is not None:
                t = self.targets[("tile", it["id"])] = dict(img=iid, iw=w, ih=h, x=tx, y=base - h, z=2,
                                                             from_x=tx + hs * 2 // 3 + gap)
                if self.intro_on():                      # the cascade: each cover a beat after the one before
                    t.update(from_x=(W + 4 + max(idx - self.sel, 0) * 2) * cw,
                             **self.enter(0.65 + 0.07 * max(idx - self.sel + 1, 0), 0.7))
            if tx + w > 0:
                for k in range(round(h / ch)):
                    hits.setdefault(bottom - round(h / ch) + k, []).append((max(tx // cw, 0), -(-(tx + w) // cw), ("game", idx)))
        bw = wb(sel_it)
        self.targets["bar"] = dict(img=self.gfx.solid_id(bw, 3, P["accent"]), iw=bw, ih=3, z=3, x=x0, y=base + 3)
        if self.intro_on():
            self.targets["bar"].update(from_w=0, **self.enter(1.0, 0.5))
        for y, hs_ in hits.items():
            lines[y].hits = hs_
        return lines

    def cover_px(self, it, w, h):
        """Id of the cover at exactly w x h pixels (or the drawn stand-in when there is no artwork), once sent."""
        shade = 0.0 if it["installed"] else 0.55
        if it["cover"]:
            return self.gfx.image_px(it["cover"], w, h, "auto", shade)
        col = tile_color(it)
        col = col if it["installed"] else lerp(BG, col, 0.5)
        from look import tile_art
        return self.gfx.art_id(("art", it["id"], col), w, h, lambda ww, hh: tile_art(it["name"], it["short"], col, ww, hh))

    def cover_id(self, x, c, r):
        if x["cover"]:
            return self.gfx.image_id(x["cover"], c, r, "auto", None, 0.0 if x["installed"] else 0.55)
        return None

    def shelf(self, items, W, SH, g, now, y0=0):
        if self.layer:
            return self.shelf_layer(items, W, SH, g, y0)
        cs, rs, cb, rb = self.sizes(SH)
        gap = 2
        n = len(items)
        self.cols, self.vis = 1, max((W - MARGIN) // (cs + gap), 1)
        lines = [Ln(g) for _ in range(SH)]
        if not n:
            return lines
        # target layout: the selected cover at a fixed x, one before it, the rest after
        x0 = MARGIN + cs + gap
        target = {}
        if self.sel > 0:
            target[items[self.sel - 1]["id"]] = (x0 - cs - gap, "s", self.sel - 1)
        target[items[self.sel]["id"]] = (x0, "b", self.sel)
        x = x0 + cb + gap
        i = self.sel + 1
        while i < n and x < W:
            target[items[i]["id"]] = (x, "s", i)
            x += cs + gap
            i += 1
        tx = {k: v[0] for k, v in target.items()}
        if tx != self.target_pos:
            frm = dict(self.disp_pos) if ANIM and self.target_pos else {}
            self.slide = dict(t0=now, frm=frm)
            self.target_pos = tx
        p = ease((now - self.slide["t0"]) / SLIDE) if (self.slide and ANIM) else 1.0
        disp = {}
        for gid, (tx_, kind, idx) in target.items():
            fx = self.slide["frm"].get(gid, tx_ + cs + gap) if self.slide else tx_
            disp[gid] = fx + (tx_ - fx) * p
        self.disp_pos = disp
        bottom = SH - 2
        if self.gfx:                      # request the covers around the selection ahead of time
            for j in range(max(0, self.sel - 2), min(n, self.sel + 12)):
                self.cover_rows(items[j], cs, rs)
            for j in range(max(0, self.sel - 2), min(n, self.sel + 4)):
                self.cover_rows(items[j], cb, rb)
        hits = {}
        for gid, (tx_, kind, idx) in sorted(target.items(), key=lambda kv: disp[kv[0]]):
            x = items[idx]
            c, r = (cb, rb) if kind == "b" else (cs, rs)
            px = int(round(disp[gid]))
            rows = self.cover_rows(x, c, r)
            for k in range(r):
                y = bottom - r + k
                if not 0 <= y < SH:
                    continue
                ln = lines[y]
                ln.pad(max(px, ln.w))
                if ln.w + c > W:
                    break
                if rows:
                    for t, fg, sbg, raw in rows[k]:
                        ln.add(t, fg=fg, bg=sbg, raw=raw)
                else:
                    self.block_row(ln, x, k, c, r, None)
                hits.setdefault(y, []).append((ln.w - c, ln.w, ("game", idx)))
            ln = lines[bottom]
            ln.pad(max(px, ln.w))
            if ln.w + c <= W:
                if kind == "b":
                    ln.add("▔" * c, fg=P["accent"])
                elif self.runner.running(x["id"]):
                    ln.add("▶ playing".ljust(c)[:c], fg=P["ok"])
                elif self.hover == ("game", id(x)):
                    ln.add("▔" * c, fg=P["sub"])
                else:
                    ln.add(" " * c)
        for y, hs in hits.items():
            lines[y].hits = hs
        return lines

    def cover_rows(self, x, c, r):
        if self.gfx and x["cover"]:
            return self.gfx.rows(x["cover"], c, r, "auto", None, 0.0 if x["installed"] else 0.55)
        return None

    def block_row(self, ln, x, k, c, r, bg):
        """A game without (or before) its cover: a calm coloured tile with initials."""
        col = tile_color(x)
        if not x["installed"]:
            col = lerp(BG, col, 0.5)
        mid = r // 2
        txt = " " * c
        if k == mid:
            ini = "".join(w[0] for w in re.findall(r"[A-Za-z0-9]+", x["name"])[:3]).upper()
            txt = ini.center(c)[:c]
        elif k == r - 1:
            txt = x["short"].center(c)[:c]
        ln.add(txt, fg=lerp(col, P["fg"], 0.8), bg=col, bold=k == mid)

    # ── the grid (library view) ─────────────────────────────────
    def grid_body(self, items, W, SH, g):
        r = max(5, min(10, SH // 2 - 3))
        c = self.cover_width(r)
        tw, th = c + 2, r + 3
        cols = max(1, (W - MARGIN * 2) // tw)
        vis = max(1, SH // th)
        self.cols, self.vis = cols, vis
        n = len(items)
        nrows = (n + cols - 1) // cols
        if self.follow:
            row = self.sel // cols
            if row < self.top:
                self.top = row
            elif row >= self.top + vis:
                self.top = row - vis + 1
        self.top = max(0, min(self.top, max(nrows - vis, 0)))
        body, hits = [], {}
        for ri in range(self.top, min(nrows, self.top + vis + 1)):
            chunk = items[ri * cols:(ri + 1) * cols]
            tiles = [self.tile(x, c, r, tw, th, i == self.sel, g) for i, x in enumerate(chunk, ri * cols)]
            for j in range(th):
                if len(body) >= SH:
                    break
                ln = Ln(g).add(" " * MARGIN)
                for t in tiles:
                    ln.append(t[j])
                body.append(ln)
                hits[len(body) - 1] = [(MARGIN + k * tw, MARGIN + (k + 1) * tw, ("game", ri * cols + k))
                                       for k in range(len(chunk))]
        if self.gfx:
            for ri in range(self.top + vis + 1, min(nrows, self.top + vis + 3)):
                for x in items[ri * cols:(ri + 1) * cols]:
                    self.cover_rows(x, c, r)
        return body, hits

    def tile(self, x, c, r, tw, th, sel, g):
        bg = SEL if sel else (lerp(BG, SEL, 0.5) if self.hover == ("game", id(x)) else None)
        rows = self.cover_rows(x, c, r)
        lines = [Ln(g).add(" " * tw, bg=bg)]
        for k in range(r):
            ln = Ln(g).add(" ", bg=bg)
            if rows:
                for t, fg, sbg, raw in rows[k]:
                    ln.add(t, fg=fg, bg=sbg or bg, raw=raw)
            else:
                self.block_row(ln, x, k, c, r, bg)
            ln.add(" ", bg=bg)
            lines.append(ln)
        name = clip(x["name"], tw - 2)
        ln = Ln(g).add(" ", bg=bg)
        ln.add(name, fg=P["fg"] if sel or x["installed"] else P["dim"], bg=bg, bold=sel)
        ln.add(" " * max(tw - 1 - cell_len(name), 0), bg=bg)
        lines.append(ln)
        running = self.runner.running(x["id"])
        sub = "▶ playing" if running else ("★ " if x["fav"] else "") + (x["short"] if x["installed"] else "not installed")
        col = P["ok"] if running else P["warn"] if x["fav"] else pcol(x["short"]) if x["installed"] else P["dim"]
        ln = Ln(g).add(" ", bg=bg)
        ln.add(clip(sub, tw - 2), fg=col, bg=bg)
        ln.add(" " * max(tw - 1 - cell_len(clip(sub, tw - 2)), 0), bg=bg)
        lines.append(ln)
        return lines

    # ── bottom: toast and hints ─────────────────────────────────
    def toast_line(self, W, now):
        ln = Ln().add(" " * MARGIN)
        run = self.running_line()
        age = now - self.note_t
        if run:
            ln.add("▶ ", fg=P["ok"], bold=True).add(run, fg=P["fg"]).add("  " + SPIN[int(now * 12) % len(SPIN)], fg=P["ok"])
        elif self.note and age < 4:
            col = P["sub"] if self.note_kind == "sub" else lerp(P["sub"], P[self.note_kind], 1.0 if age < 3 else 4 - age)
            ln.add("› ", fg=P["accent"], bold=True).add(clip(self.note, W - 12), fg=col)
        return ln

    def running_line(self):
        out = []
        for gid in list(self.runner.sessions):
            s = self.runner.info(gid)
            if s:
                t = int(time.time() - s["t0"])
                out.append(f"{s['game']}  " + ("starting…" if s["phase"] == "starting" else f"{t // 3600}:{t % 3600 // 60:02d}:{t % 60:02d}"))
        return "   ".join(out)

    def hint_line(self, W, g, n):
        ln = Ln(g * self.alpha(1.3 if INTRO else 0.2, 0.4)).add(" " * MARGIN)
        if self.menu:
            hints = [("A", "choose", "menu_ok", P["ok"]), ("B", "close", "back", P["error"])]
        elif self.pad:
            hints = [("A", "play", "play", P["ok"]), ("B", "back", "back", P["error"]), ("X", "options", "menu", P["link"]),
                     ("Y", "favorite", "fav", P["warn"]), ("LB RB", "category", "cat", P["sub"]), ("Guide", "sort", "sort", P["sub"])]
        else:
            hints = [("⏎", "play", "play", P["ok"]), ("␣", "favorite", "fav", P["warn"]), ("⇥", "options", "menu", P["link"]),
                     ("[ ]", "category", "cat", P["sub"]), ("v", "view", "view", P["sub"]), ("/", "search", "filter", P["sub"]),
                     ("q", "quit", "quit_app", P["sub"])]
        pos = f"{self.sel + 1} / {n}" if n else ""
        for key, lab, act, col in hints:
            if ln.w + cell_len(key) + cell_len(lab) + 10 > W - MARGIN - len(pos) - 2:
                break
            w0 = ln.w
            ln.add(PILL_L, fg=col).add(key, fg=P["onAccent"], bg=col, bold=True).add(PILL_R, fg=col)
            ln.add(" " + lab, fg=P["sub"])
            ln.hits.append((w0, ln.w, ("act", act)))
            ln.add("    ")
        ln.pad(W - MARGIN - len(pos)).add(pos, fg=P["sub"])
        return ln

    # ── options menu ────────────────────────────────────────────
    def menu_items(self, x):
        running = self.runner.running(x["id"])
        out = [("play", "▶  Playing…" if running else "▶  Play" if x["installed"] else "󰇚  Install"),
               ("fav", "★  Remove from favorites" if x["fav"] else "☆  Add to favorites")]
        if x["kind"] == "steam":
            out.append(("store", "󰖟  Open the store page"))
        out.append(("scan", "󰑐  Rescan the library"))
        return out

    def menu_lines(self, W, h, g):
        x = self.menu["game"]
        out = [Ln(g).add(" " * MARGIN).add(clip(x["name"], 40), fg=P["fg"], bold=True), Ln()]
        for i, (key, label) in enumerate(self.menu["items"]):
            ln = Ln(g).add(" " * MARGIN)
            sel = i == self.menu["sel"]
            ln.add(PILL_L, fg=P["accent"] if sel else SEL)
            ln.add("  " + label + " " * max(34 - cell_len(label), 1), fg=P["onAccent"] if sel else P["fg"],
                   bg=P["accent"] if sel else SEL, bold=sel)
            ln.add(PILL_R, fg=P["accent"] if sel else SEL)
            ln.hits.append((MARGIN, MARGIN + 40, ("menu_item", i)))
            out.append(ln)
            out.append(Ln())
        return out

    # ── input ───────────────────────────────────────────────────
    def hit(self, x, y):
        for x0, x1, act in self.hits.get(y, ()):
            if x0 <= x < x1:
                return act
        return None

    def hover_at(self, x, y):
        a = self.hit(x, y)
        hv = None
        if a and a[0] == "game":
            its = self.items()
            hv = ("game", id(its[a[1]])) if a[1] < len(its) else None
        elif a and a[0] == "cat":
            hv = a
        if hv != self.hover:
            self.hover = hv
            self.refresh_canvas()

    def clicked(self, x, y, chain):
        a = self.hit(x, y)
        if not a:
            return
        if a[0] == "game":
            self.select(a[1])
            if chain >= 2:
                self.action_play()
        elif a[0] == "cat":
            self.goto_cat(a[1])
        elif a[0] == "menu_item":
            self.menu["sel"] = a[1]
            self.menu_ok()
        elif hasattr(self, "action_" + a[1]):
            getattr(self, "action_" + a[1])()

    def scroll(self, n):
        if self.view == "grid":
            self.follow = False
            self.top = max(0, self.top + n)
            self.refresh_canvas()
        else:
            self.select(self.sel + n)

    def check_action(self, action, parameters):
        return not self.typing

    def on_key(self, event):
        if not self.typing:
            return
        event.stop()
        event.prevent_default()
        k = event.key
        if k == "escape":
            self.typing, self.flt = False, ""
        elif k == "enter":
            self.typing = False
        elif k == "backspace":
            self.flt = self.flt[:-1]
        elif k == "ctrl+u":
            self.flt = ""
        elif event.is_printable and event.character:
            self.flt += event.character
        self.sel, self.follow = 0, True
        self.refresh_canvas()

    # ── actions ─────────────────────────────────────────────────
    def select(self, i):
        n = len(self.items())
        self.sel = max(0, min(i, n - 1))
        self.follow = True
        self.quit_armed = 0.0
        self.refresh_canvas()

    def action_move(self, dx, dy):
        if self.menu:
            self.menu["sel"] = (self.menu["sel"] + dy + dx) % len(self.menu["items"])
            return self.refresh_canvas()
        n = len(self.items())
        if not n:
            return
        if self.view == "grid":
            i = self.sel + dx + dy * self.cols
            if dy and i >= n and self.sel // self.cols < (n - 1) // self.cols:
                i = n - 1                          # stepping down onto a shorter last row
            if not 0 <= i < n:
                i = self.sel
            return self.select(i)
        self.select(self.sel + dx + dy * 6)        # on the shelf up/down skip ahead

    def action_page(self, d):
        if self.menu:
            return
        step = max(self.vis * self.cols - self.cols, 1) if self.view == "grid" else 20
        self.select(self.sel + d * step)

    def action_jump(self, where):
        self.select(0 if where == 0 else 10 ** 6)

    def goto_cat(self, i):
        i %= max(len(self.cats), 1)
        if i != self.cat:
            self.cat, self.sel, self.top, self.follow = i, 0, 0, True
            self.menu = None
            self.slide = None
            self.target_pos = {}
        self.refresh_canvas()

    def action_cat(self, d=1):
        self.goto_cat(self.cat + (d if isinstance(d, int) else 1))

    def action_sort(self):
        self.sort = (self.sort + 1) % len(SORTS)
        self.sel = 0
        self.say(f"Sorted: {SORTS[self.sort][1]}")

    def action_view(self):
        self.view = "grid" if self.view == "shelf" else "shelf"
        self.top, self.follow = 0, True
        self.target_pos = {}
        self.say("Library grid" if self.view == "grid" else "Shelf")

    def action_filter(self):
        self.typing = True
        self.refresh_canvas()

    def action_fav(self):
        x = self.selected()
        if not x:
            return
        x["fav"] = not x["fav"]
        (self.state["fav"].add if x["fav"] else self.state["fav"].discard)(x["id"])
        lib.save_state(self.state)
        if self.menu:
            self.menu["items"] = self.menu_items(x)
        self.say(("★ " if x["fav"] else "Removed from favorites: ") + x["name"], "warn" if x["fav"] else "sub")

    def action_menu(self):
        x = self.selected()
        if x and not self.menu:
            self.menu = dict(game=x, items=self.menu_items(x), sel=0)
        self.refresh_canvas()

    def menu_ok(self):
        key = self.menu["items"][self.menu["sel"]][0]
        self.menu = None
        {"play": self.action_play, "fav": self.action_fav, "store": self.action_store, "scan": self.action_scan}[key]()
        self.refresh_canvas()

    def action_store(self):
        x = self.selected()
        if x and x["kind"] == "steam":
            subprocess.Popen(["xdg-open", f"https://store.steampowered.com/app/{x['appid']}"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            self.say("Opened the store page", "ok")

    def action_menu_ok(self):
        if self.menu:
            self.menu_ok()

    def action_play(self):
        if self.menu:
            return self.menu_ok()
        x = self.selected()
        if not x:
            return
        ok, msg = self.runner.start(x)
        self.say(msg[0].upper() + msg[1:], "ok" if ok else "error")
        if ok and QUIT_ON_LAUNCH:
            self.runner.release_on_exit()
            self.exit()

    def action_back(self):
        if self.menu:
            self.menu = None
        elif self.flt:
            self.flt, self.sel = "", 0
        elif time.time() - self.quit_armed < 2.5:
            return self.action_quit_app()
        else:
            self.quit_armed = time.time()
            self.say("Press B / esc again to leave", "warn")
        self.refresh_canvas()

    def action_quit_app(self):
        self.runner.release_on_exit()
        self.exit()

    def action_scan(self):
        self.say("Rescanning…", "warn")
        self.run_worker(self.rescan())

    async def rescan(self):
        for cmd in ("bigpicture-rom-scrape", "bigpicture-steam-library-scrape"):
            try:
                p = await asyncio.create_subprocess_exec(cmd, stdin=asyncio.subprocess.DEVNULL,
                                                         stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
                await asyncio.wait_for(p.wait(), 120)
            except (OSError, asyncio.TimeoutError):
                pass
        await asyncio.get_running_loop().run_in_executor(None, self.reload)
        self.say(f"{len(self.games)} games in the library", "ok")


if __name__ == "__main__":
    GameUi().run(mouse=True)
