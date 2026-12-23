#!/usr/bin/env python3
"""Prepare controller profiles for Big Picture emulator launches.

Runs before every ROM is exec'd. It is deliberately conservative:

* Azahar: switch to an already-stored SDL profile if the keyboard one is active.
* Steam Input: Cemu, Gopher64 and Azahar get one entry per Steam virtual pad
  (player N = Steam slot N-1), copied from the user's own mapping; Ryujinx and
  Dolphin's GameCube ports get all four slots, since they pick up a pad that
  appears later (a Remote Play guest). Cemu and Gopher64 only see pads that
  exist at launch: `play-together restart` relaunches them.
* Dolphin: when a GCPad port still points at a missing/stale controller, point
  it at a currently connected SDL pad and install the standard SDL mapping.
  Ports are matched by position (up to four), so any number of pads works
  without a hard-coded controller name or GUID.

With Steam Input (the game was started by Steam, which hides the physical pads
from SDL), only Steam's virtual pads count -- "Microsoft X-Box 360 pad N", one
per controller in Steam's slot order -- so a pad is never two players.

Both paths back up the affected file once before changing it.
"""

import datetime
import glob
import os
import re
import shutil
from pathlib import Path

HOME = Path(os.environ.get("HOME") or Path.home())
LOG = HOME / ".cache/bigpicture/controller-prep.log"
BLACKLIST = HOME / ".cache/bigpicture/sdl-joystick-blacklist"
BACKUP_SUFFIX = ".pre-controller-autosetup"

try:
    import evdev
    from evdev import ecodes as e
except ImportError:  # plain python fallback; names only, no capability check
    evdev = None
    e = None


def log(message):
    try:
        LOG.parent.mkdir(parents=True, exist_ok=True)
        with LOG.open("a", encoding="utf-8") as f:
            f.write(f"{datetime.datetime.now():%Y-%m-%d %H:%M:%S} {message}\n")
    except OSError:
        pass


def backup_once(path):
    backup = path.with_name(path.name + BACKUP_SUFFIX)
    if not backup.exists():
        try:
            shutil.copy2(path, backup)
            log(f"backup {path} -> {backup}")
        except OSError as exc:
            log(f"backup failed for {path}: {exc}")


# ── Azahar ───────────────────────────────────────────────────────────────────


def sdl_profile_numbers(text):
    found = []
    for number, value in re.findall(
        r"^profiles\\(\d+)\\button_a=(.*)$", text, re.MULTILINE
    ):
        if "engine:sdl" in value:
            found.append(number)
    return found


STEAM_PROFILE = "Steam Virtual Gamepad"


def physical_sdl_profiles(text):
    """SDL profiles for a real pad: not the "Steam Virtual Gamepad" one
    patch_azahar_steam writes."""
    names = profile_names(text)
    return [n for n in sdl_profile_numbers(text) if names.get(n) != STEAM_PROFILE]


# QSettings array keys are 1-based ("profiles\1\..." is the first profile),
# while Azahar's `profile=` is the 0-based index it reads with setArrayIndex.
def selected_profile_key(index):
    """The profiles\\N\\ number of `profile=<index>`."""
    return str(int(index) + 1)


def profile_index(key):
    """The `profile=` value that selects profiles\\<key>\\."""
    return str(int(key) - 1)


def profile_names(text):
    return {
        number: value.strip().strip('"')
        for number, value in re.findall(
            r"^profiles\\(\d+)\\name=(.*)$", text, re.MULTILINE
        )
    }


def patch_azahar():
    """Azahar stores an SDL profile but can leave the keyboard one selected."""
    cfg = HOME / ".config/azahar-emu/qt-config.ini"
    if not cfg.is_file():
        return

    try:
        lines = cfg.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError as exc:
        log(f"azahar: cannot read {cfg}: {exc}")
        return

    current = None
    for line in lines:
        match = re.fullmatch(r"profile=(\d+)", line)
        if match:
            current = selected_profile_key(match.group(1))
            break
    if current is None:
        return

    text = "\n".join(lines)
    if current in sdl_profile_numbers(text):
        return

    candidates = physical_sdl_profiles(text)
    if not candidates:
        log("azahar: no stored SDL controller profile; leaving keyboard profile")
        return

    names = profile_names(text)
    candidate = next(
        (n for n in candidates if "8bitdo" in names.get(n, "").lower()), candidates[0]
    )

    backup_once(cfg)
    try:
        for i, line in enumerate(lines):
            if re.fullmatch(r"profile=\d+", line):
                lines[i] = f"profile={profile_index(candidate)}"
                break
        cfg.write_text("\n".join(lines) + "\n", encoding="utf-8")
        log(
            f"azahar: selected SDL profile {candidate} ({names.get(candidate, 'unnamed')})"
        )
    except OSError as exc:
        log(f"azahar: could not write {cfg}: {exc}")


