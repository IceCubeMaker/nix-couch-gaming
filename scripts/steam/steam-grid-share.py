#!/usr/bin/env python3
"""One set of library art for every Steam account on this machine.

Steam keeps custom art (covers, heroes, logos, icons: SteamGridDB picks, the
ROM tiles' art) per account, in userdata/<account>/config/grid. This merges
those folders into one shared folder and replaces each with a symlink to it,
so art set in any account shows in all of them, also in accounts that sign
in later. Run while Steam is closed (before Big Picture starts).

Merging: per file name, the newest file wins; nothing is deleted (a folder
can hold a game's cover as .png and .jpg, and marker files such as
<id>.sgdbhero next to <id>.jpg). Files are hard-linked from the old
folder, which stays as grid.before-share as a backup.
"""
import os
import sys
from pathlib import Path

STEAM = Path.home() / ".local/share/Steam"
SHARED = Path.home() / ".local/share/steam-shared-grid"


def merge(source: Path) -> int:
    """Link source's files into SHARED where newer; returns files taken."""
    taken = 0
    for f in source.iterdir():
        # the ROM shortcut sync links art in from the ROM folders: keep links
        link = f.is_symlink()
        if not link and not f.is_file():
            continue
        target = SHARED / f.name
        if os.path.lexists(target) and target.lstat().st_mtime >= f.lstat().st_mtime:
            continue
        tmp = SHARED / f".{f.name}.tmp"
        tmp.unlink(missing_ok=True)
        if link:
            tmp.symlink_to(os.readlink(f))
            mtime = f.lstat().st_mtime
            os.utime(tmp, (mtime, mtime), follow_symlinks=False)
        else:
            try:
                os.link(f, tmp)
            except OSError:  # other filesystem
                tmp.write_bytes(f.read_bytes())
                os.utime(tmp, (f.stat().st_atime, f.stat().st_mtime))
        os.replace(tmp, target)
        taken += 1
    return taken


def main() -> int:
    userdata = STEAM / "userdata"
    if not userdata.is_dir():
        return 0
    SHARED.mkdir(parents=True, exist_ok=True)
    for account in sorted(userdata.iterdir()):
        # "0" and "anonymous" are placeholders, not accounts
        if not account.name.isdigit() or account.name == "0" or not account.is_dir():
            continue
        grid = account / "config/grid"
        if grid.is_symlink():
            if grid.resolve() == SHARED.resolve():
                continue
            grid.unlink()
        elif grid.is_dir():
            backup = account / "config/grid.before-share"
            if backup.exists():
                print(f"{account.name}: {backup} already exists, leaving this account alone", file=sys.stderr)
                continue
            taken = merge(grid)
            grid.rename(backup)
            print(f"{account.name}: merged {taken} files, old folder kept as {backup.name}")
        grid.parent.mkdir(parents=True, exist_ok=True)
        grid.symlink_to(SHARED)
    return 0


if __name__ == "__main__":
    sys.exit(main())
