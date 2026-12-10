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
import json
import os
import subprocess
import sys
from pathlib import Path

MANIFEST = Path(os.environ.get("COUCH_SETTINGS_MANIFEST", "/etc/couch-gaming/settings.json"))
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "couch-gaming"
OVERRIDES = STATE / "overrides.tsv"


def load_manifest():
    return json.loads(MANIFEST.read_text())


def read_overrides():
    picks = {}
    if OVERRIDES.exists():
        for line in OVERRIDES.read_text().splitlines():
            key, _, value = line.partition("\t")
            if key:
                picks[key] = value
    return picks


def write_overrides(picks):
    STATE.mkdir(parents=True, exist_ok=True)
    tmp = OVERRIDES.with_suffix(".tmp")
    tmp.write_text("".join(f"{k}\t{v}\n" for k, v in sorted(picks.items())))
    tmp.replace(OVERRIDES)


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


def apply(manifest, emulators):
    for emulator in emulators:
        menu = manifest[emulator]
        subprocess.run(["lua", menu["applier"], menu["spec"]], check=False)


def main(argv):
    manifest = load_manifest()
    cmd = argv[1] if len(argv) > 1 else "list"
    if cmd == "list":
        picks = read_overrides()
        out = {}
        for emulator, menu in manifest.items():
            settings = []
            for s in menu["settings"]:
                picked = picks.get(s["id"])
                value = json.loads(picked) if picked is not None else s["default"]
                settings.append({**s, "value": value, "changed": picked is not None})
            out[emulator] = {"title": menu["title"], "settings": settings}
        print(json.dumps(out, indent=2))
    elif cmd == "set" and len(argv) == 4:
        emulator, setting = find(manifest, argv[2])
        value = parse_value(setting, argv[3])
        picks = read_overrides()
        if value == setting["default"]:
            picks.pop(setting["id"], None)
        else:
            picks[setting["id"]] = json.dumps(value)
        write_overrides(picks)
        apply(manifest, [emulator])
    elif cmd == "reset" and len(argv) == 3:
        emulator, setting = find(manifest, argv[2])
        picks = read_overrides()
        picks.pop(setting["id"], None)
        write_overrides(picks)
        apply(manifest, [emulator])
    elif cmd == "apply":
        targets = argv[2:] or list(manifest)
        unknown = [t for t in targets if t not in manifest]
        if unknown:
            sys.exit(f"couch-settings: no emulator {', '.join(unknown)}; have {', '.join(manifest)}")
        apply(manifest, targets)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
