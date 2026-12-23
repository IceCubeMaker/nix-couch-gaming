"""Bluetooth backend: list paired devices and connect/disconnect them.

Uses bluetoothctl (BlueZ) via subprocess. All commands run as the user
who owns the session, so bluetoothctl can reach the user-session DBus.
"""
import asyncio
import re

import decky


async def bt(*args):
    proc = await asyncio.create_subprocess_exec(
        "bluetoothctl", *args,
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL,
        env={"HOME": decky.DECKY_USER_HOME,
             "PATH": "/run/current-system/sw/bin"},
    )
    out, _ = await proc.communicate()
    return proc.returncode, out.decode()


class Plugin:
    async def status(self):
        rc, show = await bt("show")
        if rc != 0:
            return {"error": "No Bluetooth adapter found."}
        m = re.search(r"Powered:\s+(\w+)", show)
        powered = m and m.group(1).lower() == "yes"

        _, devs_out = await bt("devices")
        devices = []
        for line in devs_out.splitlines():
            m = re.match(r"Device\s+([0-9A-Fa-f:]+)\s+(.+)", line)
            if not m:
                continue
            mac, name = m.group(1), m.group(2).strip()
            _, info = await bt("info", mac)
            connected = bool(re.search(r"Connected:\s+yes", info))
            paired = bool(re.search(r"Paired:\s+yes", info))
            trusted = bool(re.search(r"Trusted:\s+yes", info))
            mi = re.search(r"Icon:\s+(\S+)", info)
            icon = mi.group(1) if mi else "bluetooth"
            mb = re.search(r"Battery Percentage:\s+\S+\s+\((\d+)\)", info)
            battery = int(mb.group(1)) if mb else None
            if paired:
                devices.append({
                    "mac": mac, "name": name,
                    "connected": connected, "trusted": trusted, "icon": icon,
                    "battery": battery,
                })
        return {"powered": powered, "devices": devices}

    async def connect(self, mac: str):
        rc, out = await bt("connect", mac)
        if rc != 0 or "Failed" in out:
            return out.strip() or "connect failed"
        return ""

    async def disconnect(self, mac: str):
        rc, out = await bt("disconnect", mac)
        if rc != 0 or "Failed" in out:
            return out.strip() or "disconnect failed"
        return ""

    async def power(self, on: bool):
        rc, out = await bt("power", "on" if on else "off")
        if rc != 0 or "Failed" in out:
            return out.strip() or "power toggle failed"
        return ""

    async def _main(self):
        decky.logger.info("Bluetooth loaded")

    async def _unload(self):
        pass