# ── Dolphin ──────────────────────────────────────────────────────────────────

# Dolphin's SDL button names (Button S/E/W/N are south/east/west/north, not
# physical key letters). This works for any controller SDL exposes as a gamepad.
DOLPHIN_MAPPING = {
    "Buttons/A": "`Button S`",
    "Buttons/B": "`Button E`",
    "Buttons/X": "`Button W`",
    "Buttons/Y": "`Button N`",
    "Buttons/Z": "`Shoulder R`",
    "Buttons/Start": "Start",
    "Main Stick/Up": "`Left Y+`",
    "Main Stick/Down": "`Left Y-`",
    "Main Stick/Left": "`Left X-`",
    "Main Stick/Right": "`Left X+`",
    "Main Stick/Modifier": "`Thumb L`",
    "C-Stick/Up": "`Right Y+`",
    "C-Stick/Down": "`Right Y-`",
    "C-Stick/Left": "`Right X-`",
    "C-Stick/Right": "`Right X+`",
    "C-Stick/Modifier": "`Thumb R`",
    "Triggers/L": "`Shoulder L`",
    "Triggers/R": "`Shoulder R`",
    "Triggers/L-Analog": "`Trigger L`",
    "Triggers/R-Analog": "`Trigger R`",
    "D-Pad/Up": "`Pad N`",
    "D-Pad/Down": "`Pad S`",
    "D-Pad/Left": "`Pad W`",
    "D-Pad/Right": "`Pad E`",
    "Rumble/Motor": "`Motor L` | `Motor R`",
    "Options/Always Connected": "True",
}


# Steam Input's virtual pads (uinput, vendor 0x28de product 0x11ff).
STEAM_VIRTUAL = (0x28DE, 0x11FF)


def steam_input_active():
    """Started by Steam with Steam Input: Steam tells SDL to ignore the real pads."""
    return bool(os.environ.get("SDL_GAMECONTROLLER_IGNORE_DEVICES"))


def steam_virtual_pads():
    """Steam's virtual pads by slot ("... pad 0", "... pad 1", ...)."""
    pads = []
    if evdev is None:
        return pads
    for path in evdev.list_devices():
        try:
            dev = evdev.InputDevice(path)
            ident = (dev.info.vendor, dev.info.product)
            name = dev.name.strip()
            dev.close()
        except OSError:
            continue
        slot = re.search(r"(\d+)$", name)
        if ident == STEAM_VIRTUAL and slot:
            pads.append((int(slot.group(1)), name))
    return [name for _, name in sorted(pads)]


def gamepad_devices():
    """(name, vendor, product) for the real pads SDL can see, skipping the
    virtual keyboard/mouse bridges."""
    found = []
    if evdev is None:
        return found
    for path in evdev.list_devices():
        try:
            dev = evdev.InputDevice(path)
            caps = dev.capabilities()
            keys = set(caps.get(e.EV_KEY, []))
            axes = {code for code, _ in caps.get(e.EV_ABS, [])}
            has_buttons = bool({e.BTN_GAMEPAD, e.BTN_SOUTH, e.BTN_TRIGGER} & keys)
            has_stick = bool({e.ABS_X, e.ABS_HAT0X} & axes)
            name = dev.name.strip()
            vendor, product = dev.info.vendor, dev.info.product
            dev.close()
        except OSError:
            continue
        low = name.lower()
        bad = ("gamepad-nav", "ydotool", "virtual", "mouse", "keyboard")
        if has_buttons and has_stick and name and not any(x in low for x in bad):
            found.append((name, vendor, product))
    return found


