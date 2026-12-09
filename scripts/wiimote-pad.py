#!/usr/bin/env python3
"""wiimote-pad: each connected Wii Remote becomes a virtual Xbox 360 pad.

Steam Input doesn't support Wii Remotes at all, so on its own a remote can't
drive Big Picture. The kernel's hid-wiimote driver turns a paired remote into
evdev devices ("Nintendo Wii Remote", "... Nunchuk", "... Classic
Controller", plus IR/accelerometer ones this ignores). This reads them and
writes one uinput Xbox 360 pad per remote, which Steam picks up like any
Xbox pad (a Steam virtual pad per remote, so several remotes are several
players).

Layout, remote held upright like a TV remote:
  A -> A (confirm)        B (trigger) -> B (back)
  1 -> X                  2 -> Y
  + -> Start              - -> Back           Home -> Guide (Steam button)
  D-pad -> D-pad
  Nunchuk: stick -> left stick, C -> LB, Z -> LT
  Classic Controller: by position (its b, the bottom button, is A), sticks,
  L/R -> LB/RB, ZL/ZR -> LT/RT, +/-/Home as above.

While Dolphin runs, the pads are removed: Dolphin talks to the remotes
itself (pointer, motion, speaker, extensions), and the prep script
(bigpicture-controller-prep.py) gives the Wii slots after the real remotes to
Steam's pads, which would otherwise count the bridge pads too. The remotes'
evdev nodes stay grabbed throughout, so nothing reads their D-pad as arrow
keys.

Written from the kernel's hid-wiimote source (key and axis codes) without a
remote at hand: the Classic Controller's button codes and every axis
direction are the parts to check first with real hardware.
"""
import glob
import os
import select
import time

import evdev
from evdev import AbsInfo, UInput
from evdev import ecodes as e

RESCAN = 2.0       # seconds between looks for new or gone remotes
DOLPHIN_CHECK = 0.5

STICK = AbsInfo(value=0, min=-32768, max=32767, fuzz=16, flat=128, resolution=0)
TRIGGER = AbsInfo(value=0, min=0, max=255, fuzz=0, flat=0, resolution=0)
HAT = AbsInfo(value=0, min=-1, max=1, fuzz=0, flat=0, resolution=0)
CAPS = {
    e.EV_KEY: [e.BTN_SOUTH, e.BTN_EAST, e.BTN_NORTH, e.BTN_WEST, e.BTN_TL, e.BTN_TR,
               e.BTN_SELECT, e.BTN_START, e.BTN_MODE, e.BTN_THUMBL, e.BTN_THUMBR],
    e.EV_ABS: [(e.ABS_X, STICK), (e.ABS_Y, STICK), (e.ABS_RX, STICK), (e.ABS_RY, STICK),
               (e.ABS_Z, TRIGGER), (e.ABS_RZ, TRIGGER), (e.ABS_HAT0X, HAT), (e.ABS_HAT0Y, HAT)],
}

