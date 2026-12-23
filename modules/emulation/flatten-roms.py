#!@python3@/bin/python3
"""Move ROM files out of sub-folders into their platform folder.

    flatten-roms [--apply] [ROM_ROOT]

Without --apply it only prints what it would do (dry run). ROM_ROOT defaults
to $ROM_ROOT, then ~/Games/ROMs. Folders that hold a game made of several
files are left alone: disc sets with a cue/gdi/m3u/ccd/mds sheet, extracted
WiiU/PS3/PSP/Vita/Switch/3DS/Wii/GC/Xbox games, and any folder containing a
file named .noflatten.
"""
import argparse
import os
import shutil
import sys

# A file with one of these extensions points at sibling files (tracks, discs).
MULTI_FILE_EXTS = {".cue", ".gdi", ".m3u", ".ccd", ".mds", ".toc"}
# Entries (files or folders, case-insensitive) that mark an extracted
# folder-based game; the folder that contains them is the game.
FOLDER_GAME_MARKERS = {
    "ps3_game", "ps3_disc.sfb", "usrdir", "param.sfo",  # PS3 / PSP / Vita
    "psp_game", "sce_sys", "eboot.bin",
    "exefs", "romfs",  # Switch / 3DS extracted
    "sys", "files",  # Wii / GameCube extracted (Dolphin FST)
    "default.xbe", "default.xex",  # Xbox / Xbox 360
    ".noflatten",
}
# WiiU: code/content/meta; any two of them mark a title folder.
WIIU_DIRS = {"code", "content", "meta"}


def protected_reason(dirpath, dirnames, filenames):
    names = {n.lower() for n in dirnames + filenames}
    for fn in filenames:
        ext = os.path.splitext(fn)[1].lower()
        if ext in MULTI_FILE_EXTS:
            return "multi-file set ({})".format(fn)
    hit = sorted(names & FOLDER_GAME_MARKERS)
    if hit:
        return "folder game ({})".format(hit[0])
    lower_dirs = {d.lower() for d in dirnames}
    if len(lower_dirs & WIIU_DIRS) >= 2:
        return "WiiU title (code/content/meta)"
    return None


def flatten(root, apply):
    if not os.path.isdir(root):
        print("flatten-roms: {} is not a folder".format(root), file=sys.stderr)
        return 1
    verb = "move" if apply else "would move"
    moved = skipped = 0
    for platform in sorted(os.listdir(root)):
        pdir = os.path.join(root, platform)
        if not os.path.isdir(pdir) or os.path.islink(pdir):
            continue
        taken = set(os.listdir(pdir))
        moves = []
        for dirpath, dirnames, filenames in os.walk(pdir):
            dirnames.sort()
            if dirpath == pdir:
                continue
            reason = protected_reason(dirpath, dirnames, filenames)
            if reason:
                print("skip {}: {}".format(dirpath, reason))
                skipped += 1
                dirnames[:] = []
                continue
            for fn in sorted(filenames):
                moves.append(os.path.join(dirpath, fn))
        for src in moves:
            fn = os.path.basename(src)
            dst_name = fn
            if dst_name in taken:
                base, ext = os.path.splitext(fn)
                i = 1
                while "{}_{}{}".format(base, i, ext) in taken:
                    i += 1
                dst_name = "{}_{}{}".format(base, i, ext)
            taken.add(dst_name)
            dst = os.path.join(pdir, dst_name)
            print("{} {} -> {}".format(verb, src, dst))
            moved += 1
            if apply:
                shutil.move(src, dst)
        if apply:
            # Remove folders emptied by the moves (deepest first, up to the
            # platform folder). Empty folders inside skipped games stay.
            emptied = {os.path.dirname(src) for src in moves}
            for d in sorted(emptied, key=len, reverse=True):
                while d != pdir and d.startswith(pdir + os.sep):
                    try:
                        os.rmdir(d)  # only succeeds for empty folders
                    except OSError:
                        break
                    d = os.path.dirname(d)
    if apply:
        print("moved {} file(s), skipped {} folder(s)".format(moved, skipped))
    else:
        print("dry run: {} file(s) would move, {} folder(s) skipped; "
              "re-run with --apply to do it".format(moved, skipped))
    return 0


def main():
    ap = argparse.ArgumentParser(
        prog="flatten-roms",
        description="Move ROM files from sub-folders into their platform folder. "
        "Dry run unless --apply is given.")
    ap.add_argument("root", nargs="?",
                    default=os.environ.get("ROM_ROOT", os.path.expanduser("~/Games/ROMs")))
    ap.add_argument("--apply", action="store_true", help="actually move files")
    ap.add_argument("--dry-run", action="store_true",
                    help="only print what would happen (the default)")
    args = ap.parse_args()
    if args.apply and args.dry_run:
        ap.error("--apply and --dry-run are mutually exclusive")
    return flatten(args.root, args.apply)


if __name__ == "__main__":
    sys.exit(main())
