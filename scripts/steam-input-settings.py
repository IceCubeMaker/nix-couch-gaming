#!/usr/bin/env python3
"""Pin Steam client settings in every Steam user's localconfig.vdf.

Usage: steam-input-settings.py '{"SteamController_PSSupport": "2", ...}'

The keys live at the top level of "UserLocalConfigStore" (found by toggling
them in Steam's Controller settings and diffing the file). Steam rewrites the
file while it runs, so this only touches it when no Steam client is running;
run it right before Steam starts (modules/console/console.nix).
"""
import glob
import json
import os
import re
import sys

STEAM_DIRS = ["~/.local/share/Steam", "~/.steam/steam"]


def steam_running():
    """A Steam client of this user is running (read from /proc: no pgrep in a unit's PATH)."""
    for comm in glob.glob("/proc/[0-9]*/comm"):
        try:
            if os.stat(comm).st_uid != os.getuid():
                continue
            with open(comm) as f:
                if f.read().strip() == "steam":
                    return True
        except OSError:
            continue
    return False


def configs():
    seen = set()
    for base in STEAM_DIRS:
        for path in glob.glob(os.path.expanduser(base) + "/userdata/*/config/localconfig.vdf"):
            real = os.path.realpath(path)
            user = os.path.basename(os.path.dirname(os.path.dirname(path)))
            if real in seen or not user.isdigit() or user == "0":
                continue
            seen.add(real)
            yield path


def pin(text, settings):
    """Set each key at depth 1 (one tab), adding missing ones before the closing brace."""
    for key, value in settings.items():
        line = f'\t"{key}"\t\t"{value}"'
        pattern = re.compile(rf'^\t"{re.escape(key)}"\t\t"[^"\n]*"$', re.M)
        if pattern.search(text):
            text = pattern.sub(line.replace("\\", "\\\\"), text, count=1)
        else:
            end = text.rstrip().rfind("}")
            if end < 0:
                raise ValueError("no closing brace")
            text = text[:end] + line + "\n" + text[end:]
    return text


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: steam-input-settings.py '<json object of key: value>'")
    settings = {k: str(v) for k, v in json.loads(sys.argv[1]).items()}
    if steam_running():
        print("steam-input-settings: Steam is running, leaving its config alone")
        return
    for path in configs():
        with open(path, encoding="utf-8") as f:
            old = f.read()
        if not old.lstrip().startswith('"UserLocalConfigStore"'):
            print(f"steam-input-settings: unexpected format, skipped {path}")
            continue
        new = pin(old, settings)
        if new != old:
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(new)
            os.replace(tmp, path)
            print(f"steam-input-settings: updated {path}")


if __name__ == "__main__":
    main()