def connected_gamepads():
    """Pads in player order. Under Steam Input only Steam's virtual pads; otherwise
    real pads in evdev order, virtual keyboard/mouse devices excluded."""
    if steam_input_active():
        virtual_pads = steam_virtual_pads()
        if virtual_pads:
            return virtual_pads
    if evdev is not None:
        return [name for name, _, _ in gamepad_devices()]

    # Fallback for plain python: name heuristic, no device introspection.
    # Exclude the companion keyboard/mouse nodes some pads expose, otherwise a
    # name like "... Controller for PC Mouse" can be mistaken for the pad.
    names = []
    hints = (
        "8bitdo",
        "xbox",
        "playstation",
        "dualshock",
        "dualsense",
        "gamepad",
        "controller",
        "switch pro",
        "wii",
    )
    exclude = (
        "mouse",
        "keyboard",
        "consumer control",
        "system control",
        "wmi",
        "touchpad",
        "ydotool",
    )
    for path in Path("/sys/class/input").glob("event*/device/name"):
        try:
            name = path.read_text(encoding="utf-8", errors="replace").strip()
        except OSError:
            continue
        low = name.lower()
        if (
            low
            and not any(bad in low for bad in exclude)
            and any(hint in low for hint in hints)
        ):
            names.append(name)
    return names


def sdl_blacklist_ids():
    """VID/PID pairs for the pads Steam Input replaces with virtual ones."""
    return [
        f"0x{vendor:04x}/0x{product:04x}"
        for _, vendor, product in gamepad_devices()
        if (vendor, product) != STEAM_VIRTUAL
    ]


def write_sdl_joystick_blacklist():
    """Hide the physical pads from SDL's joystick layer while Steam Input is
    on. SDL applies SDL_GAMECONTROLLER_IGNORE_DEVICES only to gamepads, and
    Dolphin opens raw joysticks, so without this each pad appears twice."""
    try:
        BLACKLIST.unlink()
    except FileNotFoundError:
        pass
    except OSError as exc:
        log(f"joystick blacklist: cannot clear {BLACKLIST}: {exc}")
        return
    if not (steam_input_active() and steam_virtual_pads()):
        return
    ids = list(dict.fromkeys(sdl_blacklist_ids()))
    if not ids:
        return
    try:
        BLACKLIST.parent.mkdir(parents=True, exist_ok=True)
        BLACKLIST.write_text(",".join(ids), encoding="utf-8")
        log(f"joystick blacklist: {', '.join(ids)}")
    except OSError as exc:
        log(f"joystick blacklist: cannot write {BLACKLIST}: {exc}")


def section_bounds(text, name):
    match = re.search(
        r"^\[" + re.escape(name) + r"\]\s*$(.*?)(?=^\[|\Z)",
        text,
        re.MULTILINE | re.DOTALL,
    )
    return match


def set_keys(section, values):
    new = section
    for key, value in values.items():
        pattern = re.compile(r"^" + re.escape(key) + r"\s*=.*$", re.MULTILINE)
        if pattern.search(new):
            new = pattern.sub(f"{key} = {value}", new, count=1)
        else:
            new = new.rstrip("\n") + "\n" + f"{key} = {value}\n"
    return new


