#!/usr/bin/env python3
"""split-screen-labels SPEC.json | --backdrop [FRAMES.json]: player names over split-screen
tiles, or the backdrop behind them with a coloured frame per screen. SPEC is a list of
{"text": name, "role": palette role, "x": px, "y": px, "inside": bool}, one small chip each
(smaller and translucent when it sits on a screen), kept above the
emulators and never focused (the pads follow the focused emulator). Runs until killed;
started and stopped by split-screen (scripts/split-screen/split-screen.py). Built on guikit."""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "guikit"))      # in the store the two files sit side by side
sys.path.insert(0, here)
import guikit  # noqa: E402
from guikit import Gtk  # noqa: E402

BACKDROP = sys.argv[1:2] == ["--backdrop"]
_spec = sys.argv[2] if BACKDROP else sys.argv[1] if len(sys.argv) > 1 else None
SPEC = json.load(open(_spec)) if _spec else []


def label_window(app, kit, spec):
    win = kit.window(app, "split-screen label", 1, 1, show=False)
    win.set_keep_above(True)
    win.set_accept_focus(False)
    win.set_focus_on_map(False)
    win.set_skip_taskbar_hint(True)
    win.set_skip_pager_hint(True)
    chip = kit.chip(spec["text"], spec.get("role", "accent"))
    if spec.get("inside"):
        # on top of the game: smaller, and see-through where a compositor runs
        chip.get_style_context().add_class("gk-caption")
        win.set_opacity(0.6)
    win.box.pack_start(chip, False, False, 0)
    win.move(int(spec["x"]), int(spec["y"]))
    win.show_all()
    return win


def backdrop_window(app, kit, frames):
    """A plain panel over the whole screen, so the gaps between the screens
    don't show Big Picture, with a coloured frame per screen in its player's
    colour (frames: {"x", "y", "w", "h", "role"}, the screen's area; the
    emulator window inside it leaves the frame's edge showing). Normal layer:
    split-screen raises the emulator windows over it (a "below" window would
    sit under Big Picture too)."""
    win = kit.window(app, "split-screen backdrop", 1, 1, show=False)
    win.set_accept_focus(False)
    win.set_focus_on_map(False)
    screen = win.get_screen()
    win.set_default_size(screen.get_width(), screen.get_height())
    area = Gtk.DrawingArea()

    def draw(_, cr):
        # Black, not the theme's background: these are the bars around a game
        # picture (letterbox), which every emulator draws black too; the
        # dark-blue panel framed the 3DS screens on the TV (2026-12-22).
        cr.set_source_rgb(0, 0, 0)
        cr.paint()
        for f in frames:
            cr.set_source_rgb(*kit.rgb(f.get("role", "accent")))
            cr.rectangle(f["x"], f["y"], f["w"], f["h"])
            cr.fill()
    area.connect("draw", draw)
    kit.on_change(lambda *_: area.queue_draw(), area)
    win.box.pack_start(area, True, True, 0)
    win.move(0, 0)
    win.show_all()
    return win


def build(app):
    kit = guikit.Kit("split-screen-labels")
    if BACKDROP:
        return backdrop_window(app, kit, SPEC)
    wins = [label_window(app, kit, s) for s in SPEC]
    return wins[0] if wins else kit.window(app, "split-screen label", 1, 1, show=False)


if __name__ == "__main__":
    # Two can run at once (backdrop + labels), so each gets its own app id, and
    # the pid is in it too: split-screen starts the new process before stopping
    # the old one, and GTK hands a second process with the same id to the first
    # (single instance per id), leaving the old backdrop's frames on screen
    # after a player joins or leaves.
    mode = "backdrop" if BACKDROP else "labels"
    guikit.run_app("local.split-screen-" + mode + "-p" + str(os.getpid()), build, argv=sys.argv[:1])
