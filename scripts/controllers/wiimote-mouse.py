#!/usr/bin/env python3
"""wiimote-mouse.py — point at the screen with a Wii Remote and sensor bar.

Once a Wii Remote is paired and connected, the kernel's own hid-wiimote
driver exposes two evdev devices for it: "Wii Remote" (buttons/D-pad) and
"Wii Remote IR" (the built-in camera, reporting up to 4 tracked points as
ABS_HAT0X/Y..ABS_HAT3X/Y). Opening the IR device is what turns the camera
on -- see wiimod_ir_open() in the kernel's drivers/hid/hid-wiimote-modules.c
-- so this script needs no sysfs setup of its own, just to open it.

The pointer math is the same idea the Wii itself uses: with the sensor
bar's two IR dots both in view, their midpoint tells you where dead-center
of the bar is in the camera's own image; how far that midpoint sits from
the image's true center is how far off-aim the remote is, which maps
linearly to a screen position. The camera image is mirrored left/right
relative to the room (pointing right moves the bar's image left in the
remote's own view) and its vertical center needs a fixed correction
depending on whether the bar sits above or below the screen -- both
handled below. This whole approach only works with exactly the two sensor
bar dots in view: with fewer than 2 points tracked the pointer just holds
its last position, the same as a real Wii remote pointed off the sensor
bar's range.

None of this has been run against real hardware (no Wii Remote in this
environment) -- the IR device name/axes/sentinel value are taken from the
kernel driver's source and the Wiimote community's long-documented "0x3ff
means not tracked" camera behaviour, not verified end to end. The
sensor-bar-position vertical offset (BAR_OFFSET below) is a reasonable
starting guess, not a measured constant; if the cursor reads consistently
high or low, nudge WIIMOTE_BAR_OFFSET (0.0-0.5) via the systemd service's
environment.

Goes quiet the same way gamepad-nav.py does: while GAMEPAD_GAME_MARKER
exists (default /tmp/bigpicture-game-active) or GAMEPAD_PAUSED=1, so
moving the desktop pointer around never fights a fullscreen game.

Run as a user service (see modules/controllers/wiimote-mouse.nix). Diagnostic flag:
  --list    print detected Wii Remote devices and exit
"""

import os
import select
import sys
import time

import evdev
from evdev import AbsInfo, ecodes as e
from evdev import InputDevice, UInput

MARKER = os.environ.get("GAMEPAD_GAME_MARKER", "/tmp/bigpicture-game-active")

# The Wii Remote's own IR sensor reports 0x3ff (1023) for a point it isn't
# currently tracking on both axes -- a property of the camera chip itself,
# not something hid-wiimote filters (it passes the raw value straight
# through). Anything at or above this is "not visible", not a real position.
NOT_VISIBLE = 1020

# Up to 4 IR points. The kernel driver batches all four axis updates into
# one EV_SYN issued right after HAT3 (see the sync=true branch in
# wiimod_ir_in_ir()), so a single EV_SYN below means "read the full frame".
POINT_AXES = [
    (e.ABS_HAT0X, e.ABS_HAT0Y),
    (e.ABS_HAT1X, e.ABS_HAT1Y),
    (e.ABS_HAT2X, e.ABS_HAT2Y),
    (e.ABS_HAT3X, e.ABS_HAT3Y),
]

# Coarse vertical bias for where the sensor bar sits, the same choice the
# Wii's own system settings offer -- pointing at true screen-centre reads
# too low in the camera image when the bar is above the screen (so this
# subtracts) and too high when it's below (so this adds). The magnitude is
# an estimate, not a measurement; see the module docstring.
BAR_OFFSET = float(os.environ.get("WIIMOTE_BAR_OFFSET", "0.15"))
SENSOR_BAR = os.environ.get("WIIMOTE_SENSOR_BAR", "top").strip().lower()

# Wii Remote button -> pointer action. B is the trigger under the index
# finger when the remote is held pointing at the screen (the natural
# "click" finger); A is the thumb button on top (secondary click); 1 is a
# bonus middle-click. Plus/Minus become the scroll wheel since they'd
# otherwise do nothing for a "use it as a mouse" setup.
BUTTON_MAP = {
    e.BTN_B: e.BTN_LEFT,
    e.BTN_A: e.BTN_RIGHT,
    e.BTN_1: e.BTN_MIDDLE,
}
SCROLL_MAP = {
    e.KEY_NEXT: 1,  # Plus
    e.KEY_PREVIOUS: -1,  # Minus
}

POINTER_MAX = 65535  # convention for an absolute pointer: min=0, max=65535,
# let the compositor scale it to whatever the real
# output resolution is (same as a touchscreen/tablet).


def clamp01(v):
    return 0.0 if v < 0.0 else 1.0 if v > 1.0 else v


def find_devices():
    """Locate the Wii Remote's IR camera and buttons evdev devices.

    Matched by substring/exclusion (not an exact name) so a kernel version
    that phrases the name slightly differently doesn't silently stop
    working: hid-wiimote names sub-devices "Wii Remote", "Wii Remote IR",
    "Wii Remote Accelerometer", "Wii Remote Motion Plus", etc.
    """
    ir_dev = None
    btn_dev = None
    for path in evdev.list_devices():
        try:
            dev = InputDevice(path)
        except Exception:
            continue
        name = (dev.name or "").lower()
        if "wii remote" not in name:
            continue
        words = name.split()
        if "ir" in words:
            ir_dev = dev
        elif not any(
            w in name
            for w in (
                "accelerometer",
                "nunchuk",
                "classic",
                "motion plus",
                "balance",
                "pro controller",
            )
        ):
            btn_dev = dev
    return ir_dev, btn_dev


