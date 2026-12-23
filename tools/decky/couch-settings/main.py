"""Couch Settings backend: runs `couch-settings` (nix-couch-gaming) for the panel.

Settings and their values come from `couch-settings list`; a change is
`couch-settings set <id> <json value>`, written into the emulator's config at once.
"""
import asyncio
import json
import os

import decky

COUCH_SETTINGS = "/run/current-system/sw/bin/couch-settings"


async def run(*args):
    env = dict(os.environ, HOME=decky.DECKY_USER_HOME)
    env.pop("XDG_STATE_HOME", None)  # Decky's own; the player's default is wanted
    proc = await asyncio.create_subprocess_exec(
        COUCH_SETTINGS, *args, env=env,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
    )
    out, err = await proc.communicate()
    return proc.returncode, out.decode(), err.decode()


class Plugin:
    async def get_settings(self):
        code, out, err = await run("list")
        if code != 0:
            decky.logger.error("couch-settings list failed: %s", err.strip())
            return {"error": "Emulator settings couldn't be loaded. Try again after a restart."}
        return json.loads(out)

    async def set_setting(self, setting_id: str, value_json: str):
        code, _, err = await run("set", setting_id, value_json)
        if code != 0:
            decky.logger.error("couch-settings set %s failed: %s", setting_id, err.strip())
        # non-empty means failed; the panel shows its own message, this is for its log
        return (err.strip() or "failed") if code else ""

    async def reset_setting(self, setting_id: str):
        code, _, err = await run("reset", setting_id)
        if code != 0:
            decky.logger.error("couch-settings reset %s failed: %s", setting_id, err.strip())
        return (err.strip() or "failed") if code else ""

    async def get_config(self):
        """Settings from the Nix module (config.json next to this file)."""
        try:
            path = os.path.join(os.fspath(decky.DECKY_PLUGIN_DIR), "config.json")
            with open(path, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {"positional_apps": []}

    async def _main(self):
        decky.logger.info("Couch Settings loaded")

    async def _unload(self):
        pass
