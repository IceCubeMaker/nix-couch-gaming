#!/usr/bin/env python3
"""inviteui: a Remote Play Together guest link for the running game as a QR code, opened by a controller chord.
Y (Space) restarts the game so guests who joined since get their controllers (Gopher64 and Cemu only see pads
that were there at launch). Built on guikit."""
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "guikit"))      # in the store the two files sit side by side
sys.path.insert(0, here)
import guikit  # noqa: E402
from guikit import Gtk, GLib  # noqa: E402

SHOW_SECONDS = 90  # long enough to scan; the game keeps running behind it


class App:
    def __init__(self, app, kit):
        self.kit = kit
        win = self.win = kit.app_window(app, "Play together", 560, 0)
        win.set_keep_above(True)  # over the fullscreen emulator
        kit.keys(win, {"esc": win.close, "space": self.restart})
        kit.pad_ui(win)  # the pad drives this popup even though a game is running

        self.body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        self.body.pack_start(kit.label("Making a guest link…", "gk-h2", xalign=0.5), False, False, 0)
        win.box.pack_start(kit.page(self.body), True, True, 0)
        win.box.pack_start(kit.hints([("Y", "restart game for new players"), ("esc", "close")]), False, False, 0)
        kit.open_anim(win)
        guikit.bg(self.make_link, self.show)
        GLib.timeout_add_seconds(SHOW_SECONDS, self.close)

    def make_link(self):
        # share waits up to ~40 s for the service and the link
        return guikit.sh("/run/current-system/sw/bin/play-together", "share", timeout=60)

    def show(self, r):
        k = self.kit
        for child in self.body.get_children():
            self.body.remove(child)
        code, out = r
        url = out.strip().splitlines()[-1] if code == 0 and out.strip() else ""
        if url.startswith("https://"):
            self.body.pack_start(k.label("Scan, then send the link to a friend", "gk-h2", xalign=0.5), False, False, 0)
            self.body.pack_start(k.qr(url, 420), False, False, 0)
            self.body.pack_start(k.label(url, "gk-mono", xalign=0.5), False, False, 0)
            self.body.pack_start(k.label("They open it in Steam or the free Steam Link app. One link per friend: hold both sticks in again for the next one.",
                                         "gk-caption", xalign=0.5), False, False, 0)
        else:
            self.body.pack_start(k.empty("⚠", out.strip() or "No guest link: play-together failed"), False, False, 0)
        self.body.show_all()

    def restart(self, *_):
        guikit.bg(lambda: guikit.sh("/run/current-system/sw/bin/play-together", "restart", timeout=10), self.restarted)

    def restarted(self, r):
        code, out = r
        if code == 0:
            self.close()
            return
        for child in self.body.get_children():
            self.body.remove(child)
        self.body.pack_start(self.kit.empty("⚠", out.strip() or "Couldn't restart the game"), False, False, 0)
        self.body.show_all()

    def close(self):
        self.win.close()
        return False


def build(app):
    kit = guikit.Kit("inviteui")
    return App(app, kit).win


if __name__ == "__main__":
    guikit.run_app("local.inviteui", build)
