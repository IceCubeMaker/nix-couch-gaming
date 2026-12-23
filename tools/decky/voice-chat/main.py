"""Voice Chat backend: runs `couch-voice` (nix-couch-gaming) for the panel.

Rooms and calls come from `couch-voice status`; join, leave, mute, unmute,
show and hide are the same commands, run against the background Element
(`shown` reads whether its window is on screen);
login passes the password to `couch-voice login` on stdin.
"""
import asyncio
import json
import os
import signal

import decky

COUCH_VOICE = "/run/current-system/sw/bin/couch-voice"


def kill_tree(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


async def run(*args, stdin=None, timeout=30):
    """(returncode, stdout, stderr); a missing couch-voice or a call that
    hangs (Element not answering) comes back as an error, never an exception."""
    env = dict(os.environ, HOME=decky.DECKY_USER_HOME)
    env.pop("XDG_STATE_HOME", None)  # Decky's own
    env.setdefault("DISPLAY", ":0")  # for show/hide
    try:
        proc = await asyncio.create_subprocess_exec(
            COUCH_VOICE, *args, env=env,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
            start_new_session=True,  # a timeout kills its children too
        )
    except FileNotFoundError:
        return 127, "", "Voice chat is not set up on this system (gaming.voiceChat)."
    try:
        out, err = await asyncio.wait_for(
            proc.communicate(stdin.encode() if stdin else None), timeout)
    except asyncio.TimeoutError:
        kill_tree(proc)
        await proc.wait()
        return 124, "", f"couch-voice {args[0]} did not answer within {timeout} s"
    return proc.returncode, out.decode(errors="replace"), err.decode(errors="replace").strip()


class Plugin:
    async def status(self):
        try:
            code, out, err = await run("status", timeout=15)
            if code != 0:
                return {"error": err or "couch-voice failed"}
            return json.loads(out)
        except Exception as e:
            decky.logger.exception("status")
            return {"error": f"Voice chat status failed: {e}"}

    async def shown(self):
        """True/False: the Element window is on screen; None when unknown."""
        try:
            code, out, _ = await run("shown", timeout=10)
            return json.loads(out) if code == 0 else None
        except Exception:
            decky.logger.exception("shown")
            return None

    async def command(self, *args):
        try:
            code, _, err = await run(*args)
        except Exception as e:
            decky.logger.exception("command %s", args)
            return str(e)
        if code != 0:
            decky.logger.error(err)
        return (err or f"couch-voice {args[0] if args else ''} failed") if code else ""

    async def login(self, user: str, password: str):
        # The password goes in on stdin, never on a command line.
        try:
            code, _, err = await run(
                "login", stdin=json.dumps({"user": user, "password": password}), timeout=60)
        except Exception as e:
            decky.logger.exception("login")
            return str(e)
        return (err or "login failed") if code else ""

    async def _main(self):
        decky.logger.info("Voice Chat loaded")

    async def _unload(self):
        pass
