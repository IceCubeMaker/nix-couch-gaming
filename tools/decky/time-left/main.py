import asyncio
import base64
import http.client
import http.cookiejar
import html
import json
import math
import os
import re
import struct
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

import decky


_HLTB_BASE = "https://howlongtobeat.com"
_HLTB_USER_AGENT = (
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
)
_RA_BASE = "https://retroachievements.org/API/"
_CACHE_30_DAYS = 30 * 24 * 60 * 60
# Achievement labels (which achievement means "beat the game", which are main
# story steps), github.com/IceCubeMaker/steam-achievement-labels, and Steam's
# public global unlock percentages; both kept a day per game.
_LABELS_URL = "https://raw.githubusercontent.com/IceCubeMaker/steam-achievement-labels/main/data/{}.json"
_STORY_URL = "https://raw.githubusercontent.com/IceCubeMaker/steam-achievement-labels/main/story/{}.json"
# links to official character art per game (the images stay where they are)
_CHARACTERS_URL = "https://raw.githubusercontent.com/IceCubeMaker/steam-achievement-labels/main/characters/index.json"
_GLOBAL_PERCENT_URL = (
    "https://api.steampowered.com/ISteamUserStats/GetGlobalAchievementPercentagesForApp/v2/?gameid={}"
)
_LABELS_TTL = 24 * 60 * 60


def _ra_type(achievement):
    """An achievement's RetroAchievements type (progression, win_condition,
    missable or None). The API sends it as "Type"; reading "type" found
    nothing, so ROMs were only auto-finished on mastery, never on beating."""
    value = achievement.get("Type") or achievement.get("type")
    return value.lower() if isinstance(value, str) else None
# Records before version 2 lack the review score and searched No-Intro names
# as they are (so "Legend of Zelda, The - ..." found nothing): looked up again
# once nothing newer waits.
# 3: names lose a ROM file extension before the search; records without a
# match from before are asked again once (matched ones are kept)
_HLTB_RECORD_VERSION = 3
_TAGS_URL = "https://store.steampowered.com/tagdata/populartags/english"
# Steam store tags that make a game endless (no story to finish) when among
# its five most voted. Non-Steam tiles have no tags; _ENDLESS_NAMES covers them.
_ENDLESS_TAGS = {
    "4X",
    "Grand Strategy",
    "Sandbox",
    "Open World Survival Craft",
    "Survival",
    "Massively Multiplayer",
    "MMORPG",
    "Battle Royale",
    "Sports",
    "Racing",
    "City Builder",
    "Colony Sim",
    "Automation",
    "Social Deduction",
    "Party Game",
}
_ENDLESS_NAMES = re.compile(
    r"rocket league|mario kart|smash bros|tetris|mario party|wii sports|fall guys",
    re.IGNORECASE,
)
_CACHE_7_DAYS = 7 * 24 * 60 * 60
_CACHE_6_HOURS = 6 * 60 * 60
_RETRY_SECONDS = 60 * 60
_WINDOW = 14 * 24 * 60 * 60
_SAMPLE_EVERY = 60 * 60
_HALF_LIFE = 4 * 24 * 60 * 60  # momentum: playtime counts half after 4 days

_RA_CONSOLES = {
    "NES": 7,
    "SNES": 3,
    "Game Boy": 4,
    "Game Boy Color": 6,
    "Game Boy Advance": 5,
    "Nintendo 64": 2,
    "Nintendo DS": 18,
    "GameCube": 16,
    "Wii": 19,
    "Wii U": 20,
    "Nintendo 3DS": 62,
}


# A ROM file's extension(s) at the end of a tile name ("Skyward Sword .nkit",
# "… .nkit.iso"): the extensions of modules/emulation/platforms.nix plus
# .nkit. Keep in step with ROM_SUFFIX in src/index.tsx (the shown name).
_ROM_SUFFIX = re.compile(
    r"(\s*\.(nkit|iso|rvz|gcz|ciso|gcm|wbfs|wad|rpx|wua|wud|wux|nsp|xci|nca|nes|unf|unif|sfc|smc"
    r"|n64|z64|v64|gb|gbc|gba|nds|3ds|cia|cci|zip|7z))+$",
    re.IGNORECASE,
)


def _clean_name(name):
    name = _ROM_SUFFIX.sub("", str(name or ""))
    name = re.sub(r"[™®©]", "", name)
    name = re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", name)
    name = re.sub(r"\s+Demo\s*$", "", name, flags=re.IGNORECASE)
    return " ".join(name.split())


def _hltb_query(name):
    """A search name: No-Intro's "Legend of Zelda, The - The Minish Cap" ->
    "The Legend of Zelda: The Minish Cap"."""
    name = _clean_name(name)
    name = re.sub(r"^(.*?), (The|A|An)\b", r"\2 \1", name)
    return name.replace(" - ", ": ")


def _normalize_hltb_name(name):
    value = _clean_name(name).lower()
    value = re.sub(r"[^a-z0-9 ]", " ", value)
    return " ".join(value.split())


def _normalize_ra_name(name):
    value = _clean_name(name).lower()
    value = value.replace(" - ", " ").replace(": ", " ")
    value = unicodedata.normalize("NFKD", value)
    value = "".join(char for char in value if not unicodedata.combining(char))
    value = re.sub(r"[^a-z0-9 ]", " ", value)
    # No-Intro names put the article last ("Legend of Zelda, The - The
    # Minish Cap"), RetroAchievements first ("The Legend of Zelda: The
    # Minish Cap"): drop articles wherever they are.
    return " ".join(word for word in value.split() if word not in ("the", "a", "an"))


def _case_get(mapping, key):
    if not isinstance(mapping, dict):
        return None
    wanted = key.lower()
    for candidate, value in mapping.items():
        if str(candidate).lower() == wanted:
            return value
    return None


def _tokenize_vdf(text):
    tokens = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]
        if char.isspace():
            index += 1
            continue
        if text.startswith("//", index):
            newline = text.find("\n", index + 2)
            index = length if newline < 0 else newline + 1
            continue
        if char in "{}":
            tokens.append(char)
            index += 1
            continue
        if char != '"':
            index += 1
            continue
        index += 1
        value = []
        while index < length:
            char = text[index]
            index += 1
            if char == '"':
                break
            if char == "\\" and index < length:
                escaped = text[index]
                index += 1
                if escaped in ('"', "\\"):
                    value.append(escaped)
                else:
                    value.extend(("\\", escaped))
            else:
                value.append(char)
        tokens.append("".join(value))
    return tokens


def _parse_text_vdf(tokens, index=0, nested=False):
    result = {}
    while index < len(tokens):
        key = tokens[index]
        index += 1
        if key == "}":
            return result, index
        if key == "{":
            continue
        if index >= len(tokens):
            break
        if tokens[index] == "{":
            value, index = _parse_text_vdf(tokens, index + 1, True)
        else:
            value = tokens[index]
            index += 1
        result[key] = value
    return result, index


def _read_cstring(data, index):
    end = data.find(b"\0", index)
    if end < 0:
        raise ValueError("unterminated VDF string")
    return data[index:end].decode("utf-8", "replace"), end + 1


def _parse_binary_map(data, index):
    result = {}
    length = len(data)
    while index < length:
        kind = data[index]
        index += 1
        if kind == 0x08:
            return result, index
        key, index = _read_cstring(data, index)
        if kind == 0x00:
            value, index = _parse_binary_map(data, index)
        elif kind == 0x01:
            value, index = _read_cstring(data, index)
        elif kind == 0x02:
            if index + 4 > length:
                raise ValueError("truncated VDF integer")
            value = struct.unpack_from("<i", data, index)[0]
            index += 4
        else:
            raise ValueError("unsupported VDF field type")
        result[key] = value
    raise ValueError("unterminated VDF map")


