#!/usr/bin/env python3
# Keep Gopher64's controller_assignment in sync with the connected gamepad's
# current /dev/hidrawN path.
#
# Gopher64 matches a controller to a port by exact device-path string
# comparison (see ui::input::init in its source) -- there is no VID/PID or
# name-based matching on its side, and a Bluetooth pad gets a new hidraw
# number every time it reconnects, so without this the pad silently stops
# working until manually reassigned in Gopher64's own Settings.
#
# Profile binding (which button mapping a port uses) is left alone once set:
# the first time a port is ever auto-bound here, if a profile whose name
# matches the pad exists (the user made it via Gopher64's own Controls menu),
# it's applied -- same "default the first time, override in Settings from
# then on" model as RetroArch's remap files. After that first bind, this
# script never touches input_profile_binding again for that port, so a later
# manual change (including back to "default") sticks for good.
#
# Run by gopher64-controller-sync.service, triggered by udev on every hidraw
# add. Single-primary-controller assumption: port 0 (index 0) always tracks
# whichever recognized gamepad is currently connected.
import glob
import json
import os
import tempfile

NAME_HINTS = (
    "8bitdo", "xbox", "pro controller", "joy-con", "dualsense",
    "dualshock", "wireless controller", "gamepad", "sn30", "sf30",
    "ultimate", "8bit", "nintendo rvl", "wiimote", "wii remote",
)

CONFIG_PATH = os.path.expanduser("~/.config/gopher64/config.json")
STATE_PATH = os.path.expanduser("~/.local/state/gopher64-controller-sync.json")
PORT = 0


def is_gamepad(name):
    lower = (name or "").lower()
    return any(hint in lower for hint in NAME_HINTS)


def find_connected_pad():
    """First recognized gamepad's (hidraw path, HID name), or None."""
    for uevent_path in sorted(glob.glob("/sys/class/hidraw/hidraw*/device/uevent")):
        props = {}
        with open(uevent_path) as f:
            for line in f:
                if "=" in line:
                    k, v = line.rstrip("\n").split("=", 1)
                    props[k] = v
        name = props.get("HID_NAME", "")
        if is_gamepad(name):
            # /sys/class/hidraw/<hidrawN>/device/uevent -- split(sep)[4] is
            # <hidrawN> ('', 'sys', 'class', 'hidraw', '<hidrawN>', ...).
            hidraw = uevent_path.split("/")[4]
            return f"/dev/{hidraw}", name
    return None


def load_json(path):
    if not os.path.exists(path):
        return None
    with open(path) as f:
        return json.load(f)


def atomic_write_json(path, data):
    directory = os.path.dirname(path)
    os.makedirs(directory, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def matching_profile(profiles, pad_name):
    lower = pad_name.lower()
    for profile_name in profiles:
        if profile_name == "default":
            continue
        pl = profile_name.lower()
        if pl in lower or lower in pl:
            return profile_name
    return None


def main():
    # Gopher64 has never run, so there's nothing to seed yet -- don't
    # fabricate a config with a schema we're only guessing at.
    if not os.path.exists(CONFIG_PATH):
        return

    pad = find_connected_pad()
    if pad is None:
        return
    path, name = pad

    config = load_json(CONFIG_PATH)
    if config is None:
        return
    inp = config.setdefault("input", {})
    assignment = inp.setdefault("controller_assignment", [None, None, None, None])
    enabled = inp.setdefault("controller_enabled", [False, False, False, False])
    binding = inp.setdefault("input_profile_binding", ["default"] * 4)
    profiles = inp.get("input_profiles", {})

    changed = False
    if assignment[PORT] != path:
        assignment[PORT] = path
        changed = True
    if not enabled[PORT]:
        enabled[PORT] = True
        changed = True

    state = load_json(STATE_PATH) or {"applied_ports": []}
    if PORT not in state["applied_ports"]:
        match = matching_profile(profiles, name)
        if match is not None:
            if binding[PORT] != match:
                binding[PORT] = match
                changed = True
            state["applied_ports"].append(PORT)
            atomic_write_json(STATE_PATH, state)
        # No matching profile yet -- leave applied_ports alone so a future
        # connect can still pick one up once the user creates one.

    if changed:
        atomic_write_json(CONFIG_PATH, config)


if __name__ == "__main__":
    main()
