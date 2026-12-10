#!/usr/bin/env python3
"""Set one Steam game's launch options, with Steam Input on, in every Steam user's localconfig.vdf.

Usage: steam-launch-options.py <appid> <launch options>
       steam-launch-options.py --steam-input <appid> <0|2>
         (only switch Steam Input off / on for one app)
       steam-launch-options.py --clear <appid> <marker>
         (undo it, if the launch options still contain <marker>)

The value lives at UserLocalConfigStore/Software/Valve/Steam/apps/<appid>/
LaunchOptions (what Steam writes when you edit a game's Properties ->
Launch Options). Steam Input is UserLocalConfigStore/apps/<appid>/
UseSteamControllerConfig ("2" on). Steam rewrites the file while it runs, so this only touches
it when no Steam client is running; run it right before Steam starts
(modules/streaming/play-together.nix).
"""
import glob
import os
import re
import sys

STEAM_DIRS = ["~/.local/share/Steam", "~/.steam/steam"]


# steam_running() and configs() match scripts/steam/steam-input-settings.py; each
# script is copied to the store on its own, so they can't import each other.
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


PATH = ["UserLocalConfigStore", "Software", "Valve", "Steam", "apps"]
TOKEN = re.compile(r'"((?:[^"\\]|\\.)*)"|([{}])')


def find_block(text, path):
    """(start, end) of the body of the block at `path` (between its braces), or None."""
    stack = []
    pending = None
    for m in TOKEN.finditer(text):
        if m.group(2) == "{":
            stack.append(pending)
            pending = None
            if stack == path:
                start = m.end()
                inner = 0
                for n in TOKEN.finditer(text, start):
                    if n.group(2) == "{":
                        inner += 1
                    elif n.group(2) == "}":
                        if inner == 0:
                            return start, n.start()
                        inner -= 1
                return None
        elif m.group(2) == "}":
            stack.pop()
            pending = None
        elif pending is None:
            pending = m.group(1)
        else:
            pending = None  # key/value pair done
    return None


def escape(value):
    return value.replace("\\", "\\\\").replace('"', '\\"')


def set_key(text, path, key, value):
    """Set `key` in the block at `path`, adding the block (inside its parent) if missing."""
    block = find_block(text, path)
    if block is None:
        if len(path) == 1:
            raise ValueError(f"no {path[0]} block")
        text = set_block(text, path[:-1], path[-1])
        block = find_block(text, path)
    indent = "\t" * len(path)
    line = f'{indent}"{key}"\t\t"{escape(value)}"'
    body = text[block[0]:block[1]]
    pattern = re.compile(rf'^{indent}"{re.escape(key)}"\t\t"(?:[^"\\\n]|\\.)*"$', re.M)
    if pattern.search(body):
        body = pattern.sub(lambda _: line, body, count=1)
    else:
        close = body.rfind("\n") + 1
        body = body[:close] + line + "\n" + body[close:]
    return text[:block[0]] + body + text[block[1]:]


def set_block(text, path, name):
    """Add an empty block `name` at the end of the block at `path` (which may itself be missing)."""
    if find_block(text, path) is None:
        if len(path) == 1:
            raise ValueError(f"no {path[0]} block")
        text = set_block(text, path[:-1], path[-1])
    parent = find_block(text, path)
    indent = "\t" * len(path)
    close = text.rfind("\n", 0, parent[1]) + 1
    return text[:close] + f'{indent}"{name}"\n{indent}{{\n{indent}}}\n' + text[close:]


def pin_app(text, appid, launch_options):
    # Properties -> Launch Options.
    text = set_key(text, PATH + [appid], "LaunchOptions", launch_options)
    # Properties -> Controller -> "Enable Steam Input" (2 on, 0 off): the
    # emulators started through this game need Steam's virtual pads.
    return set_key(text, ["UserLocalConfigStore", "apps", appid], "UseSteamControllerConfig", "2")


def remove_key(text, path, key, only_if=None):
    """Drop `key` from the block at `path` (if its value contains `only_if`, when given)."""
    block = find_block(text, path)
    if block is None:
        return text
    indent = "\t" * len(path)
    pattern = re.compile(rf'^{indent}"{re.escape(key)}"\t\t"((?:[^"\\\n]|\\.)*)"\n', re.M)
    body = text[block[0]:block[1]]
    m = pattern.search(body)
    if m is None or (only_if is not None and only_if not in m.group(1)):
        return text
    body = body[:m.start()] + body[m.end():]
    return text[:block[0]] + body + text[block[1]:]


def unpin_app(text, appid, marker):
    """Undo pin_app, but only if the launch options are still ours (contain `marker`)."""
    if find_block(text, PATH + [appid]) is None:
        return text
    before = text
    text = remove_key(text, PATH + [appid], "LaunchOptions", only_if=marker)
    if text == before:
        return text
    return remove_key(text, ["UserLocalConfigStore", "apps", appid], "UseSteamControllerConfig")


def set_steam_input(text, appid, value):
    """Properties -> Controller -> "Enable Steam Input" for one app: "0" off, "2" on."""
    return set_key(text, ["UserLocalConfigStore", "apps", appid], "UseSteamControllerConfig", value)


def main():
    if sys.argv[1:2] == ["--steam-input"]:
        args = sys.argv[2:]
        if len(args) != 2 or not args[0].isdigit() or args[1] not in ("0", "2"):
            sys.exit("usage: steam-launch-options.py --steam-input <appid> <0|2>")
        if steam_running():
            print("steam-launch-options: Steam is running, leaving its config alone")
            return
        for path in configs():
            with open(path, encoding="utf-8") as f:
                old = f.read()
            new = set_steam_input(old, *args)
            if new != old:
                tmp = path + ".tmp"
                with open(tmp, "w", encoding="utf-8") as f:
                    f.write(new)
                os.replace(tmp, path)
                print(f"steam-launch-options: {args[0]} Steam Input -> {args[1]} in {path}")
        return
    clear = sys.argv[1:2] == ["--clear"]
    args = sys.argv[2:] if clear else sys.argv[1:]
    if len(args) != 2 or not args[0].isdigit():
        sys.exit("usage: steam-launch-options.py [--clear] <appid> <launch options | marker>")
    appid, value = args
    if steam_running():
        print("steam-launch-options: Steam is running, leaving its config alone")
        return
    for path in configs():
        with open(path, encoding="utf-8") as f:
            old = f.read()
        try:
            new = unpin_app(old, appid, value) if clear else pin_app(old, appid, value)
        except ValueError as e:
            print(f"steam-launch-options: {e}, skipped {path}")
            continue
        if new != old:
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(new)
            os.replace(tmp, path)
            what = "launch options and Steam Input restored" if clear else f"-> {value!r}, Steam Input on,"
            print(f"steam-launch-options: {appid} {what} in {path}")


if __name__ == "__main__":
    main()