# An emulated Wii Remote (+ Nunchuk) on a Steam virtual pad, for the Wii
# slots no real remote takes (Remote Play guests, ordinary pads): A on the
# bottom face button, B on the right one or the right trigger, the pointer
# on the right stick, the Nunchuk on the left stick, shaking on RB.
WIIMOTE_PAD_MAPPING = {
    "Buttons/A": "`Button S`",
    "Buttons/B": "`Button E` | `Trigger R`",
    "Buttons/1": "`Button W`",
    "Buttons/2": "`Button N`",
    "Buttons/-": "Back",
    "Buttons/+": "Start",
    "Buttons/Home": "Guide",
    "D-Pad/Up": "`Pad N`",
    "D-Pad/Down": "`Pad S`",
    "D-Pad/Left": "`Pad W`",
    "D-Pad/Right": "`Pad E`",
    # Pointer: the right stick plus the mouse cursor, so a tap on a Moonlight
    # client's touchscreen (it moves the cursor there) aims the remote. The
    # launcher parks the cursor in the middle, where it adds nothing. Scaled
    # so the hand lands where the screen is touched (measured in Skyward
    # Sword: the cursor moved the hand 1.36x across, 1.04x down; it also sat
    # ~52 px low at 720p, hence the +0.14 up, which also centres the stick).
    "IR/Up": "`Right Y+` + `XInput2/0/Virtual core pointer:Cursor Y-` * 0.96 + 0.14",
    "IR/Down": "`Right Y-` + `XInput2/0/Virtual core pointer:Cursor Y+` * 0.96",
    "IR/Left": "`Right X-` + `XInput2/0/Virtual core pointer:Cursor X-` * 0.74",
    "IR/Right": "`Right X+` + `XInput2/0/Virtual core pointer:Cursor X+` * 0.74",
    "Shake/X": "`Shoulder R`",
    "Shake/Y": "`Shoulder R`",
    "Shake/Z": "`Shoulder R`",
    "Rumble/Motor": "`Motor L` | `Motor R`",
    "Extension": "Nunchuk",
    "Nunchuk/Buttons/C": "`Shoulder L`",
    "Nunchuk/Buttons/Z": "`Trigger L`",
    "Nunchuk/Stick/Up": "`Left Y+`",
    "Nunchuk/Stick/Down": "`Left Y-`",
    "Nunchuk/Stick/Left": "`Left X-`",
    "Nunchuk/Stick/Right": "`Left X+`",
}
# A real remote's own buttons, as Dolphin names them on a "Bluetooth/N/Wii
# Remote" device (its pointer and motion come with the device). Used when
# Wiimote1 was never mapped to a real remote, else Wiimote1's own lines are.
WIIMOTE_REAL_MAPPING = {
    "Buttons/A": "A",
    "Buttons/B": "B",
    "Buttons/1": "`1`",
    "Buttons/2": "`2`",
    "Buttons/-": "`-`",
    "Buttons/+": "`+`",
    "Buttons/Home": "HOME",
    "D-Pad/Up": "Up",
    "D-Pad/Down": "Down",
    "D-Pad/Left": "Left",
    "D-Pad/Right": "Right",
    "Shake/Z": "A",
}
WIIMOTE_TEMPLATE = HOME / ".config/dolphin-emu/WiimoteNew.ini.real-remote-template"


def connected_wii_remotes():
    """Paired Wii Remotes (hid-wiimote, a core input device each; not Balance
    Boards or Wii U Pro Controllers), at most four."""
    count = 0
    for hid in glob.glob("/sys/bus/hid/drivers/wiimote/*:*"):
        names = set()
        for name in glob.glob(f"{hid}/input/input*/name"):
            try:
                names.add(
                    Path(name).read_text(encoding="utf-8", errors="replace").strip()
                )
            except OSError:
                pass
        if "Nintendo Wii Remote" in names:
            count += 1
    return min(count, 4)


def patch_dolphin_wiimotes():
    """Fill all four Wii slots: the connected real remotes first (Dolphin's
    "Bluetooth/N/Wii Remote" devices: WiimoteControllerInterface), then
    emulated remotes on Steam's virtual pads. With a real remote in play,
    Steam pad 0 is taken to be the host's own pad and skipped, so the first
    Remote Play guest is the next player. Under Steam Input only."""
    if not steam_input_active():
        return
    cfg = HOME / ".config/dolphin-emu/WiimoteNew.ini"
    if not cfg.is_file():
        return
    try:
        text = cfg.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        log(f"dolphin: cannot read {cfg}: {exc}")
        return

    # Keep the hand-made real-remote mapping of Wiimote1 before this script
    # first points that slot elsewhere.
    real = dict(WIIMOTE_REAL_MAPPING)
    first = section_bounds(text, "Wiimote1")
    if first and re.search(r"^Device\s*=\s*Bluetooth/", first.group(1), re.MULTILINE):
        lines = [l for l in first.group(1).splitlines() if "=" in l]
        kept = {
            k.strip(): v.strip()
            for k, v in (l.split("=", 1) for l in lines)
            if k.strip() not in ("Device", "Source")
        }
        if kept:
            WIIMOTE_TEMPLATE.write_text(
                "".join(f"{k} = {v}\n" for k, v in kept.items()), encoding="utf-8"
            )
    if WIIMOTE_TEMPLATE.is_file():
        for line in WIIMOTE_TEMPLATE.read_text(encoding="utf-8").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                real[k.strip()] = v.strip()

    remotes = connected_wii_remotes()
    sections = {}
    for slot in range(1, 5):
        if slot <= remotes:
            values = {
                "Source": "1",
                "Device": f"Bluetooth/{slot - 1}/Wii Remote",
                **real,
            }
        else:
            pad = slot - remotes - 1 + (1 if remotes else 0)
            values = {
                "Source": "1",
                "Device": f"SDL/{pad}/Steam Virtual Gamepad",
                **WIIMOTE_PAD_MAPPING,
            }
        sections[f"Wiimote{slot}"] = "".join(f"{k} = {v}\n" for k, v in values.items())

    new = text
    for name, body in sections.items():
        match = section_bounds(new, name)
        if match:
            new = new[: match.start(1)] + "\n" + body + new[match.end(1) :]
        else:
            new = new.rstrip("\n") + f"\n[{name}]\n" + body
    new = re.sub(r"\n{3,}", "\n\n", new)
    if new != text:
        backup_once(cfg)
        try:
            cfg.write_text(new, encoding="utf-8")
        except OSError as exc:
            log(f"dolphin: could not write {cfg}: {exc}")
            return
        log(f"dolphin: Wii slots -> {remotes} real remote(s), the rest on Steam pads")


