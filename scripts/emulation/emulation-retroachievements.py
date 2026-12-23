#!/usr/bin/env python3
"""Log every installed emulator into RetroAchievements.

The account (username + password) comes from the setup's secrets; this script
is what carries it into the emulators, because none of them share a config.

Every file this touches belongs to the emulator: each one rewrites its own
config on exit, so nothing here is a managed store symlink. Only the keys that
carry the login are changed -- everything else in the same file (and section)
is left exactly as it was, the same reason the pad-binding module patches its
INIs instead of owning them.

RetroAchievements authenticates with one long-lived token that is the same for
every emulator, so it is fetched once from the login endpoint and reused. If
the endpoint is unreachable (an offline rebuild), the token already in a config
is left alone rather than blanked.

Environment:
  RA_USERNAME  RetroAchievements username; empty disables the whole script.
  RA_PASSWORD  RetroAchievements password, used only to fetch the token.
  RA_PASSWORD_FILE  file holding the password (read at run time, first line);
               used instead of RA_PASSWORD when set.
  RA_CLIENTS   space-separated client ids to configure.
  RA_CURL      curl binary, used for the login request.
  RA_OPENSSL   openssl binary, needed only for DuckStation's encrypted token.
  HOME         the user's home directory.
"""

import base64
import hashlib
import json
import os
import subprocess
import sys
import urllib.parse

LOGIN_URL = "https://retroachievements.org/dorequest.php"
TIMEOUT = 8


def home_dir():
    return os.environ.get("HOME") or os.path.expanduser("~")


def read(path):
    try:
        with open(path, "r", encoding="utf-8", errors="surrogateescape") as handle:
            return handle.read()
    except FileNotFoundError:
        return None


def write_if_changed(path, text):
    # Emulators may rewrite their config while running; only touch the file when
    # our patch actually changes something, so a rebuild never mtime-churns a
    # config the user is mid-edit in and save-on-exit leaves alone.
    if read(path) == text:
        return
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as handle:
        handle.write(text)


def parse_ini(text):
    """Split an INI file into (header-or-None, lines) segments, in order."""
    segments = []
    current = (None, [])
    for line in text.splitlines():
        stripped = line.strip()
        if len(stripped) > 1 and stripped.startswith("[") and stripped.endswith("]"):
            segments.append(current)
            current = (stripped, [])
        else:
            current[1].append(line)
    segments.append(current)
    return segments


def render_ini(segments):
    out = []
    for header, body in segments:
        if header is not None:
            out.append(header)
        out.extend(body)
    return "\n".join(out) + "\n"


def patch_root(text, updates):
    """Replace sectionless keys (RetroArch's config), appending any missing."""
    wanted = {key.lower() for key in updates}
    out = []
    for line in text.splitlines():
        stripped = line.strip()
        if "=" in stripped and stripped.split("=", 1)[0].strip().lower() in wanted:
            continue
        out.append(line)
    while out and out[-1].strip() == "":
        out.pop()
    if out:
        out.append("")
    for key, value in updates.items():
        out.append(f"{key} = {value}")
    return "\n".join(out) + "\n"


def patch_section(text, section, updates):
    """Set keys inside one INI section, leaving every other line untouched."""
    segments = parse_ini(text)
    target = None
    for index, (header, _) in enumerate(segments):
        if header is not None and header[1:-1].strip().lower() == section.lower():
            target = index
            break

    wanted = {key.lower(): value for key, value in updates.items()}
    seen = set()

    if target is None:
        body = [f"{key} = {value}" for key, value in updates.items()]
        segments.append((f"[{section}]", body + [""]))
        return render_ini(segments)

    header, body = segments[target]
    new_body = []
    for line in body:
        stripped = line.strip()
        if "=" in stripped:
            key = stripped.split("=", 1)[0].strip()
            lowered = key.lower()
            if lowered in wanted:
                new_body.append(f"{key} = {wanted[lowered]}")
                seen.add(lowered)
                continue
        new_body.append(line)
    while new_body and new_body[-1].strip() == "":
        new_body.pop()
    for key, value in updates.items():
        if key.lower() not in seen:
            new_body.append(f"{key} = {value}")
    new_body.append("")
    segments[target] = (header, new_body)
    return render_ini(segments)


