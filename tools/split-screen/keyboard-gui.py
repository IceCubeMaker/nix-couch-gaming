#!/usr/bin/env python3
"""split-screen keyboard: an on-screen keyboard over one player's bottom screen, driven by
that player's pad (or the keyboard for testing). Writes the typed text to --out on OK.
Built on guikit (tools/guikit): never write GTK CSS or colours here."""
import argparse
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "guikit"))      # in the store the two files sit side by side
sys.path.insert(0, here)
import guikit  # noqa: E402
from guikit import Gdk, GLib, Gtk  # noqa: E402

STATE = {"code": 1, "done": False, "text": ""}


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument("--x", type=int, default=0)
    p.add_argument("--y", type=int, default=0)
    p.add_argument("--w", type=int, default=712)
    p.add_argument("--h", type=int, default=532)
    p.add_argument("--out", required=True)
    p.add_argument("--pad")
    p.add_argument("--name", default="")
    p.add_argument("--role", default="accent")
    p.add_argument("--hint", default="Enter text")
    p.add_argument("--max", type=int, default=20)
    return p.parse_args()


def build(app, args):
    kit = guikit.Kit("split-screen-keyboard")
    win = kit.window(app, "split-screen keyboard", args.w, args.h, show=False)
    win.set_keep_above(True)
    win.set_accept_focus(False)
    win.set_focus_on_map(False)
    win.set_skip_taskbar_hint(True)
    win.set_skip_pager_hint(True)
    win.set_default_size(args.w, args.h)
    win.set_size_request(args.w, args.h)
    win.move(args.x, args.y)

    text = [STATE["text"]]
    shift = [False]
    sel = [0, 0]
    repeat = {"id": None, "dir": (0, 0)}
    pad = {"dev": None, "watch": None, "reopen": None, "raw": {"hx": 0, "hy": 0, "x": 0, "y": 0}}

    outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=kit.token("gap"))
    win.box.pack_start(outer, True, True, 0)

    head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=kit.token("gap"))
    if args.name:
        head.pack_start(kit.chip(args.name, args.role), False, False, 0)
    head.pack_start(kit.label(args.hint, "gk-caption", 0.0), False, False, 0)
    outer.pack_start(head, False, False, 0)

    text_label = kit.label("_", "gk-h1", 0.5)
    outer.pack_start(text_label, False, False, 0)

    def update_text():
        text_label.set_text(text[0] + "_")

    rows = [list("1234567890"), list("qwertyuiop"), list("asdfghjkl'"),
            list("zxcvbnm,.-")]
    key_rows = [[{"kind": "char", "char": c} for c in r] for r in rows]
    key_rows.append([{"kind": "shift"}, {"kind": "space", "label": "Space"},
                     {"kind": "backspace", "label": "\u232b"}, {"kind": "ok", "label": "OK"}])

    grid = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=max(2, kit.token("gap")))

    def refresh_selection():
        for r in key_rows:
            for k in r:
                b = k.get("button")
                if b is None:
                    continue
                ctx = b.get_style_context()
                if k is key_rows[sel[0]][sel[1]]:
                    ctx.add_class("primary")
                else:
                    ctx.remove_class("primary")

    def insert(ch):
        if len(text[0]) >= args.max:
            return
        if shift[0] and ch.isalpha():
            ch = ch.upper()
        text[0] += ch
        update_text()

    def backspace():
        if text[0]:
            text[0] = text[0][:-1]
            update_text()

    def toggle_shift():
        shift[0] = not shift[0]
        for r in key_rows:
            for k in r:
                if k["kind"] == "char" and k["char"].isalpha():
                    k["label_widget"].set_text(k["char"].upper() if shift[0] else k["char"])

    def finish(ok):
        if STATE["done"]:
            return
        STATE["done"] = True
        if ok:
            try:
                d = os.path.dirname(os.path.abspath(args.out))
                os.makedirs(d, exist_ok=True)
                with open(args.out, "w", encoding="utf-8") as f:
                    f.write(text[0])
                STATE["code"] = 0
            except OSError as e:
                print("keyboard: cannot write %s: %s" % (args.out, e), file=sys.stderr)
                STATE["code"] = 1
        else:
            STATE["code"] = 1
        app.quit()

    def press(r, c):
        sel[0], sel[1] = r, c
        refresh_selection()
        k = key_rows[r][c]
        kind = k["kind"]
        if kind == "char":
            insert(k["char"])
        elif kind == "space":
            insert(" ")
        elif kind == "backspace":
            backspace()
        elif kind == "shift":
            toggle_shift()
        elif kind == "ok":
            finish(True)

    def move_horizontal(d):
        r, c = sel
        sel[1] = (c + d) % len(key_rows[r])
        refresh_selection()

    def move_vertical(d):
        r, c = sel
        r = max(0, min(len(key_rows) - 1, r + d))
        sel[0] = r
        sel[1] = min(c, len(key_rows[r]) - 1)
        refresh_selection()

    def activate_selected():
        press(sel[0], sel[1])

    for ri, row in enumerate(key_rows):
        line = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=max(2, kit.token("gap")))
        line.set_homogeneous(ri < 4)
        line.set_vexpand(True)
        for ci, k in enumerate(row):
            label = k.get("char", "") or k.get("label", "")
            b = kit.button(label, lambda _b, r=ri, c=ci: press(r, c))
            b.set_hexpand(True)
            b.set_vexpand(True)
            child = b.get_child()
            if child is not None:
                if k["kind"] == "char":
                    child.get_style_context().add_class("gk-h2")
                k["label_widget"] = child
            k["button"] = b
            line.pack_start(b, True, True, 0)
        grid.pack_start(line, True, True, 0)

    outer.pack_start(grid, True, True, 0)
    refresh_selection()
    update_text()

    def on_key(_w, ev):
        kv = ev.keyval
        if kv == Gdk.KEY_Left:
            move_horizontal(-1)
        elif kv == Gdk.KEY_Right:
            move_horizontal(1)
        elif kv == Gdk.KEY_Up:
            move_vertical(-1)
        elif kv == Gdk.KEY_Down:
            move_vertical(1)
        elif kv in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            activate_selected()
        elif kv == Gdk.KEY_BackSpace:
            backspace()
        elif kv == Gdk.KEY_Escape:
            finish(False)
        else:
            return False
        return True

    win.connect("key-press-event", on_key)

    # ---- controller ----
    def stop_repeat():
        if repeat["id"] is not None:
            GLib.source_remove(repeat["id"])
            repeat["id"] = None

    def repeat_step():
        dx, dy = repeat["dir"]
        if dx == 0 and dy == 0:
            repeat["id"] = None
            return False
        if dy:
            move_vertical(dy)
        elif dx:
            move_horizontal(dx)
        return True

    def set_direction(dx, dy):
        if (dx, dy) == repeat["dir"]:
            return
        repeat["dir"] = (dx, dy)
        stop_repeat()
        if dx or dy:
            if dy:
                move_vertical(dy)
            elif dx:
                move_horizontal(dx)
            repeat["id"] = GLib.timeout_add(150, repeat_step)

    def axis_direction():
        raw = pad["raw"]
        hx = 1 if raw["hx"] > 0 else -1 if raw["hx"] < 0 else 0
        hy = 1 if raw["hy"] > 0 else -1 if raw["hy"] < 0 else 0
        sx = 1 if raw["x"] > 20000 else -1 if raw["x"] < -20000 else 0
        sy = 1 if raw["y"] > 20000 else -1 if raw["y"] < -20000 else 0
        set_direction(hx or sx, hy or sy)

    def on_pad(_fd, _cond):
        d = pad["dev"]
        try:
            events = d.read()
        except BlockingIOError:
            return True
        except OSError:
            close_pad()
            pad["reopen"] = GLib.timeout_add_seconds(1, try_open)
            return False
        ec = evdev.ecodes
        for ev in events:
            if ev.type == ec.EV_ABS:
                if ev.code == ec.ABS_HAT0X:
                    pad["raw"]["hx"] = ev.value
                elif ev.code == ec.ABS_HAT0Y:
                    pad["raw"]["hy"] = ev.value
                elif ev.code == ec.ABS_X:
                    pad["raw"]["x"] = ev.value
                elif ev.code == ec.ABS_Y:
                    pad["raw"]["y"] = ev.value
                else:
                    continue
                axis_direction()
            elif ev.type == ec.EV_KEY and ev.value == 1:
                if ev.code == ec.BTN_EAST:
                    activate_selected()
                elif ev.code == ec.BTN_SOUTH:
                    backspace()
                elif ev.code == ec.BTN_WEST:
                    insert(" ")
                elif ev.code == ec.BTN_NORTH:
                    toggle_shift()
                elif ev.code == ec.BTN_START:
                    finish(True)
                elif ev.code == ec.BTN_SELECT:
                    finish(False)
        return True

    def close_pad():
        stop_repeat()
        repeat["dir"] = (0, 0)
        pad["raw"] = {"hx": 0, "hy": 0, "x": 0, "y": 0}
        if pad["watch"] is not None:
            GLib.source_remove(pad["watch"])
            pad["watch"] = None
        if pad["dev"] is not None:
            try:
                pad["dev"].close()
            except OSError:
                pass
            pad["dev"] = None

    def try_open():
        pad["reopen"] = None
        try:
            d = evdev.InputDevice(args.pad)
            os.set_blocking(d.fd, False)   # python-evdev has no portable set_blocking here
            try:
                d.grab()   # the game under the dialog must not also see these presses
            except OSError:
                pass
        except OSError:
            pad["reopen"] = GLib.timeout_add_seconds(1, try_open)
            return False
        pad["dev"] = d
        pad["watch"] = GLib.io_add_watch(d.fd, GLib.IO_IN, on_pad)
        return False

    if args.pad:
        global evdev
        try:
            import evdev  # noqa: F401
        except ImportError:
            print("keyboard: python-evdev missing, no controller input", file=sys.stderr)
        else:
            try_open()

    return win


def main():
    args = parse_args()
    # one keyboard per player can be open at once: give each its own app id
    guikit.run_app("local.split-screen-keyboard-p" + str(os.getpid()),
                   lambda app: build(app, args), argv=sys.argv[:1])
    sys.exit(STATE["code"])


if __name__ == "__main__":
    main()