def patch_dolphin():
    """Give each connected pad (up to four) a usable GCPadN entry."""
    pads = connected_gamepads()
    steam = steam_input_active() and pads == steam_virtual_pads() and bool(pads)
    if steam:
        # Dolphin names SDL3 devices by gamepad name, and SDL3 calls every
        # Steam virtual pad "Steam Virtual Gamepad" (checked with SDL3 itself),
        # so players 1-4 are SDL/0..3/Steam Virtual Gamepad. All four ports,
        # present or not: Dolphin binds a device by that name when it appears,
        # so a Remote Play guest who joins mid-game gets the next port (the
        # GameCube ports are plugged in anyway, SIDevice 6).
        pads = ["Steam Virtual Gamepad"] * 4
    if not pads:
        return
    cfg = HOME / ".config/dolphin-emu/GCPadNew.ini"
    if not cfg.is_file():
        return
    try:
        text = cfg.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        log(f"dolphin: cannot read {cfg}: {exc}")
        return

    changed = False
    seen = {}
    for port, name in enumerate(pads[:4], start=1):
        # Dolphin numbers devices per name: the Nth device with the same name.
        index = seen.get(name, 0)
        seen[name] = index + 1
        wanted = f"SDL/{index}/{name}"
        match = section_bounds(text, f"GCPad{port}")
        if not match and steam:
            # Dolphin only writes the ports someone has mapped by hand.
            text = text.rstrip("\n") + f"\n[GCPad{port}]\n"
            match = section_bounds(text, f"GCPad{port}")
        if not match:
            continue
        section = match.group(1)
        device = re.search(r"^Device\s*=\s*(.*)$", section, re.MULTILINE)
        if device and device.group(1).strip() == wanted:
            continue

        backup_once(cfg)
        values = {"Device": wanted, **DOLPHIN_MAPPING}
        text = text[: match.start(1)] + set_keys(section, values) + text[match.end(1) :]
        log(f"dolphin: GCPad{port} -> {wanted}")
        changed = True

    # A port with no current pad must not stay pointed at one of our own
    # virtual devices; restore its backed-up device if that was a real one.
    def virtual(name):
        low = name.lower()
        return any(
            x in low for x in ("gamepad-nav", "ydotool", "virtual", "mouse", "keyboard")
        )

    backup = cfg.with_name(cfg.name + BACKUP_SUFFIX)
    backup_text = (
        backup.read_text(encoding="utf-8", errors="replace") if backup.is_file() else ""
    )
    for port in range(len(pads) + 1, 5):
        match = section_bounds(text, f"GCPad{port}")
        if not match:
            continue
        device = re.search(r"^Device\s*=\s*(.*)$", match.group(1), re.MULTILINE)
        # Under Steam Input a leftover physical pad would be a second player
        # for the same controller; clear every port past the Steam pads.
        if not device or not (steam or virtual(device.group(1))):
            continue
        old = section_bounds(backup_text, f"GCPad{port}")
        old_device = (
            re.search(r"^Device\s*=\s*(.*)$", old.group(1), re.MULTILINE)
            if old
            else None
        )
        replacement = (
            ""
            if steam
            else (
                old_device.group(1).strip()
                if old_device and not virtual(old_device.group(1))
                else ""
            )
        )
        values = {"Device": replacement}
        text = (
            text[: match.start(1)]
            + set_keys(match.group(1), values)
            + text[match.end(1) :]
        )
        log(f"dolphin: cleared GCPad{port} device")
        changed = True

    if changed:
        try:
            cfg.write_text(text, encoding="utf-8")
        except OSError as exc:
            log(f"dolphin: could not write {cfg}: {exc}")


