#!/usr/bin/env python3
"""Have Steam install a game it doesn't have yet.

Usage: steam-app-install.py <appid> <installdir>

Writes a stub steamapps/appmanifest_<appid>.acf marked "update required"
(StateFlags 1026) into the main Steam library when no library has the game.
Steam then downloads it the next time it starts, as if you had pressed
Install. The account must own the game (free ones too: "Add to Library").
Only runs while Steam is closed, like scripts/steam/steam-launch-options.py.
"""
import glob
import os
import re
import sys

STEAM_DIRS = ["~/.local/share/Steam", "~/.steam/steam"]


# Same check as scripts/steam/steam-launch-options.py; each script is copied to the
# store on its own, so they can't import each other.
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


def steam_root():
    for base in STEAM_DIRS:
        path = os.path.realpath(os.path.expanduser(base))
        if os.path.isdir(os.path.join(path, "steamapps")):
            return path
    return None


def libraries(root):
    """Every steamapps folder Steam knows about (libraryfolders.vdf), main one first."""
    out = [os.path.join(root, "steamapps")]
    try:
        with open(os.path.join(root, "steamapps", "libraryfolders.vdf"), encoding="utf-8") as f:
            for m in re.finditer(r'^\s*"path"\s+"((?:[^"\\]|\\.)*)"', f.read(), re.M):
                out.append(os.path.join(m.group(1).replace("\\\\", "\\"), "steamapps"))
    except OSError:
        pass
    return out


MANIFEST = """"AppState"
{{
\t"appid"\t\t"{appid}"
\t"Universe"\t\t"1"
\t"StateFlags"\t\t"1026"
\t"installdir"\t\t"{installdir}"
\t"LastUpdated"\t\t"0"
\t"SizeOnDisk"\t\t"0"
\t"buildid"\t\t"0"
\t"BytesToDownload"\t\t"0"
\t"BytesDownloaded"\t\t"0"
\t"AutoUpdateBehavior"\t\t"0"
}}
"""


def main():
    if len(sys.argv) != 3 or not sys.argv[1].isdigit():
        sys.exit("usage: steam-app-install.py <appid> <installdir>")
    appid, installdir = sys.argv[1:]
    if steam_running():
        print("steam-app-install: Steam is running, leaving it alone")
        return
    root = steam_root()
    if root is None:
        print("steam-app-install: no Steam folder yet (has Steam run once?)")
        return
    name = f"appmanifest_{appid}.acf"
    for lib in libraries(root):
        if os.path.exists(os.path.join(lib, name)):
            return
    path = os.path.join(root, "steamapps", name)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(MANIFEST.format(appid=appid, installdir=installdir))
    os.replace(tmp, path)
    print(f"steam-app-install: {appid} queued for install ({path})")


if __name__ == "__main__":
    main()