def quoted(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def fetch_token(username, password):
    curl = os.environ.get("RA_CURL") or "curl"
    # POST with the form body on stdin: the password never appears in a URL
    # (server logs) or on curl's command line (visible in ps).
    body = urllib.parse.urlencode({"r": "login2", "u": username, "p": password})
    try:
        result = subprocess.run(
            [
                curl, "-s", "--max-time", str(TIMEOUT), "--proto", "=https",
                "--data-binary", "@-", LOGIN_URL,
            ],
            input=body.encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        payload = json.loads(result.stdout.decode("utf-8", "replace"))
    except Exception as error:  # any failure keeps whatever token is on disk
        sys.stderr.write(f"retroachievements: login failed ({error}); keeping stored tokens\n")
        return ""
    if not payload.get("Success", True):
        sys.stderr.write("retroachievements: login rejected; keeping stored tokens\n")
        return ""
    return payload.get("Token") or ""


def configure_retroarch(username, password, token):
    # RetroArch takes username + password directly and exchanges them for a
    # token at startup; the token is written too so a later launch needs only
    # the (now stable) token.
    path = os.path.join(home_dir(), ".config/retroarch/retroarch.cfg")
    updates = {
        "cheevos_enable": quoted("true"),
        "cheevos_username": quoted(username),
        "cheevos_password": quoted(password),
    }
    if token:
        updates["cheevos_token"] = quoted(token)
    write_if_changed(path, patch_root(read(path) or "", updates))


def configure_dolphin(username, password, token):
    path = os.path.join(home_dir(), ".config/dolphin-emu/RetroAchievements.ini")
    updates = {"Enabled": "True", "Username": username}
    if token:
        updates["ApiToken"] = token
    write_if_changed(path, patch_section(read(path) or "", "Achievements", updates))


def configure_gopher64(username, password, token):
    # Gopher64 keeps RetroAchievements in a small JSON blob beside its
    # config.json (username/token/enabled plus a few display toggles), so
    # read-modify-write it and preserve the toggles we don't touch.
    path = os.path.join(home_dir(), ".config/gopher64/retroachievements.json")
    data = {}
    try:
        with open(path, "r", encoding="utf-8") as handle:
            loaded = json.load(handle)
        if isinstance(loaded, dict):
            data = loaded
    except (OSError, ValueError):
        data = {}
    data.update({"enabled": True, "username": username})
    if token:
        data["token"] = token
    data.setdefault("token", "")
    for flag in ("hardcore", "challenge", "leaderboard"):
        data.setdefault(flag, False)
    order = ("username", "token", "enabled", "hardcore", "challenge", "leaderboard")
    ordered = {key: data[key] for key in order if key in data}
    write_if_changed(path, json.dumps(ordered, indent=2) + "\n")


def configure_flycast(username, password, token):
    path = os.path.join(home_dir(), ".config/flycast/emu.cfg")
    updates = {"Enabled": "yes", "UserName": username}
    if token:
        updates["Token"] = token
    write_if_changed(path, patch_section(read(path) or "", "achievements", updates))


def configure_pcsx2(username, password, token):
    # PCSX2 reads a Token from the base INI on first run and moves it into its
    # own secrets INI, so writing it here is enough and leaves no token in the
    # base config afterwards.
    path = os.path.join(home_dir(), ".config/PCSX2/inis/PCSX2.ini")
    updates = {"Enabled": "true", "Username": username}
    if token:
        updates["Token"] = token
    write_if_changed(path, patch_section(read(path) or "", "Achievements", updates))


def configure_duckstation(username, password, token):
    path = os.path.join(home_dir(), ".config/duckstation/settings.ini")
    updates = {"Enabled": "true", "Username": username}
    if token:
        encrypted = encrypt_duckstation_token(username, token)
        if encrypted:
            updates["Token"] = encrypted
    write_if_changed(path, patch_section(read(path) or "", "Cheevos", updates))


def configure_ppsspp(username, password, token):
    # PPSSPP keeps password/token in a separate encrypted store, not its INI,
    # so only the username and the feature switch can be seeded; the login is
    # completed once in the UI.
    path = os.path.join(home_dir(), ".config/ppsspp/PSP/SYSTEM/ppsspp.ini")
    updates = {"AchievementsEnable": "True", "AchievementsUserName": username}
    write_if_changed(path, patch_section(read(path) or "", "Achievements", updates))


def encrypt_duckstation_token(username, token):
    # DuckStation stores the token as AES-128-CBC keyed only by the username:
    # SHA256 applied 100001 times gives 32 bytes, the first 16 are the AES key
    # and the next 16 are the IV; the plaintext is zero-padded and base64ed.
    # Reproducing it lets the login be seeded without DuckStation seeing the
    # password. (src/core/achievements.cpp, EncryptLoginToken.)
    openssl = os.environ.get("RA_OPENSSL")
    if not openssl:
        return ""
    try:
        key = hashlib.sha256(username.encode()).digest()
        for _ in range(100000):
            key = hashlib.sha256(key).digest()
        data = token.encode()
        data += b"\x00" * ((-len(data)) % 16)
        result = subprocess.run(
            [
                openssl, "enc", "-aes-128-cbc",
                "-K", key[:16].hex(), "-iv", key[16:32].hex(),
                "-nopad", "-nosalt",
            ],
            input=data,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        if result.returncode != 0:
            sys.stderr.write("retroachievements: DuckStation token encryption failed\n")
            return ""
        return base64.b64encode(result.stdout).decode("ascii")
    except Exception as error:
        sys.stderr.write(f"retroachievements: DuckStation token encryption failed ({error})\n")
        return ""


CLIENTS = {
    "retroarch": configure_retroarch,
    "dolphin": configure_dolphin,
    "gopher64": configure_gopher64,
    "flycast": configure_flycast,
    "pcsx2": configure_pcsx2,
    "duckstation": configure_duckstation,
    "ppsspp": configure_ppsspp,
}


def main():
    username = os.environ.get("RA_USERNAME", "")
    password = os.environ.get("RA_PASSWORD", "")
    password_file = os.environ.get("RA_PASSWORD_FILE", "")
    if password_file:
        try:
            with open(password_file, encoding="utf-8") as handle:
                password = handle.readline().rstrip("\r\n")
        except OSError as error:
            sys.stderr.write(f"retroachievements: cannot read password file ({error}); keeping stored tokens\n")
            password = ""
    clients = os.environ.get("RA_CLIENTS", "").split()
    if not username:
        return 0
    token = fetch_token(username, password) if password else ""
    for client in clients:
        handler = CLIENTS.get(client)
        if handler:
            handler(username, password, token)
    return 0


if __name__ == "__main__":
    sys.exit(main())