# Input key -> output key, or ("trigger", output axis) for a digital trigger.
CORE_KEYS = {
    e.BTN_A: e.BTN_SOUTH, e.BTN_B: e.BTN_EAST,
    e.BTN_1: e.BTN_WEST, e.BTN_2: e.BTN_NORTH,
    e.KEY_NEXT: e.BTN_START, e.KEY_PREVIOUS: e.BTN_SELECT, e.BTN_MODE: e.BTN_MODE,
}
NUNCHUK_KEYS = {e.BTN_C: e.BTN_TL, e.BTN_Z: ("trigger", e.ABS_Z)}
# hid-wiimote reports the Classic Controller's buttons by their labels
# (BTN_A = "a", the right one); mapped here by position, as on an Xbox pad.
CLASSIC_KEYS = {
    e.BTN_B: e.BTN_SOUTH, e.BTN_A: e.BTN_EAST, e.BTN_Y: e.BTN_WEST, e.BTN_X: e.BTN_NORTH,
    e.BTN_TL: e.BTN_TL, e.BTN_TR: e.BTN_TR,
    e.BTN_TL2: ("trigger", e.ABS_Z), e.BTN_TR2: ("trigger", e.ABS_RZ),
    e.KEY_NEXT: e.BTN_START, e.KEY_PREVIOUS: e.BTN_SELECT, e.BTN_MODE: e.BTN_MODE,
}
# D-pad keys -> (hat axis, direction); the core remote and the Classic
# Controller both use the arrow keys, some kernels BTN_DPAD_*.
DPAD = {
    e.KEY_UP: (e.ABS_HAT0Y, -1), e.KEY_DOWN: (e.ABS_HAT0Y, 1),
    e.KEY_LEFT: (e.ABS_HAT0X, -1), e.KEY_RIGHT: (e.ABS_HAT0X, 1),
    e.BTN_DPAD_UP: (e.ABS_HAT0Y, -1), e.BTN_DPAD_DOWN: (e.ABS_HAT0Y, 1),
    e.BTN_DPAD_LEFT: (e.ABS_HAT0X, -1), e.BTN_DPAD_RIGHT: (e.ABS_HAT0X, 1),
}
# Input axis -> (output axis, kind). Sticks report up as positive, an Xbox
# pad down as positive, hence the flipped Y axes.
NUNCHUK_AXES = {e.ABS_HAT0X: (e.ABS_X, "stick"), e.ABS_HAT0Y: (e.ABS_Y, "stick-flip")}
CLASSIC_AXES = {
    e.ABS_HAT1X: (e.ABS_X, "stick"), e.ABS_HAT1Y: (e.ABS_Y, "stick-flip"),
    e.ABS_HAT2X: (e.ABS_RX, "stick"), e.ABS_HAT2Y: (e.ABS_RY, "stick-flip"),
    e.ABS_HAT3X: (e.ABS_Z, "trigger"), e.ABS_HAT3Y: (e.ABS_RZ, "trigger"),
}
KINDS = {
    "Nintendo Wii Remote": ("core", CORE_KEYS, {}),
    "Nintendo Wii Remote Nunchuk": ("nunchuk", NUNCHUK_KEYS, NUNCHUK_AXES),
    "Nintendo Wii Remote Classic Controller": ("classic", CLASSIC_KEYS, CLASSIC_AXES),
}


def log(msg):
    print(f"wiimote-pad: {msg}", flush=True)


def dolphin_running():
    for cmd in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            with open(cmd, "rb") as f:
                if b"dolphin-emu" in f.read().split(b"\0")[0]:
                    return True
        except OSError:
            continue
    return False


def hid_parent(path):
    """The HID device a remote's evdev node belongs to (one per remote)."""
    try:
        return os.path.realpath(f"/sys/class/input/{os.path.basename(path)}/device/device")
    except OSError:
        return None