# ── Steam Input: Cemu, Ryujinx, Gopher64, Azahar ─────────────────────────────
# Only under Steam Input (steam_virtual_pads() non-empty). Each emulator gets one
# entry per virtual pad, player N = Steam slot N-1. Physical-pad setups stay in
# the one-time backups.


def sdl_crc16(data):
    """SDL2's SDL_crc16 (reflected 0xA001), which it folds into joystick GUIDs."""
    crc = 0
    for byte in data:
        r = (crc ^ byte) & 0xFF
        value = 0
        for _ in range(8):
            value = (0xA001 if (value ^ r) & 1 else 0) ^ (value >> 1)
            r >>= 1
        crc = value ^ (crc >> 8)
    return crc


def steam_pad_guid(name):
    """SDL2 GUID of a Steam virtual pad: USB bus, crc16(name), 28de:11ff, version 1."""
    crc = sdl_crc16(name.encode())
    return bytes(
        [
            0x03,
            0x00,
            crc & 0xFF,
            crc >> 8,
            0xDE,
            0x28,
            0,
            0,
            0xFF,
            0x11,
            0,
            0,
            0x01,
            0x00,
            0,
            0,
        ]
    ).hex()


def steam_pad_event_paths():
    """/dev/input/eventN of each Steam virtual pad, in slot order (SDL3 device paths)."""
    pads = []
    if evdev is None:
        return pads
    for path in evdev.list_devices():
        try:
            dev = evdev.InputDevice(path)
            ident, name = (dev.info.vendor, dev.info.product), dev.name.strip()
            dev.close()
        except OSError:
            continue
        slot = re.search(r"(\d+)$", name)
        if ident == STEAM_VIRTUAL and slot:
            pads.append((int(slot.group(1)), path))
    return [path for _, path in sorted(pads)]


def write_if_changed(path, new, label):
    try:
        old = path.read_text(encoding="utf-8") if path.exists() else None
        if old == new:
            return
        if old is not None:
            backup_once(path)
        path.write_text(new, encoding="utf-8")
        log(f"{label}: wrote {path}")
    except OSError as exc:
        log(f"{label}: could not write {path}: {exc}")


# Cemu's face buttons by their Xbox labels, not the Wii U's positions: Wii U
# A/B/X/Y (Cemu mapping ids 1-4) on SDL south/east/west/north. Positional
# mapping put Wii U A on the right button, so the bottom one, confirm
# everywhere else here, was Wii U B, and Cemu's error box (its OK answers to
# Wii U A) could not be closed with the pad.
CEMU_XBOX_LABELS = {1: 0, 2: 1, 3: 2, 4: 3}


def cemu_xbox_labels(xml):
    for mapping, button in CEMU_XBOX_LABELS.items():
        xml = re.sub(
            rf"(<mapping>{mapping}</mapping>\s*<button>)\d+(</button>)",
            rf"\g<1>{button}\g<2>",
            xml,
        )
    return xml


def patch_cemu(pads):
    """controllerN.xml per pad, copied from controller0.xml's type and mappings."""
    folder = HOME / ".config/Cemu/controllerProfiles"
    template_path = folder / "controller0.xml"
    backup = template_path.with_name(template_path.name + BACKUP_SUFFIX)
    source = backup if backup.is_file() else template_path
    if not source.is_file():
        log("cemu: no controller0.xml to copy mappings from; map one pad in Cemu once")
        return
    template = source.read_text(encoding="utf-8", errors="replace")
    if "<api>SDLController</api>" not in template:
        log("cemu: controller0.xml is not an SDL controller; leaving Cemu alone")
        return
    for port, name in enumerate(pads[:4]):
        xml = re.sub(
            r"<uuid>.*?</uuid>", f"<uuid>0_{steam_pad_guid(name)}</uuid>", template
        )
        xml = re.sub(
            r"<display_name>.*?</display_name>",
            f"<display_name>Steam Virtual Gamepad {port + 1}</display_name>",
            xml,
        )
        if port > 0:
            xml = re.sub(
                r"<type>.*?</type>", "<type>Wii U Pro Controller</type>", xml, count=1
            )
        xml = cemu_xbox_labels(xml)
        write_if_changed(folder / f"controller{port}.xml", xml, "cemu")


