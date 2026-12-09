#!/usr/bin/env python3
"""Add the time played through the Play Together donor to each ROM tile's Steam playtime.

Usage: steam-shortcut-playtime.py <sessions dir>

A ROM tile hands its game to the donor (modules/streaming/play-together.nix),
so Steam counts the minutes for the donor and about one for the tile.
play-together-launch writes one file per game into <sessions dir>: "<tile game
id> <start> <pid>", and touches it while the game runs, so its mtime is the
end even if the game was killed. This folds finished sessions into the tile's
UserLocalConfigStore/Software/Valve/Steam/apps/<signed appid> Playtime,
Playtime2wks (minutes) and LastPlayed, which Steam reads for non-Steam
shortcuts at start. Steam rewrites localconfig.vdf while it runs, so this only
runs when no Steam client is running (right before Steam starts).
"""
import glob
import importlib.util
import os
import struct
import sys

# Its VDF helpers. Nix copies each script to the store on its own, so the
# module passes the path in; from a checkout it's the file next to this one.
spec = importlib.util.spec_from_file_location("slo", os.environ.get(
    "STEAM_LAUNCH_OPTIONS",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "steam-launch-options.py")))
slo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(slo)


def alive(pid):
    """That session's play-together-launch still runs (not just a reused pid after a reboot)."""
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            return b"play-together-launch" in f.read()
    except OSError:
        return False


def read_sessions(folder):
    """{appid (unsigned 32-bit): [seconds, last end]} plus the files used."""
    totals, used = {}, []
    for path in sorted(glob.glob(os.path.join(folder, "*.session"))):
        try:
            gameid, start, pid = open(path).read().split()[:3]
            gameid, start, pid = int(gameid), int(start), int(pid)
            end = int(os.stat(path).st_mtime)
        except (OSError, ValueError):
            continue
        if alive(pid):
            continue  # still being played
        # A shortcut's game id is (appid << 32) | 0x02000000; accept the bare appid too.
        gameid %= 1 << 64  # in case it was printed as a signed 64-bit number
        appid = gameid >> 32 if gameid >= 1 << 32 else gameid
        entry = totals.setdefault(appid, [0, 0])
        entry[0] += max(0, end - start)
        entry[1] = max(entry[1], end)
        used.append(path)
    return totals, used


def shortcut_ids(config):
    """Appids in the shortcuts.vdf next to this localconfig.vdf (binary: \\x02appid\\0 + uint32)."""
    try:
        data = open(os.path.join(os.path.dirname(config), "shortcuts.vdf"), "rb").read()
    except OSError:
        return set()
    ids, key, at = set(), b"\x02appid\x00", 0
    while (at := data.find(key, at)) >= 0:
        at += len(key)
        ids.add(struct.unpack_from("<I", data, at)[0])
    return ids


def get_key(text, path, key):
    block = slo.find_block(text, path)
    if block is None:
        return None
    pending = None
    depth = 0
    for m in slo.TOKEN.finditer(text, block[0], block[1]):
        if m.group(2) == "{":
            depth += 1
            pending = None
        elif m.group(2) == "}":
            depth -= 1
        elif depth:
            continue
        elif pending is None:
            pending = m.group(1)
        else:
            if pending == key:
                return m.group(1)
            pending = None
    return None


def add_playtime(text, appid, seconds, end):
    signed = str(appid - (1 << 32) if appid >= 1 << 31 else appid)
    path = slo.PATH + [signed]
    minutes = round(seconds / 60)
    for key in ("Playtime", "Playtime2wks"):
        old = get_key(text, path, key)
        old = int(old) if old and old.isdigit() else 0
        text = slo.set_key(text, path, key, str(old + minutes))
    last = get_key(text, path, "LastPlayed")
    if not (last and last.isdigit() and int(last) >= end):
        text = slo.set_key(text, path, "LastPlayed", str(end))
    return text


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: steam-shortcut-playtime.py <sessions dir>")
    if slo.steam_running():
        print("steam-shortcut-playtime: Steam is running, leaving its config alone")
        return
    totals, used = read_sessions(sys.argv[1])
    if not used:
        return
    for path in slo.configs():
        ours = {a: t for a, t in totals.items() if a in shortcut_ids(path)}
        if not ours:
            continue
        with open(path, encoding="utf-8") as f:
            text = f.read()
        try:
            for appid, (seconds, end) in ours.items():
                text = add_playtime(text, appid, seconds, end)
        except ValueError as e:
            print(f"steam-shortcut-playtime: {e}, skipped {path}")
            continue
        tmp = path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)
        for appid, (seconds, _) in ours.items():
            print(f"steam-shortcut-playtime: +{round(seconds / 60)} min for shortcut {appid} in {path}")
    # Counted (or for no known tile): either way, don't count them again.
    for path in used:
        os.remove(path)


if __name__ == "__main__":
    main()