def make_mouse():
    abs_range = AbsInfo(value=0, min=0, max=POINTER_MAX, fuzz=0, flat=0, resolution=0)
    return UInput(
        {
            e.EV_ABS: [(e.ABS_X, abs_range), (e.ABS_Y, abs_range)],
            e.EV_KEY: sorted(set(BUTTON_MAP.values())),
            e.EV_REL: [e.REL_WHEEL],
        },
        name="wiimote-mouse",
    )


def bar_bias():
    # Pointing at true screen-centre reads too low in the camera image when
    # the bar sits above the screen (subtract to correct back down towards
    # centre) and too high when it sits below (add).
    return BAR_OFFSET if SENSOR_BAR == "bottom" else -BAR_OFFSET


def suppressed():
    return os.environ.get("GAMEPAD_PAUSED") == "1" or os.path.exists(MARKER)


def read_bounds(ir_dev):
    x_info = ir_dev.absinfo(e.ABS_HAT0X)
    y_info = ir_dev.absinfo(e.ABS_HAT0Y)
    return float(x_info.max - x_info.min) or 1.0, float(y_info.max - y_info.min) or 1.0


def visible_points(axes):
    pts = []
    for xcode, ycode in POINT_AXES:
        x, y = axes.get(xcode), axes.get(ycode)
        if x is None or y is None:
            continue
        if x >= NOT_VISIBLE or y >= NOT_VISIBLE:
            continue
        pts.append((x, y))
    return pts


def run(ir_dev, btn_dev, mouse):
    x_span, y_span = read_bounds(ir_dev)
    y_bias = bar_bias()
    axes = {}
    held = set()

    def move_pointer():
        pts = visible_points(axes)
        if len(pts) < 2:
            return  # off the sensor bar's range: hold the last position
        mid_x = sum(p[0] for p in pts) / len(pts)
        mid_y = sum(p[1] for p in pts) / len(pts)
        # Mirrored horizontally (the camera faces the room, so pointing
        # right moves the bar's image left in the remote's own view);
        # vertically inverted for the same reason, then re-centred by the
        # sensor bar position bias.
        screen_x = clamp01(1.0 - (mid_x / x_span))
        screen_y = clamp01(1.0 - (mid_y / y_span) + y_bias)
        mouse.write(e.EV_ABS, e.ABS_X, int(screen_x * POINTER_MAX))
        mouse.write(e.EV_ABS, e.ABS_Y, int(screen_y * POINTER_MAX))
        mouse.syn()

    def release_held():
        for code in list(held):
            mouse.write(e.EV_KEY, code, 0)
        if held:
            mouse.syn()
        held.clear()

    fds = [ir_dev.fd, btn_dev.fd]
    while True:
        if suppressed():
            # A game owns the remote: let go of held buttons (their release
            # would never be seen) and drop what queues up meanwhile, so no
            # stale press is replayed afterwards.
            release_held()
            ready, _, _ = select.select(fds, [], [], 0.1)
            try:
                for dev in (ir_dev, btn_dev):
                    if dev.fd in ready:
                        for _ in dev.read():
                            pass
            except OSError:
                return  # device went away: let main() rescan and reopen
            continue
        ready, _, _ = select.select(fds, [], [], 0.1)
        if not ready:
            continue
        try:
            if ir_dev.fd in ready:
                for ev in ir_dev.read():
                    if ev.type == e.EV_ABS:
                        axes[ev.code] = ev.value
                    elif ev.type == e.EV_SYN:
                        move_pointer()
            if btn_dev.fd in ready:
                for ev in btn_dev.read():
                    if ev.type != e.EV_KEY:
                        continue
                    if ev.code in BUTTON_MAP:
                        out = BUTTON_MAP[ev.code]
                        if ev.value:
                            held.add(out)
                            mouse.write(e.EV_KEY, out, 1)
                        else:
                            held.discard(out)
                            mouse.write(e.EV_KEY, out, 0)
                        mouse.syn()
                    elif ev.code in SCROLL_MAP and ev.value == 1:
                        mouse.write(e.EV_REL, e.REL_WHEEL, SCROLL_MAP[ev.code])
                        mouse.syn()
        except OSError:
            release_held()
            return  # device went away: let main() rescan and reopen


def cmd_list():
    ir_dev, btn_dev = find_devices()
    if not ir_dev and not btn_dev:
        print("no Wii Remote devices found")
        return
    if ir_dev:
        print(f"IR camera: {ir_dev.path}: {ir_dev.name}")
    if btn_dev:
        print(f"buttons:   {btn_dev.path}: {btn_dev.name}")


def main(argv):
    if "--list" in argv:
        cmd_list()
        return 0

    try:
        mouse = make_mouse()
    except Exception as exc:  # permission/ENOENT: uinput or its group not ready
        print(f"wiimote-mouse: cannot create a uinput device: {exc}", file=sys.stderr)
        print(
            "wiimote-mouse: need hardware.uinput.enable and the 'uinput' group",
            file=sys.stderr,
        )
        return 2

    try:
        while True:
            ir_dev, btn_dev = find_devices()
            if not ir_dev or not btn_dev:
                time.sleep(2.0)
                continue
            try:
                run(ir_dev, btn_dev, mouse)
            except Exception as exc:
                print(f"wiimote-mouse: {exc}", file=sys.stderr)
                time.sleep(2.0)
    finally:
        mouse.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
