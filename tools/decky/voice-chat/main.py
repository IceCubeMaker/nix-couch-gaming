"""Voice Chat backend: runs `couch-voice` (nix-couch-gaming) for the panel.

Rooms and calls come from `couch-voice status`; join, leave, mute, unmute,
show and hide are the same commands, run against the background Element;
login passes the password to `couch-voice login` on stdin.
"""
import asyncio
import json
import os

import decky

COUCH_VOICE = "/run/current-system/sw/bin/couch-voice"


async def run(*args, stdin=None):
    env = dict(os.environ, HOME=decky.DECKY_USER_HOME)
    env.pop("XDG_STATE_HOME", None)  # Decky's own
    env.setdefault("DISPLAY", ":0")  # for show/hide
    proc = await asyncio.create_subprocess_exec(
        COUCH_VOICE, *args, env=env,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
    )
    out, err = await proc.communicate(stdin.encode() if stdin else None)
    return proc.returncode, out.decode(), err.decode().strip()


class Plugin:
    async def status(self):
        code, out, err = await run("status")
        if code != 0:
            return {"error": err or "couch-voice failed"}
        return json.loads(out)

    async def command(self, *args):
        code, _, err = await run(*args)
        if code != 0:
            decky.logger.error(err)
        return err if code else ""

    async def login(self, user: str, password: str):
        # The password goes in on stdin, never on a command line.
        code, _, err = await run("login", stdin=json.dumps({"user": user, "password": password}))
        return err if code else ""

    async def _main(self):
        decky.logger.info("Voice Chat loaded")

    async def _unload(self):
        pass
