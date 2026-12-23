#!/usr/bin/env python3
"""couch-settings: the player's menu settings for the emulators, without a rebuild.

    couch-settings list                 every menu setting with its current value (JSON)
    couch-settings set ID VALUE         pick a value, e.g. `set dolphin.msaa 4x`, and apply it
    couch-settings reset ID             back to the value from the Nix config, and apply
    couch-settings apply [EMULATOR]     write the settings into the emulators' config files

What exists comes from /etc/couch-gaming/settings.json (gaming/modules/emulation/
menu-settings.nix). The picks live in ~/.local/state/couch-gaming/overrides.tsv;
each emulator's applier (usually lua/emulation/emulation-settings.lua) writes them.
"""
import contextlib
import fcntl
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

MANIFEST = Path(os.environ.get("COUCH_SETTINGS_MANIFEST", "/etc/couch-gaming/settings.json"))
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "couch-gaming"
OVERRIDES = STATE / "overrides.tsv"
APPLIED = STATE / "applied.tsv"  # what the applier wrote last (emulation-settings.lua)


def load_manifest():
    return json.loads(MANIFEST.read_text())


def read_tsv(path):
    picks = {}
    if path.exists():
        for line in path.read_text().splitlines():
            key, _, value = line.partition("\t")
            if key:
                picks[key] = value
    return picks


def write_tsv(path, picks):
    STATE.mkdir(parents=True, exist_ok=True)
    # A temp name of its own, so a concurrent writer never renames ours away.
    fd, tmp = tempfile.mkstemp(dir=STATE, prefix=path.stem + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w") as f:
            f.write("".join(f"{k}\t{v}\n" for k, v in sorted(picks.items())))
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
        raise


def read_overrides():
    return read_tsv(OVERRIDES)


def write_overrides(picks):
    write_tsv(OVERRIDES, picks)


def forget_applied(setting_id):
    """The applier skips a setting whose value it already wrote, so that a
    change made in the emulator's own menu stays. A pick made here is meant to
    win, even when it is the value written last time: forget that it was."""
    applied = read_tsv(APPLIED)
    if applied.pop(setting_id, None) is not None:
        write_tsv(APPLIED, applied)


@contextlib.contextmanager
def locked():
    """Serialise set/reset/apply: each reads overrides.tsv, changes it and runs
    the applier (which rewrites applied.tsv); two at once lost one change."""
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def find(manifest, setting_id):
    for emulator, menu in manifest.items():
        for setting in menu["settings"]:
            if setting["id"] == setting_id:
                return emulator, setting
    sys.exit(f"couch-settings: no menu setting {setting_id!r}")


def parse_value(setting, text):
    """VALUE as JSON (true, 4, "2x") or as the plain text of one of the values."""
    for value in setting["values"]:
        if text == json.dumps(value) or text == str(value) or str(text).lower() == str(value).lower():
            return value
    choices = ", ".join(str(v) for v in setting["values"])
    sys.exit(f"couch-settings: {setting['id']} can be: {choices}")


NO_PICK = object()


def valid_pick(setting, text):
    """The pick saved for a setting, or NO_PICK when there is none or it is
    not one of the setting's values any more (a corrupt line, or a value the
    Nix config no longer offers): the applier writes the default then too."""
    if text is None:
        return NO_PICK
    try:
        value = json.loads(text)
    except ValueError:
        return NO_PICK
    if json.dumps(value) not in {json.dumps(v) for v in setting["values"]}:
        return NO_PICK
    return value


def apply(manifest, emulators):
    """Run each emulator's applier; exit non-zero if any of them failed (its
    own messages are already on stderr). The picks stay saved either way."""
    env = dict(os.environ, COUCH_SETTINGS_STRICT="1")
    failed = []
    for emulator in emulators:
        menu = manifest[emulator]
        if subprocess.run(["lua", menu["applier"], menu["spec"]], env=env).returncode != 0:
            failed.append(menu.get("title", emulator))
    if failed:
        sys.exit(f"couch-settings: could not write every setting for {', '.join(failed)}")


def main(argv):
    manifest = load_manifest()
    cmd = argv[1] if len(argv) > 1 else "list"
    if cmd == "list":
        picks = read_overrides()
        out = {}
        for emulator, menu in manifest.items():
            settings = []
            for s in menu["settings"]:
                picked = valid_pick(s, picks.get(s["id"]))
                value = s["default"] if picked is NO_PICK else picked
                settings.append({**s, "value": value, "changed": picked is not NO_PICK})
            out[emulator] = {"title": menu["title"], "settings": settings}
        print(json.dumps(out, indent=2))
    elif cmd == "set" and len(argv) == 4:
        emulator, setting = find(manifest, argv[2])
        value = parse_value(setting, argv[3])
        with locked():
            picks = read_overrides()
            if value == setting["default"]:
                picks.pop(setting["id"], None)
            else:
                picks[setting["id"]] = json.dumps(value)
            write_overrides(picks)
            forget_applied(setting["id"])
            apply(manifest, [emulator])
    elif cmd == "reset" and len(argv) == 3:
        emulator, setting = find(manifest, argv[2])
        with locked():
            picks = read_overrides()
            picks.pop(setting["id"], None)
            write_overrides(picks)
            forget_applied(setting["id"])
            apply(manifest, [emulator])
    elif cmd == "apply":
        targets = argv[2:] or list(manifest)
        unknown = [t for t in targets if t not in manifest]
        if unknown:
            sys.exit(f"couch-settings: no emulator {', '.join(unknown)}; have {', '.join(manifest)}")
        with locked():
            apply(manifest, targets)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