class Remote:
    """One Wii Remote (with whatever extension is plugged in) and its pad."""

    def __init__(self, parent, number):
        self.parent = parent
        self.number = number
        self.devices = {}          # evdev path -> (InputDevice, keys map, axes map)
        self.pad = None
        self.keys_down = {}        # output key -> set of input keys holding it
        self.hat = {e.ABS_HAT0X: {}, e.ABS_HAT0Y: {}}   # axis -> {input key: direction}

    def add(self, dev, keys, axes):
        try:
            dev.grab()             # nobody else reads the D-pad as arrow keys
        except OSError:
            pass
        self.devices[dev.path] = (dev, keys, axes)

    def remove(self, path):
        entry = self.devices.pop(path, None)
        if entry:
            try:
                entry[0].close()
            except OSError:
                pass

    def open_pad(self):
        if self.pad is None:
            self.pad = UInput(CAPS, name=f"Wii Remote {self.number} (virtual pad)",
                              vendor=0x045E, product=0x028E, version=0x110, bustype=e.BUS_USB)
            log(f"remote {self.number}: pad created")

    def close_pad(self):
        if self.pad is not None:
            self.pad.close()
            self.pad = None
            self.keys_down.clear()
            for held in self.hat.values():
                held.clear()
            log(f"remote {self.number}: pad removed")

    def close(self):
        self.close_pad()
        for path in list(self.devices):
            self.remove(path)

    def emit(self, etype, code, value):
        if self.pad is not None:
            self.pad.write(etype, code, value)

    def handle(self, path, ev):
        _, keys, axes = self.devices[path]
        if ev.type == e.EV_KEY and ev.value in (0, 1):
            if ev.code in DPAD:
                axis, direction = DPAD[ev.code]
                held = self.hat[axis]
                if ev.value:
                    held[ev.code] = direction
                else:
                    held.pop(ev.code, None)
                total = sum(held.values())
                self.emit(e.EV_ABS, axis, (total > 0) - (total < 0))
            elif ev.code in keys:
                out = keys[ev.code]
                if isinstance(out, tuple):        # digital trigger
                    self.emit(e.EV_ABS, out[1], 255 if ev.value else 0)
                else:
                    holders = self.keys_down.setdefault(out, set())
                    (holders.add if ev.value else holders.discard)(ev.code)
                    self.emit(e.EV_KEY, out, 1 if holders else 0)
            else:
                return
        elif ev.type == e.EV_ABS and ev.code in axes:
            out, kind = axes[ev.code]
            info = self.devices[path][0].absinfo(ev.code)
            span = max(1, info.max - info.min)
            if kind == "trigger":
                value = round((ev.value - info.min) * 255 / span)
                value = max(0, min(255, value))
            else:
                centre = (info.max + info.min) / 2
                half = max(1, span / 2)
                value = int((ev.value - centre) / half * 32767)
                if kind == "stick-flip":
                    value = -value
                value = max(-32768, min(32767, value))
            self.emit(e.EV_ABS, out, value)
        else:
            return
        self.emit(e.EV_SYN, e.SYN_REPORT, 0)


def scan(remotes):
    """Open new remote devices, drop ones that are gone."""
    seen = set()
    for path in evdev.list_devices():
        try:
            dev = evdev.InputDevice(path)
        except OSError:
            continue
        kind = KINDS.get(dev.name)
        if kind is None:
            dev.close()
            continue
        seen.add(path)
        parent = hid_parent(path)
        remote = remotes.get(parent)
        if remote is None:
            used = {r.number for r in remotes.values()}
            number = next(n for n in range(1, 16) if n not in used)
            remote = remotes[parent] = Remote(parent, number)
            log(f"remote {number}: connected")
        if path in remote.devices:
            dev.close()
            continue
        remote.add(dev, kind[1], kind[2])
        log(f"remote {remote.number}: {kind[0]} attached")
    for parent, remote in list(remotes.items()):
        for path in list(remote.devices):
            if path not in seen:
                remote.remove(path)
        core = any(d[0].name == "Nintendo Wii Remote" for d in remote.devices.values())
        if not core:
            remote.close()
            del remotes[parent]
            log(f"remote {remote.number}: disconnected")


def main():
    remotes = {}
    last_scan = 0.0
    last_check = 0.0
    paused = False
    try:
        while True:
            now = time.monotonic()
            if now - last_scan >= RESCAN:
                scan(remotes)
                last_scan = now
            if now - last_check >= DOLPHIN_CHECK:
                paused = dolphin_running()
                last_check = now
            for remote in remotes.values():
                if paused:
                    remote.close_pad()
                else:
                    remote.open_pad()
            fds = {}
            for remote in remotes.values():
                for path, (dev, _, _) in remote.devices.items():
                    fds[dev.fd] = (remote, path, dev)
            if not fds:
                time.sleep(RESCAN)
                continue
            ready, _, _ = select.select(list(fds), [], [], DOLPHIN_CHECK)
            for fd in ready:
                remote, path, dev = fds[fd]
                try:
                    for ev in dev.read():
                        if not paused:
                            remote.handle(path, ev)
                except OSError:
                    remote.remove(path)    # unplugged; the next scan tidies up
    finally:
        for remote in remotes.values():
            remote.close()


if __name__ == "__main__":
    main()
