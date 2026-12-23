"""Couch Settings backend: runs `couch-settings` (nix-couch-gaming) for the panel.

Settings and their values come from `couch-settings list`; a change is
`couch-settings set <id> <json value>`, written into the emulator's config at once.
"""
import asyncio
import json
import os
import signal

import decky

COUCH_SETTINGS = "/run/current-system/sw/bin/couch-settings"


def kill_tree(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


async def run(*args, timeout=60):
    """(returncode, stdout, stderr); never raises for a missing or hung command."""
    env = dict(os.environ, HOME=decky.DECKY_USER_HOME)
    env.pop("XDG_STATE_HOME", None)  # Decky's own; the player's default is wanted
    try:
        proc = await asyncio.create_subprocess_exec(
            COUCH_SETTINGS, *args, env=env,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            start_new_session=True,  # a timeout kills its children too
        )
    except FileNotFoundError:
        return 127, "", "couch-settings is not installed (no emulator has menu settings)"
    try:
        out, err = await asyncio.wait_for(proc.communicate(), timeout)
    except asyncio.TimeoutError:
        kill_tree(proc)
        await proc.wait()
        return 124, "", f"couch-settings {args[0]} did not finish within {timeout} s"
    return proc.returncode, out.decode(errors="replace"), err.decode(errors="replace")


async def change(*args):
    """"" on success, else the error text for a toast."""
    try:
        code, _, err = await run(*args)
    except Exception as e:
        decky.logger.exception("couch-settings %s", args)
        return str(e)
    if code == 0:
        return ""
    decky.logger.error(err)
    return err.strip() or f"couch-settings {args[0]} failed"


class Plugin:
    async def get_settings(self):
        """{emulator: {title, settings}}, {} when no emulator has menu
        settings (couch-settings is only installed then), or {error}."""
        try:
            if not os.path.exists(COUCH_SETTINGS):
                return {}
            code, out, err = await run("list", timeout=20)
            if code != 0:
                decky.logger.error(err)
                return {"error": "Emulator settings couldn't be loaded. Try again after a restart."}
            return json.loads(out)
        except Exception as e:
            decky.logger.exception("get_settings")
            return {"error": "Emulator settings couldn't be loaded. Try again after a restart."}

    async def set_setting(self, setting_id: str, value_json: str):
        return await change("set", setting_id, value_json)

    async def reset_setting(self, setting_id: str):
        return await change("reset", setting_id)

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