def patch_ryujinx(pads):
    """An input_config entry for each of the four Steam slots, present or not.
    Ryujinx skips an entry whose pad is missing and reloads them all when a pad
    appears, so a Remote Play guest who joins mid-game gets the next player.
    Ryujinx zeroes the name CRC, so every Steam pad has the same GUID and is
    told apart by the leading index."""
    import json

    cfg = HOME / ".config/Ryujinx/Config.json"
    if not cfg.is_file():
        return
    try:
        data = json.loads(cfg.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        log(f"ryujinx: cannot read {cfg}: {exc}")
        return
    entries = [
        e for e in data.get("input_config", []) if e.get("backend") == "GamepadSDL2"
    ]
    if not entries:
        log(
            "ryujinx: no SDL controller entry to copy mappings from; map one pad in Ryujinx once"
        )
        return
    template = entries[0]
    guid = "00000003-28de-0000-ff11-000001000000"
    data["input_config"] = [
        {
            **template,
            "id": f"{port}-{guid}",
            "name": f"Steam Virtual Gamepad ({port})",
            "controller_type": template.get("controller_type", "ProController"),
            "player_index": f"Player{port + 1}",
        }
        for port in range(4)
    ]
    write_if_changed(cfg, json.dumps(data, indent=2), "ryujinx")


GOPHER64_GUEST_PROFILE = "Steam Virtual Gamepad"


def gopher64_guest_profile():
    """Gopher64's profile for a Steam virtual Xbox pad (SDL gamepad ids), in
    its input order: D-pad R/L/D/U, Start, Z, B, A, C R/L/D/U, R, L, stick
    R/L/D/U, then the slot Gopher64's own default puts on Back."""

    def btn(i):
        return [{"ControllerButton": {"id": i}}, None]

    def axis(i, d):
        return [{"ControllerAxis": {"id": i, "axis": d, "initial_state": 0}}, None]

    return {
        "inputs": [
            btn(14),
            btn(13),
            btn(12),
            btn(11),  # D-pad
            btn(6),  # Start
            axis(4, 1),  # Z: left trigger
            btn(2),
            btn(0),  # B: west, A: south
            axis(2, 1),
            axis(2, -1),
            axis(3, 1),
            axis(3, -1),  # C: right stick
            btn(10),
            btn(9),  # R, L: shoulders
            axis(0, 1),
            axis(0, -1),
            axis(1, 1),
            axis(1, -1),  # analog stick
            btn(4),  # Back
        ],
        "dinput": False,
        "deadzone": 5,
    }


def patch_gopher64(pads):
    """Gopher64 binds ports to device paths; point them at the virtual pads."""
    import json

    cfg = HOME / ".config/gopher64/config.json"
    paths = steam_pad_event_paths()
    if not cfg.is_file() or not paths:
        return
    try:
        data = json.loads(cfg.read_text(encoding="utf-8"))
        inp = data["input"]
    except (OSError, ValueError, KeyError) as exc:
        log(f"gopher64: cannot read {cfg}: {exc}")
        return
    profiles = inp.get("input_profile_binding", ["default"] * 4)
    profile = next((p for p in profiles if p != "default"), "default")
    # Player 1 keeps the host's own profile. Players 2-4 are Remote Play
    # guests or extra pads, which all arrive as plain Steam virtual Xbox
    # pads: the host's profile (e.g. Z on an 8BitDo back paddle, A/B swapped)
    # left them without Z and with A and B swapped. They get the standard
    # N64 layout instead.
    inp.setdefault("input_profiles", {})[GOPHER64_GUEST_PROFILE] = (
        gopher64_guest_profile()
    )
    for port in range(4):
        inp["controller_assignment"][port] = paths[port] if port < len(paths) else None
        inp["controller_enabled"][port] = port < len(paths)
        inp["input_profile_binding"][port] = (
            profile if port == 0 else GOPHER64_GUEST_PROFILE
        )
    write_if_changed(cfg, json.dumps(data, indent=2), "gopher64")


# Azahar's binding of a Steam virtual pad, by position like a Nintendo pad
# (right = A, bottom = B, top = X, left = Y), in the raw SDL numbering of
# Steam's virtual Xbox 360 pad: buttons A0 B1 X2 Y3 LB4 RB5 Back6 Start7
# Guide8 LS9 RS10, hat 0, axes LX0 LY1 LT2 RX3 RY4 RT5. The profile used to be
# cloned from the stored 8BitDo profile, whose raw numbers differ (X3 Y4 L6
# R7 ZL8 ZR9 Select10 Start11): on the Steam pad that put 3DS Y on LB, L/R on
# Back/Start, ZL on Guide, Start nowhere and the C-stick on LT + right stick X.
AZAHAR_STEAM_LAYOUT = {
    "button_a": "button:1",
    "button_b": "button:0",
    "button_x": "button:3",
    "button_y": "button:2",
    "button_l": "button:4",
    "button_r": "button:5",
    "button_zl": "axis:2,direction:+,threshold:0.5",
    "button_zr": "axis:5,direction:+,threshold:0.5",
    "button_select": "button:6",
    "button_start": "button:7",
    "button_home": "button:8",
    "button_up": "direction:up,hat:0",
    "button_down": "direction:down,hat:0",
    "button_left": "direction:left,hat:0",
    "button_right": "direction:right,hat:0",
    "circle_pad": "axis_x:0,axis_y:1,deadzone:0.100000",
    "c_stick": "axis_x:3,axis_y:4,deadzone:0.100000",
}


def azahar_steam_binding(key, guid):
    """AZAHAR_STEAM_LAYOUT[key] as an Azahar ParamPackage for the pad `guid`
    (keys sorted, as Azahar writes them)."""
    parts = dict(p.split(":", 1) for p in AZAHAR_STEAM_LAYOUT[key].split(","))
    parts.update(engine="sdl", guid=guid, port="0")
    return '"' + ",".join(f"{k}:{v}" for k, v in sorted(parts.items())) + '"'


def patch_azahar_steam(pads):
    """A "Steam Virtual Gamepad" profile for Steam slot 0, selected: the pad's
    buttons from AZAHAR_STEAM_LAYOUT (Nintendo positions), everything else
    (motion, touch) cloned from the stored SDL profile."""
    cfg = HOME / ".config/azahar-emu/qt-config.ini"
    if not cfg.is_file():
        return
    text = cfg.read_text(encoding="utf-8", errors="replace")
    names = profile_names(text)
    target = next((n for n, v in names.items() if v == STEAM_PROFILE), None)
    sources = physical_sdl_profiles(text)
    if not sources:
        log("azahar: no stored SDL profile to copy; map one pad in Azahar once")
        return
    source = next(
        (n for n in sources if "8bitdo" in names.get(n, "").lower()), sources[0]
    )
    guid = steam_pad_guid(pads[0])
    size = re.search(r"^profiles\\size=(\d+)$", text, re.MULTILINE)
    if target is None:
        target = str(int(size.group(1)) + 1 if size else len(names) + 1)
    lines = [l for l in text.splitlines() if not l.startswith(f"profiles\\{target}\\")]
    clone = []
    for line in text.splitlines():
        if line.startswith(f"profiles\\{source}\\"):
            key, _, value = line[len(f"profiles\\{source}\\") :].partition("=")
            if key == "name":
                value = "Steam Virtual Gamepad"
            elif key in AZAHAR_STEAM_LAYOUT:
                value = azahar_steam_binding(key, guid)
            elif (
                key.endswith("\\default")
                and key[: -len("\\default")] in AZAHAR_STEAM_LAYOUT
            ):
                value = "false"
            value = re.sub(r"guid:[0-9a-f]+", f"guid:{guid}", value)
            value = re.sub(r"port:\d+", "port:0", value)
            clone.append(f"profiles\\{target}\\{key}={value}")
    at = next(
        (i for i, l in enumerate(lines) if l.startswith("profiles\\size=")), len(lines)
    )
    lines[at:at] = clone
    lines = [
        f"profiles\\size={max(int(target), int(size.group(1)) if size else 0)}"
        if l.startswith("profiles\\size=")
        else l
        for l in lines
    ]
    lines = [
        f"profile={profile_index(target)}" if re.fullmatch(r"profile=\d+", l) else l for l in lines
    ]
    write_if_changed(cfg, "\n".join(lines) + "\n", "azahar")


def patch_steam_input():
    pads = steam_virtual_pads() if steam_input_active() else []
    if not pads:
        return False
    log(f"steam input: {len(pads)} virtual pad(s): {', '.join(pads)}")
    for patch in (patch_cemu, patch_ryujinx, patch_gopher64, patch_azahar_steam):
        try:
            patch(pads)
        except Exception as exc:  # one emulator's odd config must not block the launch
            log(f"{patch.__name__}: {exc}")
    return True


def main():
    write_sdl_joystick_blacklist()
    if not patch_steam_input():
        patch_azahar()
    patch_dolphin()
    patch_dolphin_wiimotes()


if __name__ == "__main__":
    main()
