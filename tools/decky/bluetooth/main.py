"""Bluetooth backend: list paired devices and connect/disconnect them.

Uses bluetoothctl (BlueZ) via subprocess. All commands run as the user
who owns the session, so bluetoothctl can reach the user-session DBus.
Every call has a timeout: without bluetoothd, bluetoothctl waits forever.
"""
import asyncio
import os
import re
import signal

import decky

NOT_SET_UP = "Bluetooth is not set up on this system (hardware.bluetooth.enable)."


class Unavailable(Exception):
    pass


def kill_tree(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


async def bt(*args, timeout=10):
    try:
        proc = await asyncio.create_subprocess_exec(
            "bluetoothctl", *args,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
            env={"HOME": decky.DECKY_USER_HOME,
                 "PATH": "/run/current-system/sw/bin"},
            start_new_session=True,  # a timeout kills its children too
        )
    except FileNotFoundError:
        raise Unavailable(NOT_SET_UP)
    try:
        out, _ = await asyncio.wait_for(proc.communicate(), timeout)
    except asyncio.TimeoutError:
        kill_tree(proc)
        await proc.wait()
        raise Unavailable("Bluetooth is not answering (is bluetoothd running?)")
    return proc.returncode, out.decode(errors="replace")


async def device(mac, name):
    _, info = await bt("info", mac)
    if not re.search(r"Paired:\s+yes", info):
        return None
    mi = re.search(r"Icon:\s+(\S+)", info)
    mb = re.search(r"Battery Percentage:\s+\S+\s+\((\d+)\)", info)
    return {
        "mac": mac, "name": name,
        "connected": bool(re.search(r"Connected:\s+yes", info)),
        "trusted": bool(re.search(r"Trusted:\s+yes", info)),
        "icon": mi.group(1) if mi else "bluetooth",
        "battery": int(mb.group(1)) if mb else None,
    }


async def action(*args, failed):
    try:
        rc, out = await bt(*args, timeout=30)
    except Unavailable as e:
        return str(e)
    except Exception as e:
        decky.logger.exception("bluetoothctl %s", args)
        return f"{failed}: {e}"
    if rc != 0 or "Failed" in out:
        return out.strip() or failed
    return ""


class Plugin:
    async def status(self):
        try:
            rc, show = await bt("show")
            if rc != 0:
                return {"error": "No Bluetooth adapter found."}
            m = re.search(r"Powered:\s+(\w+)", show)
            powered = bool(m and m.group(1).lower() == "yes")

            # "devices Paired" (BlueZ 5.65+) skips the scanned neighbours; the
            # Paired check in device() still filters on older BlueZ.
            rc, devs_out = await bt("devices", "Paired")
            if rc != 0:
                _, devs_out = await bt("devices")
            found = [m.groups() for m in
                     (re.match(r"Device\s+([0-9A-Fa-f:]+)\s+(.+)", l) for l in devs_out.splitlines())
                     if m]
            infos = await asyncio.gather(*(device(mac, name.strip()) for mac, name in found))
            return {"powered": powered, "devices": [d for d in infos if d]}
        except Unavailable as e:
            return {"error": str(e)}
        except Exception as e:
            decky.logger.exception("status")
            return {"error": f"Bluetooth status failed: {e}"}

    async def connect(self, mac: str):
        return await action("connect", mac, failed="connect failed")

    async def disconnect(self, mac: str):
        return await action("disconnect", mac, failed="disconnect failed")

    async def power(self, on: bool):
        return await action("power", "on" if on else "off", failed="power toggle failed")

    async def _main(self):
        decky.logger.info("Bluetooth loaded")

    async def _unload(self):
        pass