class Plugin:
    def __init__(self):
        self.home = os.fspath(decky.DECKY_USER_HOME)
        self.settings_dir = os.fspath(decky.DECKY_PLUGIN_SETTINGS_DIR)
        self.hltb_path = os.path.join(self.settings_dir, "hltb.json")
        self.ra_path = os.path.join(self.settings_dir, "ra.json")
        self.finished_path = os.path.join(self.settings_dir, "finished.json")
        # appid -> unix time it was marked finished (from now on; older ones have none)
        self.finished_at_path = os.path.join(self.settings_dir, "finished-at.json")
        # appid -> unix time it was set aside: not finished, not for now
        self.set_aside_path = os.path.join(self.settings_dir, "set-aside.json")
        self.history_path = os.path.join(self.settings_dir, "playtime-history.json")
        self.endless_path = os.path.join(self.settings_dir, "endless.json")
        # appid -> minutes played when "Still playing" was picked for a game
        # past its estimate: the estimate then stretches beyond that point.
        self.extended_path = os.path.join(self.settings_dir, "extended.json")
        self.tags_path = os.path.join(self.settings_dir, "steam-tags.json")
        self.details_path = os.path.join(self.settings_dir, "store-details.json")
        self.tags_retry = 0.0
        self._ra_unlocks = {}
        self._ra_follows = (0.0, [])

        self.hltb_cache = {}
        self.ra_cache = {"consoles": {}, "games": {}}
        self.finished = []
        self.latest_games = []
        self.background_task = None
        self.hltb_retries = {}
        self.ra_retries = {}
        self.ra_console_retries = {}
        self.ra_progress_retry = 0.0
        self.ra_enabled = False
        self.ra_key = ""
        self.ra_username = ""
        self._credentials_loaded = False
        self._hltb_token_data = None
        self._hltb_cookie_jar = http.cookiejar.CookieJar()
        self._hltb_opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self._hltb_cookie_jar)
        )
        self._last_hltb_request = 0.0
        self._last_ra_request = 0.0
        self._userdata_cache = None
        self._localconfig_cache = (None, None, None)
        self._shortcuts_cache = (None, None, {})

    def _read_json(self, path, default):
        try:
            with open(path, "r", encoding="utf-8") as handle:
                value = json.load(handle)
            return value if isinstance(value, type(default)) else default
        except (OSError, ValueError, TypeError):
            return default

    def _write_json(self, path, value):
        os.makedirs(self.settings_dir, exist_ok=True)
        temporary = None
        try:
            with tempfile.NamedTemporaryFile(
                "w", encoding="utf-8", dir=self.settings_dir, delete=False
            ) as handle:
                temporary = handle.name
                json.dump(value, handle, ensure_ascii=False, separators=(",", ":"))
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary, path)
        finally:
            if temporary and os.path.exists(temporary):
                try:
                    os.unlink(temporary)
                except OSError:
                    pass

    def _load_caches(self):
        now = time.time()
        if os.path.exists(self.hltb_path):
            self.hltb_cache = self._read_json(self.hltb_path, {})
        else:
            legacy_path = os.path.join(
                self.home, ".cache", "bigpicture", "hltb-hours.json"
            )
            legacy = self._read_json(legacy_path, {})
            seeded = {}
            for key, hours in legacy.items():
                match = re.fullmatch(r"steam-(\d+)", str(key))
                if not match:
                    continue
                try:
                    value = float(hours)
                except (TypeError, ValueError):
                    continue
                seeded[match.group(1)] = {
                    "hours": 0.0 if value == -1 else round(value, 1),
                    "name": "",
                    "checked": now,
                }
            self.hltb_cache = seeded
            if seeded:
                self._write_json(self.hltb_path, seeded)

        ra_default = {"consoles": {}, "games": {}, "progress": {}}
        loaded_ra = self._read_json(self.ra_path, ra_default)
        loaded_ra.setdefault("consoles", {})
        loaded_ra.setdefault("games", {})
        loaded_ra.setdefault("progress", {})
        loaded_ra.setdefault("auto_finished", [])
        self.ra_cache = loaded_ra
        loaded_finished = self._read_json(self.finished_path, [])
        self.finished = sorted(
            {
                int(appid)
                for appid in loaded_finished
                if isinstance(appid, (int, str)) and str(appid).lstrip("-").isdigit()
            }
        )

        details = self._read_json(self.details_path, {})
        self.details = details if isinstance(details, dict) else {}
        endless = self._read_json(self.endless_path, {})
        self.endless = endless if isinstance(endless, dict) else {}
        extended = self._read_json(self.extended_path, {})
        self.extended = extended if isinstance(extended, dict) else {}
        finished_at = self._read_json(self.finished_at_path, {})
        self.finished_at = finished_at if isinstance(finished_at, dict) else {}
        set_aside = self._read_json(self.set_aside_path, {})
        self.set_aside = set_aside if isinstance(set_aside, dict) else {}
        # appid -> {fetched, has_story, finish {id: confidence}, story [ids],
        # percent {id: % of players}}; "_auto": games finished from a label once
        # (after "Not finished" they stay unfinished).
        self.labels_path = os.path.join(self.settings_dir, "labels.json")
        labels = self._read_json(self.labels_path, {})
        self.labels = labels if isinstance(labels, dict) else {}
        self.label_task = None
        tags = self._read_json(self.tags_path, {})
        self.tags = tags if isinstance(tags, dict) else {}
        history = self._read_json(self.history_path, {})
        self.history = history if isinstance(history, dict) else {}

    def _record_playtime(self, appid, minutes, now):
        """Add a total-playtime sample: at most hourly, or when it changed."""
        if minutes is None:
            return
        samples = [
            sample
            for sample in self.history.get(str(appid), [])
            if isinstance(sample, list) and len(sample) == 2
        ]
        if not samples or (
            samples[-1][1] != minutes or now - samples[-1][0] >= _SAMPLE_EVERY
        ):
            samples.append([now, minutes])
            self._history_dirty = True
        self.history[str(appid)] = samples

    def _last_played_at(self, now):
        """When any game's playtime last went up: momentum's "today"."""
        latest = 0
        for samples in self.history.values():
            for previous, current in zip(samples, samples[1:]):
                if current[1] > previous[1]:
                    latest = max(latest, current[0])
        return latest or now

    def _momentum_minutes(self, appid, today, two_weeks=None):
        """Minutes played in the 14 days up to `today`, recent ones counting more.

        `today` is the last time anything was played, so a break from gaming
        doesn't wear momentum down. Each rise between two samples counts at
        0.5 ** (age / 4 days): the last day played weighs ~0.8 a day later,
        a week before it ~0.3. Samples older than the 14 days go, except the
        newest of those (the baseline). Steam's own two-week minutes (Steam
        games) cover what the history doesn't have yet, counted as a week old.
        """
        samples = self.history.get(str(appid), [])
        old = [sample for sample in samples if today - sample[0] > _WINDOW]
        if len(old) > 1:
            samples = samples[len(old) - 1 :]
            self.history[str(appid)] = samples
            self._history_dirty = True
        weighted = 0.0
        seen = 0
        for previous, current in zip(samples, samples[1:]):
            if today - current[0] > _WINDOW:
                continue
            gained = max(0, current[1] - previous[1])
            seen += gained
            age = max(0, today - current[0])
            weighted += gained * 0.5 ** (age / _HALF_LIFE)
        if two_weeks:
            weighted += max(0, two_weeks - seen) * 0.5 ** ((_WINDOW / 2) / _HALF_LIFE)
        return round(weighted)

    def _auto_finish(self, appid, earned, total):
        """Mark a ROM finished once all its counted achievements are earned.

        Counted = progression and win-condition achievements where the set
        types them, else all. Each game is marked once: after "Not finished"
        in the panel it stays unfinished.
        """
        done = self.ra_cache.setdefault("auto_finished", [])
        if total <= 0 or earned < total or appid in done:
            return
        done.append(appid)
        self._save_ra()
        if appid not in self.finished:
            self._mark_finished(appid)
            decky.logger.info("all achievements earned: %s marked finished", appid)

    def _save_hltb(self):
        self._write_json(self.hltb_path, self.hltb_cache)

    def _save_ra(self):
        self._write_json(self.ra_path, self.ra_cache)

    def _load_ra_credentials(self):
        if self._credentials_loaded:
            return
        self._credentials_loaded = True
        config_dir = os.path.join(self.home, ".config")
        try:
            with open(
                os.path.join(config_dir, "retroachievements", "web-api-key"),
                "r",
                encoding="utf-8",
            ) as handle:
                self.ra_key = handle.read().strip()
        except OSError:
            self.ra_key = ""

        username = ""
        try:
            with open(
                os.path.join(config_dir, "retroachievements", "username"),
                "r",
                encoding="utf-8",
            ) as handle:
                username = handle.read().strip()
        except OSError:
            pass
        if not username:
            cfg_path = os.path.join(config_dir, "retroarch", "retroarch.cfg")
            try:
                with open(cfg_path, "r", encoding="utf-8", errors="replace") as handle:
                    for line in handle:
                        match = re.match(r'\s*cheevos_username\s*=\s*"([^"]*)"', line)
                        if match and match.group(1).strip():
                            username = match.group(1).strip()
                            break
            except OSError:
                pass
        self.ra_username = username
        self.ra_enabled = bool(self.ra_key and self.ra_username)

    def _find_userdata(self):
        base = os.path.join(self.home, ".local", "share", "Steam", "userdata")
        newest_path = None
        newest_mtime = -1
        try:
            entries = os.scandir(base)
        except OSError:
            self._userdata_cache = None
            return None
        with entries:
            for entry in entries:
                candidate = os.path.join(entry.path, "config", "localconfig.vdf")
                try:
                    mtime = os.stat(candidate).st_mtime_ns
                except OSError:
                    continue
                if mtime > newest_mtime:
                    newest_path = entry.path
                    newest_mtime = mtime
        self._userdata_cache = newest_path
        return newest_path

    def _localconfig_apps(self):
        """Steam's per-app section of localconfig.vdf (parsed again only when
        the file changes), or None."""
        userdata = self._find_userdata()
        if not userdata:
            return None
        path = os.path.join(userdata, "config", "localconfig.vdf")
        try:
            mtime = os.stat(path).st_mtime_ns
        except OSError:
            return None
        cached_path, cached_mtime, parsed = self._localconfig_cache
        if cached_path != path or cached_mtime != mtime:
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as handle:
                    parsed, _ = _parse_text_vdf(_tokenize_vdf(handle.read()))
            except (OSError, ValueError):
                return None
            self._localconfig_cache = (path, mtime, parsed)

        section = _case_get(parsed, "UserLocalConfigStore")
        for key in ("Software", "Valve", "Steam", "apps"):
            section = _case_get(section, key)
        return section if isinstance(section, dict) else None

    def _played_shortcut_appids(self):
        """Non-Steam tiles Steam's localconfig.vdf shows as played. Their
        LastPlayTime in shortcuts.vdf can be 0 (the shortcut sync used to reset
        it on every run), and the frontend only asked about tiles with one, so
        played tiles like Rocket League never reached the ranking."""
        section = self._localconfig_apps() or {}
        appids = []
        for key, app in section.items():
            try:
                signed = int(key)
            except ValueError:
                continue
            # Non-Steam tiles have the top bit set: negative keys here.
            if signed >= 0 or not isinstance(app, dict):
                continue
            try:
                minutes = int(float(_case_get(app, "Playtime") or 0))
                last = int(float(_case_get(app, "LastPlayed") or 0))
            except (TypeError, ValueError, OverflowError):
                continue
            if minutes > 0 or last > 0:
                appids.append(signed + 2**32)
        return sorted(appids)

    def _get_playtime(self, appid):
        section = self._localconfig_apps()
        if section is None:
            return None
        numeric_appid = int(appid)
        signed_appid = (
            numeric_appid - 2**32 if numeric_appid >= 2**31 else numeric_appid
        )
        app = _case_get(section, str(signed_appid))
        value = _case_get(app, "Playtime")
        try:
            minutes = int(float(value))
        except (TypeError, ValueError, OverflowError):
            minutes = None
        pending = self._session_minutes(numeric_appid)
        if pending:
            minutes = (minutes or 0) + pending
        return minutes

    def _session_minutes(self, appid):
        """Minutes of Play Together sessions not yet folded into localconfig.vdf.

        A ROM tile runs its game through the donor app; play-together-launch
        writes "<tile game id> <start> <pid>" per session and touches the file
        while the game runs (its mtime is the end). steam-shortcut-playtime.py
        adds them to Playtime only when Steam next starts.
        """
        folder = os.path.join(self.home, ".local", "share", "play-together", "playtime")
        seconds = 0
        try:
            names = os.listdir(folder)
        except OSError:
            return 0
        for name in names:
            if not name.endswith(".session"):
                continue
            path = os.path.join(folder, name)
            try:
                with open(path, "r", encoding="utf-8") as handle:
                    gameid, start = handle.read().split()[:2]
                gameid, start = int(gameid) % 2**64, int(start)
                end = int(os.stat(path).st_mtime)
            except (OSError, ValueError):
                continue
            if (gameid >> 32 if gameid >= 2**32 else gameid) == appid:
                seconds += max(0, end - start)
        return seconds // 60

    def _get_rom_shortcuts(self):
        userdata = self._find_userdata()
        if not userdata:
            return {}
        path = os.path.join(userdata, "config", "shortcuts.vdf")
        try:
            mtime = os.stat(path).st_mtime_ns
        except OSError:
            return {}
        cached_path, cached_mtime, cached = self._shortcuts_cache
        if cached_path == path and cached_mtime == mtime:
            return cached
        roms = {}
        try:
            with open(path, "rb") as handle:
                data = handle.read()
            if not data or data[0] != 0x00:
                raise ValueError("invalid shortcuts VDF root")
            root_name, offset = _read_cstring(data, 1)
            if root_name.lower() != "shortcuts":
                raise ValueError("missing shortcuts VDF root")
            root, _ = _parse_binary_map(data, offset)
            for shortcut in root.values():
                if not isinstance(shortcut, dict):
                    continue
                try:
                    numeric_id = int(shortcut.get("appid")) & 0xFFFFFFFF
                except (TypeError, ValueError):
                    continue
                tags = shortcut.get("tags", {})
                if not isinstance(tags, dict) or tags.get("0") != "bigpicture-rom":
                    continue
                roms[numeric_id] = {
                    "name": str(shortcut.get("AppName", "")),
                    "platform": str(tags.get("1", "")),
                }
        except (OSError, ValueError, struct.error):
            roms = {}
        self._shortcuts_cache = (path, mtime, roms)
        return roms

    def _hltb_cached(self, appid, now=None):
        record = self.hltb_cache.get(str(appid))
        if not isinstance(record, dict):
            return False
        checked = record.get("checked", 0)
        try:
            checked = float(checked)
        except (TypeError, ValueError):
            return False
        return (time.time() if now is None else now) - checked < _CACHE_30_DAYS

    def _ra_progress_cached(self, appid, now=None):
        record = self.ra_cache.get("games", {}).get(str(appid))
        if not isinstance(record, dict):
            return False
        try:
            fetched = float(record.get("fetched", 0))
        except (TypeError, ValueError):
            return False
        return (time.time() if now is None else now) - fetched < _CACHE_6_HOURS

    def _ra_user_progress_cached(self, now=None):
        record = self.ra_cache.get("progress")
        if not isinstance(record, dict):
            return False
        try:
            fetched = float(record.get("fetched", 0))
        except (TypeError, ValueError):
            return False
        return (time.time() if now is None else now) - fetched < _CACHE_6_HOURS

    def _ra_started_appids(self):
        if not self.ra_enabled:
            return set()
        progress = self.ra_cache.get("progress", {})
        results = progress.get("results", []) if isinstance(progress, dict) else []
        awarded_ids = set()
        awarded_results = []
        for result in results if isinstance(results, list) else []:
            if not isinstance(result, dict):
                continue
            try:
                game_id = int(result.get("GameID", 0) or 0)
                num_awarded = int(result.get("NumAwarded", 0) or 0)
            except (TypeError, ValueError, OverflowError):
                continue
            # Subsets ("[Subset - ...]") and hacks ("~Hack~") share a title
            # with the main game once normalized; only the main game counts.
            title = str(result.get("Title", ""))
            if "[Subset" in title or title.startswith("~"):
                continue
            if game_id > 0 and num_awarded > 0:
                awarded_ids.add(game_id)
                awarded_results.append((game_id, result))

        started = set()
        games = self.ra_cache.setdefault("games", {})
        changed = False
        for raw_appid, rom in self._get_rom_shortcuts().items():
            try:
                appid = int(raw_appid)
            except (TypeError, ValueError, OverflowError):
                continue
            if not isinstance(rom, dict):
                continue
            console = _RA_CONSOLES.get(rom.get("platform"))
            wanted = _normalize_ra_name(rom.get("name", ""))
            matched = None
            if console:
                for game_id, result in awarded_results:
                    try:
                        result_console = int(result.get("ConsoleID", 0) or 0)
                    except (TypeError, ValueError, OverflowError):
                        continue
                    if (
                        result_console == console
                        and _normalize_ra_name(result.get("Title", "")) == wanted
                    ):
                        matched = game_id
                        break
            record = games.get(str(appid), {})
            try:
                cached_game_id = int(record.get("game", 0) or 0)
            except (AttributeError, TypeError, ValueError, OverflowError):
                cached_game_id = 0
            if matched:
                started.add(appid)
                if cached_game_id != matched:
                    updated = dict(record) if isinstance(record, dict) else {}
                    updated.update(
                        {
                            "game": matched,
                            "earned": 0,
                            "total": 0,
                            "fetched": 0,
                        }
                    )
                    games[str(appid)] = updated
                    changed = True
            if cached_game_id in awarded_ids:
                started.add(appid)
        if changed:
            self._save_ra()
        return started

    def _pending_count(self, games, now):
        # A lookup that failed waits for its retry time: not pending until
        # then, or a lasting failure (HowLongToBeat down, its API changed)
        # kept the frontend on its quick 20 s refresh and "Looking up N
        # games" for good.
        pending = {
            int(game["appid"])
            for game in games
            if not self._hltb_cached(game["appid"], now)
            and self.hltb_retries.get(int(game["appid"]), 0) <= now
        }
        if self.ra_enabled:
            roms = self._get_rom_shortcuts()
            for game in games:
                rom = roms.get(int(game["appid"]))
                if rom and _RA_CONSOLES.get(rom["platform"]):
                    if (
                        not self._ra_progress_cached(game["appid"], now)
                        and self.ra_retries.get(int(game["appid"]), 0) <= now
                    ):
                        pending.add(int(game["appid"]))
        return len(pending)

    async def get_config(self) -> dict:
        """Settings from the Nix module (config.json next to this file)."""
        try:
            path = os.path.join(os.fspath(decky.DECKY_PLUGIN_DIR), "config.json")
            with open(path, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {"default_menu_accounts": []}

    async def get_estimates(self, games: list) -> dict:
        self._load_ra_credentials()
        self.latest_games = [
            {
                "appid": int(game["appid"]),
                "name": str(game.get("name", "")),
                "shortcut": bool(game.get("shortcut", False)),
            }
            for game in games
        ]
        # Steam's own totals for Steam games; non-Steam tiles use ours.
        steam_minutes = {
            int(game["appid"]): game.get("minutes")
            for game in games
            if isinstance(game.get("minutes"), (int, float))
        }
        steam_two_weeks = {
            int(game["appid"]): game.get("two_weeks")
            for game in games
            if isinstance(game.get("two_weeks"), (int, float))
        }
        now = time.time()
        self._history_dirty = False
        roms = self._get_rom_shortcuts()
        ra_started = sorted(self._ra_started_appids())
        results = {}
        for game in self.latest_games:
            appid = game["appid"]
            hltb_record = self.hltb_cache.get(str(appid))
            hltb_value = (
                float(hltb_record["hours"])
                if self._hltb_cached(appid) and isinstance(hltb_record, dict)
                else None
            )
            ra_value = None
            rom = roms.get(appid)
            if (
                self.ra_enabled
                and rom
                and _RA_CONSOLES.get(rom["platform"])
                and self._ra_progress_cached(appid)
            ):
                record = self.ra_cache["games"].get(str(appid), {})
                if int(record.get("game", 0) or 0) > 0:
                    ra_value = {
                        "earned": int(record.get("earned", 0)),
                        "total": int(record.get("total", 0)),
                        "story": record.get("story"),
                    }
                    self._auto_finish(appid, ra_value["earned"], ra_value["total"])
            playtime = self._get_playtime(appid) if game["shortcut"] else None
            total = playtime if game["shortcut"] else steam_minutes.get(appid)
            self._record_playtime(appid, total, now)
            review = hltb_record.get("review") if isinstance(hltb_record, dict) else None
            results[str(appid)] = {
                "hltb": hltb_value,
                "playtime": playtime,
                "ra": ra_value,
                "review": review,  # HowLongToBeat user rating, 0-100
                "endless_name": bool(game["shortcut"] and _ENDLESS_NAMES.search(game["name"])),
            }
        today = self._last_played_at(now)
        for appid_key, result in results.items():
            result["momentum"] = self._momentum_minutes(
                appid_key, today, steam_two_weeks.get(int(appid_key))
            )
        if self._history_dirty:
            self._write_json(self.history_path, self.history)

        if self.background_task is None or self.background_task.done():
            self.background_task = asyncio.create_task(self._work_queue())
        if self.label_task is None or self.label_task.done():
            self.label_task = asyncio.create_task(self._label_queue())
        labels = {}
        for game in self.latest_games:
            entry = self.labels.get(str(game["appid"]))
            if not game["shortcut"] and isinstance(entry, dict) and "story" in entry:
                labels[str(game["appid"])] = {
                    **{k: entry[k] for k in ("has_story", "finish", "story", "percent")},
                    # the story recaps and next goals (story/ in the dataset)
                    "recaps": entry.get("recaps", {}),
                    "next_goals": entry.get("next_goals", {}),
                }
        return {
            "labels": labels,
            "label_auto": list(self.labels.get("_auto", [])),
            "context": self._context(),
            "games": results,
            "pending": self._pending_count(self.latest_games, time.time()),
            # label fetches still to do: the frontend refreshes often meanwhile
            "labels_pending": len(self._labels_due(time.time())),
            "ra_enabled": self.ra_enabled,
            "ra_started": ra_started,
            "played_shortcuts": self._played_shortcut_appids(),
            "extended": dict(self.extended),
            "endless": dict(self.endless),
            "endless_tags": self._endless_tag_ids(),
            "finished": list(self.finished),
            "finished_at": dict(self.finished_at),
            "set_aside": dict(self.set_aside),
        }

    async def set_endless(self, appid: int, endless) -> dict:
        """Mark a game endless (True), story (False) or back to automatic (None)."""
        if endless is None:
            self.endless.pop(str(int(appid)), None)
        else:
            self.endless[str(int(appid))] = bool(endless)
        self._write_json(self.endless_path, self.endless)
        return dict(self.endless)

    def _endless_tag_ids(self):
        names = self.tags.get("names") if isinstance(self.tags, dict) else None
        if not isinstance(names, dict):
            return []
        return sorted(int(tagid) for tagid, name in names.items() if name in _ENDLESS_TAGS)

    async def get_details(self, appid: int, name: str = "") -> dict:
        """Bits for the home page's details panel, kept a week.

        Steam games: short description, up to four screenshots, genres,
        developer and release date from the Steam store. Non-Steam tiles
        (ROMs, …): the opening of the game's Wikipedia article, plus genre,
        developer, release date and screenshots from RetroAchievements when
        the ROM is matched there.
        """
        appid = int(appid)
        record = self.details.get(str(appid))
        # ROM tiles' records from before v3 searched Wikipedia with the file
        # extension in the name, or took an article about something else
        # (Pikachu for Pokémon Yellow): fetched again
        current = appid < 2**31 or (isinstance(record, dict) and record.get("v", 1) >= 3)
        if isinstance(record, dict) and current and time.time() - float(record.get("fetched", 0)) < _CACHE_7_DAYS:
            return record
        try:
            if appid < 2**31:
                record = await asyncio.to_thread(self._fetch_details, appid)
            else:
                record = await asyncio.to_thread(self._fetch_tile_details, appid, str(name))
        except Exception as error:
            decky.logger.info(f"details for {appid}: {error!r}")
            # an old copy beats nothing; otherwise say it failed, so the
            # frontend asks again later instead of keeping "no details"
            return record if isinstance(record, dict) else {"error": str(error) or type(error).__name__}
        self.details[str(appid)] = record
        self._write_json(self.details_path, self.details)
        return record

    def _fetch_details(self, appid):
        url = "https://store.steampowered.com/api/appdetails?" + urllib.parse.urlencode(
            {"appids": appid, "l": "english"}
        )
        request = urllib.request.Request(url, headers={"User-Agent": "Decky-Time-Left/1.0"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read().decode("utf-8")).get(str(appid), {})
        info = data.get("data") if data.get("success") else None
        if not isinstance(info, dict):
            return {"fetched": time.time()}
        return {
            "fetched": time.time(),
            "description": html.unescape(re.sub(r"<[^>]+>", "", info.get("short_description", ""))).strip(),
            "screenshots": [
                shot.get("path_thumbnail")
                for shot in (info.get("screenshots") or [])[:4]
                if shot.get("path_thumbnail")
            ],
            "genres": [genre.get("description") for genre in info.get("genres") or [] if genre.get("description")][:3],
            "developer": (info.get("developers") or [""])[0],
            "released": (info.get("release_date") or {}).get("date", ""),
        }

    def _fetch_tile_details(self, appid, name):
        record = {"fetched": time.time(), "v": 3}
        title = _hltb_query(name)
        if title:
            # a failed lookup (Wikipedia's 429 rate limit, offline) is not
            # kept for a week as "no description": get_details reports it
            # and the panel asks again on a later visit
            record["description"] = self._wikipedia_summary(title)
        game = self.ra_cache.get("games", {}).get(str(appid), {})
        game_id = int(game.get("game", 0) or 0) if isinstance(game, dict) else 0
        if game_id and self.ra_key:
            try:
                info = self._ra_request("API_GetGame.php", {"y": self.ra_key, "i": game_id})
                media = "https://media.retroachievements.org"
                record["screenshots"] = [
                    media + info[key] for key in ("ImageIngame", "ImageTitle") if info.get(key)
                ]
                record["genres"] = [info["Genre"]] if info.get("Genre") else []
                record["developer"] = info.get("Developer") or info.get("Publisher") or ""
                record["released"] = info.get("Released") or ""
            except Exception:
                pass
        return record

    async def get_ra_unlocks(self, appid: int) -> dict:
        """Recent RetroAchievements unlocks for a ROM tile: yours and those of
        the people you follow, newest first (kept an hour)."""
        appid = int(appid)
        game = self.ra_cache.get("games", {}).get(str(appid), {})
        game_id = int(game.get("game", 0) or 0) if isinstance(game, dict) else 0
        if not (game_id and self.ra_enabled):
            return {"mine": [], "friends": []}
        cached = self._ra_unlocks.get(appid)
        if cached and time.time() - cached[0] < 3600:
            return cached[1]
        try:
            result = await asyncio.to_thread(self._fetch_ra_unlocks, game_id)
        except Exception:
            return cached[1] if cached else {"mine": [], "friends": []}
        self._ra_unlocks[appid] = (time.time(), result)
        return result

    def _fetch_ra_unlocks(self, game_id):
        badge = "https://media.retroachievements.org/Badge/{}.png"

        def unlocks(user, who):
            info = self._ra_request(
                "API_GetGameInfoAndUserProgress.php", {"y": self.ra_key, "u": user, "g": game_id}
            )
            out = []
            for item in (info.get("Achievements") or {}).values():
                date = item.get("DateEarnedHardcore") or item.get("DateEarned")
                if not date:
                    continue
                try:
                    when = time.mktime(time.strptime(date, "%Y-%m-%d %H:%M:%S"))
                except ValueError:
                    continue
                out.append({"icon": badge.format(item.get("BadgeName", "")), "name": item.get("Title", ""),
                            "who": who, "when": int(when)})
            return sorted(out, key=lambda u: -u["when"])

        mine = unlocks(self.ra_username, "You")[:3]
        if time.time() - self._ra_follows[0] > _CACHE_7_DAYS:
            try:
                follows = self._ra_request("API_GetUsersIFollow.php", {"y": self.ra_key, "c": 50})
                names = [r.get("User") for r in follows.get("Results", []) if r.get("User")]
            except Exception:
                names = []
            self._ra_follows = (time.time(), names)
        friends = []
        for name in self._ra_follows[1][:8]:
            try:
                friends += unlocks(name, name)
            except Exception:
                continue
        friends.sort(key=lambda u: -u["when"])
        return {"mine": mine, "friends": friends[:3]}

    def _wikipedia_summary(self, title):
        """First sentences of the best Wikipedia match for a game title."""
        headers = {"User-Agent": "Decky-Time-Left/1.0 (Steam Big Picture plugin)"}
        query = urllib.parse.urlencode(
            {"action": "query", "list": "search", "srsearch": title + " video game",
             "srlimit": 5, "format": "json"}
        )
        request = urllib.request.Request("https://en.wikipedia.org/w/api.php?" + query, headers=headers)
        with urllib.request.urlopen(request, timeout=20) as response:
            hits = json.loads(response.read().decode("utf-8")).get("query", {}).get("search", [])
        wanted = _normalize_ra_name(title)
        pages = [hit["title"] for hit in hits if not hit["title"].lower().startswith("list of")]
        # The article named like the game first, then the hits sharing the
        # most words with the title, "(video game)" pages ahead of others.
        # The first whose summary is about one video game wins: the top hit
        # for Pokémon Yellow was Pikachu (a species), and a series article
        # describes no game in particular.
        bare = lambda p: _normalize_ra_name(re.sub(r"\s*\(.*\)", "", p))
        words = set(wanted.split())
        pages.sort(key=lambda p: (bare(p) != wanted, -len(words & set(bare(p).split())), "video game" not in p.lower()))
        for page in pages[:4]:
            url = "https://en.wikipedia.org/api/rest_v1/page/summary/" + urllib.parse.quote(page.replace(" ", "_"), safe="")
            with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20) as response:
                summary = json.loads(response.read().decode("utf-8"))
            if summary.get("type") == "disambiguation":
                continue
            # Wikidata's short description ("1998 video game", "2001
            # action-adventure game") when there is one; an extract mentions
            # video games for a character too ("Pokémon species")
            described = summary.get("description")
            about = str(described or summary.get("extract") or "").lower()
            if ("game" if described else "video game") in about and "series" not in about:
                return str(summary.get("extract") or "").strip()
        # none: no description (a shorter title found related but different
        # games, e.g. The Legend of Zelda (1986) for Ocarina of Time)
        return ""

    def _fetch_tags(self):
        request = urllib.request.Request(_TAGS_URL, headers={"User-Agent": "Decky-Time-Left/1.0"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read().decode("utf-8"))
        names = {str(item["tagid"]): str(item["name"]) for item in data if "tagid" in item}
        if not names:
            raise ValueError("no Steam tags")
        self.tags = {"fetched": time.time(), "names": names}
        self._write_json(self.tags_path, self.tags)

    def _fetch_labels(self, appid):
        """One game's labels plus the global unlock % of its story/finish
        achievements. A game the dataset doesn't cover is kept as missing."""
        entry = {"fetched": time.time()}
        try:
            with urllib.request.urlopen(_LABELS_URL.format(appid), timeout=20) as response:
                data = json.load(response)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                entry["missing"] = True
                return entry
            raise
        achievements = data.get("achievements", {})
        finish = {
            aid: float(achievements.get(aid, {}).get("confidence", 0.5)) for aid in data.get("finish", [])
        }
        story = [
            aid for aid, value in achievements.items()
            if {"story", "finish"} & set(value.get("labels", [])) and aid not in finish
        ]
        percent = {}
        try:
            with urllib.request.urlopen(_GLOBAL_PERCENT_URL.format(appid), timeout=20) as response:
                for item in json.load(response)["achievementpercentages"]["achievements"]:
                    if item["name"] in finish or item["name"] in story:
                        percent[item["name"]] = float(item["percent"])
        except Exception:
            pass
        # "Story so far" recaps per story step (story/ in the same dataset,
        # written to stop at their step): achievement id -> text
        # and the "next goal" after each step: what to do now to reach the next one
        recaps, next_goals = {}, {}
        if story:
            try:
                with urllib.request.urlopen(_STORY_URL.format(appid), timeout=20) as response:
                    steps = json.load(response).get("steps", {})
                steps = {aid: v for aid, v in steps.items() if isinstance(v, dict)}
                recaps = {aid: str(v["text"]) for aid, v in steps.items() if v.get("text")}
                next_goals = {aid: str(v["next"]) for aid, v in steps.items() if v.get("next")}
            except Exception:
                pass  # 404: no recaps for this game (yet)
        entry.update(
            has_story=bool(data.get("has_story", True)), finish=finish, story=story, percent=percent,
            recaps=recaps, next_goals=next_goals,
        )
        return entry

    def _labels_due(self, now):
        """Steam games whose labels copy is over a day old, or was cached
        before recaps/next goals existed (fetched now, not in a day)."""
        due = []
        for game in self.latest_games:
            entry = self.labels.get(str(game["appid"])) or {}
            if not game["shortcut"] and (
                now - float(entry.get("fetched", 0)) > _LABELS_TTL
                or (entry.get("story") and "next_goals" not in entry)
            ):
                due.append(game["appid"])
        return due

    async def _label_queue(self):
        """Fetch labels for the asked Steam games whose copy is over a day
        old, one per second; a failure keeps the old copy and retries in an hour."""
        try:
            while True:
                now = time.time()
                due = self._labels_due(now)
                if not due:
                    return
                key = str(due[0])
                try:
                    self.labels[key] = await asyncio.to_thread(self._fetch_labels, due[0])
                except Exception:
                    old = self.labels.get(key) or {}
                    # retry in an hour (the next_goals default stops the
                    # "cached before next goals" rule from retrying at once)
                    self.labels[key] = {
                        "next_goals": {}, **old, "fetched": now - _LABELS_TTL + _RETRY_SECONDS,
                    }
                self._write_json(self.labels_path, self.labels)
                await asyncio.sleep(1)
        finally:
            if self.label_task is asyncio.current_task():
                self.label_task = None

    def _context(self):
        """What the player is on right now: a Switch/3DS stream (the
        stream-small-screen flag ChillPuter's Sunshine hooks set) and how many
        physical controllers are connected (Steam's and Sunshine's virtual pads
        live under /devices/virtual and are left out)."""
        runtime = f"/run/user/{os.stat(self.home).st_uid}"
        pads = 0
        try:
            with open("/proc/bus/input/devices", encoding="utf-8", errors="replace") as handle:
                for block in handle.read().split("\n\n"):
                    if re.search(r"H: Handlers=.*\bjs\d", block) and "S: Sysfs=/devices/virtual/" not in block:
                        pads += 1
        except OSError:
            pass
        return {"handheld": os.path.exists(os.path.join(runtime, "stream-small-screen")), "pads": pads}

    async def auto_finish_label(self, appid: int) -> list:
        """A high-confidence "beat the game" achievement was earned: mark the
        game finished, once (after "Not finished" it stays unfinished)."""
        value = int(appid)
        done = self.labels.setdefault("_auto", [])
        if value not in done:
            done.append(value)
            self._write_json(self.labels_path, self.labels)
            if value not in self.finished:
                self._mark_finished(value)
        return list(self.finished)

    async def set_extended(self, appid: int, minutes) -> dict:
        """"Still playing" on a game past its estimate: remember the minutes
        played now (None forgets it)."""
        key = str(int(appid))
        if minutes is None:
            self.extended.pop(key, None)
        else:
            self.extended[key] = int(minutes)
        self._write_json(self.extended_path, self.extended)
        return dict(self.extended)

    async def get_character(self, appid: int, key: str = "") -> dict:
        """A game's character art (transparent, facing left once `flip` is
        applied), shown on the home panel's right side: {"url": data URL,
        "flip": bool, "crop": [l, t, r, b] | None, "layout": {...}}, url ""
        if none. Your own characters/<appid>.png wins; otherwise the shared
        index (image links, steam:<appid> or `key`, the title:<slug> of a
        non-Steam game) and a downloaded copy in characters/cache/.
        characters/<appid>.json (optional) overrides flip, crop and layout
        for whichever art is shown (see _LAYOUT)."""
        return await asyncio.to_thread(self._character, int(appid), key)

    # Per-game placement hints for the home panel, in an index entry's or the
    # local characters/<appid>.json's "layout" object (local keys win):
    #   scale       character height multiplier vs the default (0.5-1.6)
    #   x, y        character offset in em, +x right, +y down (-30..30)
    #   logo        "head" (beside the character's head; default with art),
    #               "legs" (over its legs, where that clears the text, else
    #               beside the head), "title" (as the panel's title, default
    #               without art) or "none" (the name as text only)
    #   logoScale   logo size multiplier (0.4-2)
    #   logoX/logoY logo offset in em (-30..30)
    # Numbers only, clamped; unknown keys and wrong types are ignored. The
    # panel still falls back to the title logo when a spot would collide
    # with the text (narrow screens), whatever the hints say. Local layout
    # keys override the index's one by one (a key can't be removed, only
    # set). The local file may also set "flip" (true/false) and "crop" (as
    # in the index) for the art shown.
    _LAYOUT = {
        "scale": (0.5, 1.6),
        "x": (-30.0, 30.0),
        "y": (-30.0, 30.0),
        "logoScale": (0.4, 2.0),
        "logoX": (-30.0, 30.0),
        "logoY": (-30.0, 30.0),
    }
    _LOGO_SPOTS = ("head", "legs", "title", "none")

    @classmethod
    def _layout(cls, *sources):
        layout = {}
        for source in sources:
            if not isinstance(source, dict):
                continue
            for name, (low, high) in cls._LAYOUT.items():
                value = source.get(name)
                # bool is an int in Python: True must not become 1.0
                if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
                    layout[name] = min(high, max(low, float(value)))
            if source.get("logo") in cls._LOGO_SPOTS:
                layout["logo"] = source["logo"]
        return layout

    @staticmethod
    def _crop(value):
        """[left, top, right, bottom] as fractions: the figure's box, or None."""
        if not (isinstance(value, list) and len(value) == 4):
            return None
        if not all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in value):
            return None
        left, top, right, bottom = (min(1.0, max(0.0, float(x))) for x in value)
        return [left, top, right, bottom] if right - left > 0.02 and bottom - top > 0.02 else None

    def _character(self, appid, key):
        folder = os.path.join(self.settings_dir, "characters")
        try:
            with open(os.path.join(folder, f"{appid}.json")) as f:
                local = json.load(f)
            if not isinstance(local, dict):
                local = {}
        except (OSError, ValueError):
            local = {}
        found = self._character_art(folder, appid, key)
        entry = found.pop("entry", {})
        # a real true/false only ("false" as a string is not a flip)
        flip = next((v for v in (local.get("flip"), entry.get("flip")) if isinstance(v, bool)), False)
        crop = self._crop(local["crop"]) if "crop" in local else self._crop(entry.get("crop"))
        return {
            **found,
            "flip": bool(flip) if found["url"] else False,
            "crop": crop if found["url"] else None,
            "layout": self._layout(entry.get("layout"), local.get("layout")),
        }

    def _character_art(self, folder, appid, key):
        """{"url": data URL or "", "entry": the index entry used}."""
        try:
            with open(os.path.join(folder, f"{appid}.png"), "rb") as f:
                return {"url": "data:image/png;base64," + base64.b64encode(f.read()).decode()}
        except OSError:
            pass
        index = self._character_index(folder)
        entry = index.get(f"steam:{appid}") or (index.get(key) if key else None)
        if not isinstance(entry, dict) or not str(entry.get("url", "")).startswith("https://"):
            return {"url": ""}
        cache = os.path.join(folder, "cache")
        os.makedirs(cache, exist_ok=True)
        stamp = re.sub(r"[^A-Za-z0-9]", "", base64.urlsafe_b64encode(entry["url"].encode()).decode())[-24:]
        path = os.path.join(cache, f"{appid}-{stamp}")
        if not os.path.exists(path):
            try:
                request = urllib.request.Request(entry["url"], headers={"User-Agent": "Decky-Time-Left/1.0"})
                with urllib.request.urlopen(request, timeout=20) as response:
                    kind = response.headers.get_content_type()
                    data = response.read(16 * 1024 * 1024 + 1)
                if not kind.startswith("image/") or len(data) > 16 * 1024 * 1024:
                    return {"url": ""}
                for old in os.listdir(cache):
                    if old.startswith(f"{appid}-") and old != os.path.basename(path):
                        os.remove(os.path.join(cache, old))
                # written whole, then moved in place: a power-off mid-write
                # must not leave a truncated picture that is served forever
                with tempfile.NamedTemporaryFile("wb", dir=cache, delete=False) as f:
                    temp = f.name
                    try:
                        f.write(kind.encode() + b"\n" + data)
                    except OSError:
                        os.unlink(temp)
                        raise
                try:
                    os.replace(temp, path)
                except OSError:
                    os.unlink(temp)
                    raise
            except (OSError, urllib.error.URLError, http.client.HTTPException, ValueError) as error:
                decky.logger.info(f"character art for {appid}: {error}")
                return {"url": ""}
        try:
            with open(path, "rb") as f:
                kind, _, data = f.read().partition(b"\n")
        except OSError as error:
            decky.logger.info(f"character art for {appid}: {error}")
            return {"url": ""}
        return {"url": f"data:{kind.decode()};base64," + base64.b64encode(data).decode(), "entry": entry}

    def _character_index(self, folder):
        """The shared character index, fetched at most once a day."""
        path = os.path.join(folder, "index.json")
        try:
            fresh = time.time() - os.path.getmtime(path) < 86400
        except OSError:
            fresh = False
        # no copy yet and the last fetch failed (offline): wait before the
        # next attempt instead of a 20 s try on every panel request
        if not fresh and time.time() < getattr(self, "_index_retry", 0):
            fresh = True
        if not fresh:
            try:
                with urllib.request.urlopen(_CHARACTERS_URL, timeout=20) as response:
                    index = json.loads(response.read())
                if isinstance(index, dict):
                    os.makedirs(folder, exist_ok=True)
                    self._write_json(path, index)
            except (OSError, urllib.error.URLError, http.client.HTTPException, ValueError) as error:
                decky.logger.info(f"character index: {error}")
                try:
                    os.utime(path)  # keep the old copy; retry tomorrow
                except OSError:
                    self._index_retry = time.time() + _RETRY_SECONDS
        try:
            with open(path) as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def _mark_finished(self, appid, finished=True):
        """Finished (dated, and no longer set aside) or back to unfinished."""
        value, key = int(appid), str(int(appid))
        current = set(self.finished)
        if finished:
            current.add(value)
            self.finished_at.setdefault(key, int(time.time()))
            if self.set_aside.pop(key, None) is not None:
                self._write_json(self.set_aside_path, self.set_aside)
        else:
            current.discard(value)
            self.finished_at.pop(key, None)
        self.finished = sorted(current)
        self._write_json(self.finished_path, self.finished)
        self._write_json(self.finished_at_path, self.finished_at)

    async def set_finished(self, appid: int, finished: bool) -> list:
        self._mark_finished(appid, finished)
        return list(self.finished)

    async def set_aside_game(self, appid: int, aside: bool) -> dict:
        """Set a game aside (not finished, just not for now) or bring it back.
        Setting aside a game marked finished unmarks it: that's what
        "finished" meant for games dropped after a look."""
        key = str(int(appid))
        if aside:
            self.set_aside[key] = int(time.time())
            if int(appid) in self.finished:
                self._mark_finished(appid, False)
        else:
            self.set_aside.pop(key, None)
        self._write_json(self.set_aside_path, self.set_aside)
        return dict(self.set_aside)

    async def _main(self):
        self._load_caches()
        self._load_ra_credentials()
        decky.logger.info("Time Left loaded")

    async def _unload(self):
        for task in (self.background_task, self.label_task):
            if task and not task.done():
                task.cancel()
                try:
                    await task
                except asyncio.CancelledError:
                    pass
        self.background_task = None
        self.label_task = None

    def _next_hltb_game(self, now):
        for game in self.latest_games:
            appid = game["appid"]
            if self._hltb_cached(appid, now):
                continue
            if self.hltb_retries.get(appid, 0) > now:
                continue
            return game
        # then refresh records from before the review score / name fix
        for game in self.latest_games:
            appid = game["appid"]
            record = self.hltb_cache.get(str(appid))
            if isinstance(record, dict) and record.get("v", 1) < _HLTB_RECORD_VERSION:
                stale = record.get("v", 1) < 2 or not record.get("hours")
                if stale and self.hltb_retries.get(appid, 0) <= now:
                    return game
        return None

    def _ra_jobs(self, now):
        if not self.ra_enabled:
            return []
        roms = self._get_rom_shortcuts()
        jobs = []
        for game in self.latest_games:
            appid = game["appid"]
            rom = roms.get(appid)
            console = _RA_CONSOLES.get(rom["platform"]) if rom else None
            if (
                console
                and not self._ra_progress_cached(appid, now)
                and self.ra_retries.get(appid, 0) <= now
            ):
                jobs.append((game, rom, console))
        return jobs

    async def _work_queue(self):
        try:
            while True:
                # Steam's tag names first: one quick request that decides
                # which games are endless.
                now = time.time()
                if (
                    now - float(self.tags.get("fetched", 0) or 0) > _CACHE_30_DAYS
                    and self.tags_retry <= now
                ):
                    try:
                        await asyncio.to_thread(self._fetch_tags)
                    except Exception:
                        self.tags_retry = time.time() + _RETRY_SECONDS
                    continue

                game = self._next_hltb_game(time.time())
                if game:
                    appid = game["appid"]
                    await self._wait_hltb_gap()
                    try:
                        result = await asyncio.to_thread(
                            self._lookup_hltb, game["name"]
                        )
                    except Exception:
                        self.hltb_retries[appid] = time.time() + _RETRY_SECONDS
                    else:
                        hours, matched_name, review = result
                        self.hltb_cache[str(appid)] = {
                            "hours": hours,
                            "name": matched_name,
                            "review": review,
                            "checked": time.time(),
                            "v": _HLTB_RECORD_VERSION,
                        }
                        self._save_hltb()
                        decky.logger.info("hltb %s -> %s", game["name"], hours)
                    continue

                now = time.time()
                if (
                    self.ra_enabled
                    and not self._ra_user_progress_cached(now)
                    and self.ra_progress_retry <= now
                ):
                    try:
                        await self._ra_get_user_progress()
                    except Exception:
                        self.ra_progress_retry = time.time() + _RETRY_SECONDS
                    continue

                jobs = self._ra_jobs(time.time())
                if not jobs:
                    return
                game, rom, console = jobs[0]
                # If the frontend added a new game during the RA phase, HLTB
                # lookups retain priority over further RA requests.
                if self._next_hltb_game(time.time()):
                    continue
                try:
                    await self._lookup_ra(game, rom, console)
                except Exception:
                    self.ra_retries[game["appid"]] = time.time() + _RETRY_SECONDS
        finally:
            if self.background_task is asyncio.current_task():
                self.background_task = None

    async def _wait_hltb_gap(self):
        delay = 1.5 - (time.monotonic() - self._last_hltb_request)
        if delay > 0:
            await asyncio.sleep(delay)
        self._last_hltb_request = time.monotonic()

    async def _wait_ra_gap(self):
        delay = 1.0 - (time.monotonic() - self._last_ra_request)
        if delay > 0:
            await asyncio.sleep(delay)
        self._last_ra_request = time.monotonic()

    def _hltb_request(self, url, data=None, headers=None):
        request_headers = {
            "User-Agent": _HLTB_USER_AGENT,
            "Referer": _HLTB_BASE + "/",
            "Origin": _HLTB_BASE,
        }
        request_headers.update(headers or {})
        request = urllib.request.Request(
            url,
            data=data,
            method="POST" if data is not None else "GET",
            headers=request_headers,
        )
        with self._hltb_opener.open(request, timeout=15) as response:
            return response.read().decode("utf-8")

    def _refresh_hltb_token(self):
        url = "%s/api/search/site/init?t=%d" % (
            _HLTB_BASE,
            int(time.time() * 1000),
        )
        payload = json.loads(self._hltb_request(url))
        if not payload.get("token"):
            raise ValueError("HLTB did not return a token")
        self._hltb_token_data = payload
        return payload

    def _lookup_hltb(self, query):
        cleaned = _hltb_query(query)
        if self._hltb_token_data is None:
            self._refresh_hltb_token()
        body = {
            "searchType": "games",
            "searchTerms": [w for w in (w.strip(",:;") for w in cleaned.split()) if w],
            "searchPage": 1,
            "size": 5,
            "searchOptions": {
                "games": {
                    "userId": 0,
                    "platform": "",
                    "sortCategory": "popular",
                    "rangeCategory": "main",
                    "rangeTime": {"min": None, "max": None},
                    "gameplay": {
                        "perspective": "",
                        "flow": "",
                        "genre": "",
                        "difficulty": "",
                    },
                    "rangeYear": {"max": "", "min": ""},
                    "modifier": "",
                },
                "users": {"sortCategory": "postcount"},
                "lists": {"sortCategory": "follows"},
                "filter": "",
                "sort": 0,
                "randomizer": 0,
            },
            "useCache": True,
        }
        token_data = self._hltb_token_data
        if token_data.get("hpKey"):
            body[token_data["hpKey"]] = token_data.get("hpVal", "")
        request_headers = {
            "Content-Type": "application/json",
            "x-auth-token": token_data["token"],
        }
        url = _HLTB_BASE + "/api/search/site"
        try:
            response_text = self._hltb_request(
                url, json.dumps(body).encode("utf-8"), request_headers
            )
        except urllib.error.HTTPError as error:
            if error.code != 403:
                raise
            old_hp_key = token_data.get("hpKey")
            token_data = self._refresh_hltb_token()
            if old_hp_key:
                body.pop(old_hp_key, None)
            if token_data.get("hpKey"):
                body[token_data["hpKey"]] = token_data.get("hpVal", "")
            request_headers["x-auth-token"] = token_data["token"]
            response_text = self._hltb_request(
                url, json.dumps(body).encode("utf-8"), request_headers
            )

        data = json.loads(response_text).get("data") or []
        if not data:
            return 0.0, "", None
        normalized_query = _normalize_hltb_name(cleaned)
        match = next(
            (
                item
                for item in data
                if _normalize_hltb_name(item.get("game_name", "")) == normalized_query
            ),
            data[0],
        )
        try:
            hours = round(float(match.get("comp_main", 0) or 0) / 3600, 1)
        except (TypeError, ValueError):
            hours = 0.0
        try:
            review = int(match.get("review_score") or 0) or None
        except (TypeError, ValueError):
            review = None
        return hours, str(match.get("game_name", "") or ""), review

    def _ra_request(self, endpoint, params):
        query = urllib.parse.urlencode(params)
        request = urllib.request.Request(
            _RA_BASE + endpoint + "?" + query,
            headers={"User-Agent": "Decky-Time-Left/1.0"},
        )
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.loads(response.read().decode("utf-8"))

    async def _ra_get_user_progress(self):
        await self._wait_ra_gap()
        response = await asyncio.to_thread(
            self._ra_request,
            "API_GetUserCompletionProgress.php",
            {"y": self.ra_key, "u": self.ra_username, "c": 500},
        )
        results = response.get("Results") if isinstance(response, dict) else None
        if not isinstance(results, list):
            raise ValueError("invalid RetroAchievements user progress")
        fields = ("GameID", "Title", "ConsoleID", "NumAwarded", "MaxPossible")
        self.ra_cache["progress"] = {
            "fetched": time.time(),
            "results": [
                {field: result[field] for field in fields if field in result}
                for result in results
                if isinstance(result, dict)
            ],
        }
        self._save_ra()
        self.ra_progress_retry = 0.0
        self._ra_started_appids()

    async def _ra_get_console_games(self, console):
        key = str(console)
        record = self.ra_cache["consoles"].get(key)
        now = time.time()
        if (
            isinstance(record, dict)
            and now - float(record.get("fetched", 0)) < _CACHE_7_DAYS
        ):
            return record.get("games", [])
        await self._wait_ra_gap()
        games = await asyncio.to_thread(
            self._ra_request,
            "API_GetGameList.php",
            {"y": self.ra_key, "i": console, "f": 1},
        )
        if not isinstance(games, list):
            raise ValueError("invalid RetroAchievements game list")
        self.ra_cache["consoles"][key] = {
            "fetched": time.time(),
            "games": games,
        }
        self._save_ra()
        self.ra_console_retries.pop(console, None)
        return games

    @staticmethod
    def _ra_story(progress):
        """The story of a RetroAchievements set from the progress reply Time
        Left already fetches: Progression achievements in the set's own order
        are the story steps, Win Condition ones the end. Also how many players
        beat it, each step's share of players, and the Missable achievements
        coming up before the step after next. None when the set isn't typed."""
        items = [a for a in (progress.get("Achievements") or {}).values() if isinstance(a, dict)]
        order = lambda a: (int(a.get("DisplayOrder") or 0), int(a.get("ID") or 0))
        earned = lambda a: bool(a.get("DateEarned") or a.get("DateEarnedHardcore"))
        steps = sorted((a for a in items if _ra_type(a) == "progression"), key=order)
        wins = [a for a in items if _ra_type(a) == "win_condition"]
        if not steps and not wins:
            return None
        players = int(progress.get("NumDistinctPlayers") or progress.get("NumDistinctPlayersCasual") or 0)
        share = lambda a: 100.0 * int(a.get("NumAwarded") or 0) / players if players else 0.0
        done = sum(1 for a in steps if earned(a))
        won = any(earned(a) for a in wins)
        ahead = [a for a in steps if not earned(a)]
        nxt = ahead[0] if ahead else (None if won else (wins[0] if wins else None))
        missables = [a for a in items if _ra_type(a) == "missable" and not earned(a)]
        soon_until = order(ahead[1]) if len(ahead) > 1 else (10**9, 0)
        return {
            "done": done,
            "total": len(steps),
            "next": (nxt or {}).get("Title"),
            # the latest story step reached, for "welcome back" after a break
            "last": ([a for a in steps if earned(a)] or [{}])[-1].get("Title"),
            "steps_left": len(ahead) + (0 if won or not wins else 1),
            "finish_rate": round(max(share(a) for a in wins), 1) if wins and players else None,
            # % of the set's players with each story step, in order: the
            # frontend's storyOdds works out "of players who got this far" and
            # where most players who quit stop, as for Steam games
            "chain": [round(share(a), 1) for a in steps] if players else [],
            "missable_soon": sum(1 for a in missables if order(a) < soon_until),
        }

    async def _lookup_ra(self, game, rom, console):
        appid = game["appid"]
        record = self.ra_cache["games"].get(str(appid), {})
        now = time.time()
        game_id = int(record.get("game", 0) or 0)
        if not game_id:
            retry_at = self.ra_console_retries.get(console, 0)
            if retry_at > now:
                raise RuntimeError("RetroAchievements console retry delayed")
            try:
                titles = await self._ra_get_console_games(console)
            except Exception:
                self.ra_console_retries[console] = time.time() + _RETRY_SECONDS
                raise
            wanted = _normalize_ra_name(rom["name"])
            matched = next(
                (
                    item
                    for item in titles
                    if _normalize_ra_name(item.get("Title", "")) == wanted
                ),
                None,
            )
            if matched is None:
                self.ra_cache["games"][str(appid)] = {
                    "game": 0,
                    "earned": 0,
                    "total": 0,
                    "fetched": time.time(),
                }
                self._save_ra()
                return
            try:
                game_id = int(matched["ID"])
            except (KeyError, TypeError, ValueError):
                self.ra_cache["games"][str(appid)] = {
                    "game": 0,
                    "earned": 0,
                    "total": 0,
                    "fetched": time.time(),
                }
                self._save_ra()
                return

        await self._wait_ra_gap()
        progress = await asyncio.to_thread(
            self._ra_request,
            "API_GetGameInfoAndUserProgress.php",
            {
                "y": self.ra_key,
                "u": self.ra_username,
                "g": game_id,
            },
        )
        achievements = progress.get("Achievements", {})
        if not isinstance(achievements, dict):
            achievements = {}
        all_achievements = list(achievements.values())
        counted = [
            achievement
            for achievement in all_achievements
            if isinstance(achievement, dict)
            and _ra_type(achievement) in ("progression", "win_condition")
        ]
        if not counted:
            counted = [
                achievement
                for achievement in all_achievements
                if isinstance(achievement, dict)
            ]
        earned = sum(
            1
            for achievement in counted
            if achievement.get("DateEarned") or achievement.get("DateEarnedHardcore")
        )
        self.ra_cache["games"][str(appid)] = {
            "game": game_id,
            "earned": earned,
            "total": len(counted),
            "story": self._ra_story(progress),
            "fetched": time.time(),
        }
        self._save_ra()
        self.ra_retries.pop(appid, None)
        self._auto_finish(appid, earned, len(counted))
