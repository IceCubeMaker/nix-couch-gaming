#!/usr/bin/env python3
"""Connected Remote Play guests straight from the Steam client's own API.

play-together only knows the sessions RemotePlayWhatever opened. Guests invited
through Steam's overlay (Big Picture -> Remote Play Together, which is how the
ROM tiles are played) open sessions it never sees, so split-screen fell back to
"Player2", "Player3". The Steamworks flat API does see them: this lists the
Remote Play sessions and asks Steam Friends for each session's persona name.

libsteam_api.so ships with games, not with Steam itself, so the path comes from
STEAM_API_LIB or, failing that, the first Steam library copy that has the flat
API (cached under ~/.cache/split-screen). Prints one JSON line:

  {"guests": [{"session": 1, "steamid": "...", "name": "...", "client": "..."}]}

or {"guests": [], "error": "..."} when there is no usable library, so callers
can fall back to the play-together sources."""
import ctypes
import glob
import json
import os
import sys

DONOR_APP = 1118310   # Steam's free RetroArch: the app every ROM tile runs as
CACHE = os.path.expanduser("~/.cache/split-screen/steam-api-lib.txt")


def fail(message):
    print(json.dumps({"guests": [], "error": message}))
    return 0


def steam_libraries():
    """Steam's install plus the extra library folders from libraryfolders.vdf."""
    roots = [os.path.expanduser("~/.local/share/Steam")]
    for vdf in glob.glob(os.path.expanduser("~/.local/share/Steam/steamapps/libraryfolders.vdf")):
        try:
            with open(vdf, encoding="utf-8", errors="replace") as f:
                for line in f:
                    if '"path"' in line:
                        roots.append(line.split('"path"', 1)[1].split('"')[1])
        except (OSError, IndexError):
            pass
    return roots


def usable(path):
    """A game's libsteam_api.so that has the flat API we need (recent SDK)."""
    try:
        lib = ctypes.CDLL(path)
        return bool(lib.SteamAPI_InitFlat and lib.SteamAPI_SteamRemotePlay_v004)
    except (OSError, AttributeError):
        return False


def find_lib():
    wanted = os.environ.get("STEAM_API_LIB")
    if wanted:
        return wanted if usable(wanted) else None
    try:
        cached = open(CACHE, encoding="utf-8").read().strip()
        if cached and usable(cached):
            return cached
    except OSError:
        pass
    for root in steam_libraries():
        common = os.path.join(root, "steamapps", "common")
        candidates = (glob.glob(os.path.join(common, "*", "lib*", "libsteam_api.so"))
                      + glob.glob(os.path.join(common, "*", "*_Data", "Plugins", "libsteam_api.so")))
        for path in candidates:
            if usable(path):
                try:
                    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
                    with open(CACHE, "w", encoding="utf-8") as f:
                        f.write(path)
                except OSError:
                    pass
                return path
    return None


def sessions(lib):
    """Remote Play sessions in session-index order, with their Steam names."""
    lib.SteamAPI_SteamRemotePlay_v004.restype = ctypes.c_void_p
    lib.SteamAPI_SteamFriends_v018.restype = ctypes.c_void_p
    for name, args, restype in (
            ("SteamAPI_ISteamRemotePlay_GetSessionCount", [ctypes.c_void_p], ctypes.c_uint32),
            ("SteamAPI_ISteamRemotePlay_GetSessionID", [ctypes.c_void_p, ctypes.c_uint32], ctypes.c_uint32),
            ("SteamAPI_ISteamRemotePlay_GetSessionSteamID", [ctypes.c_void_p, ctypes.c_uint32], ctypes.c_uint64),
            ("SteamAPI_ISteamRemotePlay_GetSessionClientName", [ctypes.c_void_p, ctypes.c_uint32], ctypes.c_char_p),
            ("SteamAPI_ISteamFriends_GetFriendPersonaName", [ctypes.c_void_p, ctypes.c_uint64], ctypes.c_char_p)):
        fn = getattr(lib, name)
        fn.argtypes, fn.restype = args, restype

    remote_play = lib.SteamAPI_SteamRemotePlay_v004()
    friends = lib.SteamAPI_SteamFriends_v018()
    guests = []
    for index in range(lib.SteamAPI_ISteamRemotePlay_GetSessionCount(remote_play)):
        session = lib.SteamAPI_ISteamRemotePlay_GetSessionID(remote_play, index)
        steamid = lib.SteamAPI_ISteamRemotePlay_GetSessionSteamID(remote_play, session)
        name = lib.SteamAPI_ISteamFriends_GetFriendPersonaName(friends, steamid) or b""
        client = lib.SteamAPI_ISteamRemotePlay_GetSessionClientName(remote_play, session) or b""
        guests.append({"session": int(session), "steamid": str(steamid),
                       "name": name.decode("utf-8", "replace"),
                       "client": client.decode("utf-8", "replace")})
    return guests


def main():
    lib_path = find_lib()
    if not lib_path:
        return fail("no libsteam_api.so with the flat Remote Play API (set STEAM_API_LIB)")
    os.environ.setdefault("SteamAppId", str(DONOR_APP))
    os.environ.setdefault("SteamGameId", str(DONOR_APP))
    lib = ctypes.CDLL(lib_path)
    message = ctypes.c_char_p()
    lib.SteamAPI_InitFlat.argtypes = [ctypes.POINTER(ctypes.c_char_p)]
    lib.SteamAPI_InitFlat.restype = ctypes.c_int
    error = lib.SteamAPI_InitFlat(ctypes.byref(message))
    if error != 0:   # k_ESteamAPIInitResult_OK is 0
        return fail((message.value or b"").decode("utf-8", "replace") or f"SteamAPI_InitFlat {error}")
    try:
        guests = sessions(lib)
    finally:
        lib.SteamAPI_Shutdown()
    print(json.dumps({"guests": guests}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
