#!/usr/bin/env python3
"""Merge declared per-game settings into Dolphin's user GameSettings/<ID>.ini.

Usage: dolphin-game-settings.py <spec.json> <GameSettings dir>

spec: {"GKYE01": {"gecko": ["16:9 Widescreen"], "video": {"AspectRatio": "1"}}, ...}

Only ever adds: each Gecko code name is put in [Gecko_Enabled] if it isn't
there yet, and each [Video_Settings] key is set. Codes, cheats and other
sections written by hand (or by Dolphin's own Properties dialog) stay as
they are. The code definitions themselves come from Dolphin's built-in
Sys/GameSettings, so only the names are needed here. Run at home-manager
activation by gaming/emulation/dolphin.nix.
"""
import json
import os
import re
import sys


def sections(lines):
    """[(name or None, [lines])] in file order; None is anything before the first header."""
    out = [(None, [])]
    for line in lines:
        m = re.match(r"^\[([^\]]+)\]\s*$", line)
        if m:
            out.append((m.group(1), []))
        else:
            out[-1][1].append(line)
    return out


def merge(text, gecko, video):
    secs = sections(text.splitlines())
    names = [n for n, _ in secs]

    def body(name):
        if name not in names:
            secs.append((name, []))
            names.append(name)
        return secs[names.index(name)][1]

    if gecko:
        enabled = body("Gecko_Enabled")
        have = {l.strip() for l in enabled}
        for code in gecko:
            if "$" + code not in have:
                enabled.append("$" + code)
    if video:
        vs = body("Video_Settings")
        for key, value in video.items():
            pat = re.compile(r"^\s*" + re.escape(key) + r"\s*=")
            line = f"{key} = {value}"
            for i, l in enumerate(vs):
                if pat.match(l):
                    vs[i] = line
                    break
            else:
                vs.append(line)

    out = []
    for name, lines in secs:
        if name is not None:
            out.append(f"[{name}]")
        out.extend(lines)
    return "\n".join(out).strip("\n") + "\n"


def main():
    spec = json.load(open(sys.argv[1]))
    root = sys.argv[2]
    os.makedirs(root, exist_ok=True)
    for game_id, s in spec.items():
        path = os.path.join(root, game_id + ".ini")
        old = open(path, encoding="utf-8", errors="surrogateescape").read() if os.path.exists(path) else ""
        new = merge(old, s.get("gecko", []), s.get("video", {}))
        if new != old:
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8", errors="surrogateescape") as f:
                f.write(new)
            os.replace(tmp, path)
            print(f"dolphin-game-settings: updated {path}")


if __name__ == "__main__":
    main()
