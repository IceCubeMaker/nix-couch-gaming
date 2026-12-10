#!/usr/bin/env python3
# Marks Steam's SteamOS first-boot setup (OOBE) as done in ~/.steam/registry.vdf, so
# Big Picture started with -steamos3 (modules/console/console.nix) does not show
# the "select your audio device / network / update" screens. Steam rewrites this file on
# exit, so it runs while Steam is closed (ExecStartPre).
import re, sys, pathlib
p = pathlib.Path.home() / ".steam/registry.vdf"
if not p.exists():
    sys.exit(0)
s = p.read_text()
for key in ("CompletedOOBEStage1", "CompletedOOBE"):
    if re.search(r'"%s"\s+"\d"' % key, s):
        s = re.sub(r'("%s"\s+)"\d"' % key, r'\1"1"', s)
    else:
        # add inside the Valve/Steam key, next to its first value
        s = re.sub(r'("Steam"\s*\n(\s*)\{\n)', lambda m: m.group(1) + m.group(2) + '\t"%s"\t\t"1"\n' % key, s, count=1)
p.write_text(s)
