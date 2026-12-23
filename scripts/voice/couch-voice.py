#!/usr/bin/env python3
"""couch-voice: Matrix voice chat from the couch, through a hidden Element.

    couch-voice status        rooms, who is in each room's call, and our own call (JSON)
    couch-voice join ROOM_ID  join that room's call: voice only, no lobby
    couch-voice leave         leave the call
    couch-voice mute | unmute the microphone in the call
    couch-voice login         log in: {"user": "@me:server", "password": "..."} on stdin
    couch-voice show | hide [--wait]   the Element window
    couch-voice shown         whether the Element window is on screen (JSON true/false)

Element Desktop runs in the background (gaming/modules/voice/voice-chat.nix) with
Chromium's debugging port on 127.0.0.1; this talks to its page over that
port. Rooms and calls come from Element's own Matrix client
(window.mxMatrixClientPeg), joining goes through its dispatcher
(window.mxDispatcher), and mute/leave press Element Call's own buttons, so
the others see the same mute icon as from any Element.
"""
import asyncio
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import websockets

PORT = int(os.environ.get("COUCH_VOICE_PORT", "9231"))
ELEMENT = os.environ.get("COUCH_VOICE_ELEMENT", "element-desktop")

# The Element Call widget is a same-origin iframe; its buttons carry test ids.
# (Inside each script's function: a page-level const fails the second time.)
CALL_FRAME = """
  const callDoc = () => {
  const f = [...document.querySelectorAll("iframe")].find((f) => (f.src || "").includes("element-call"));
  try { return f && f.contentDocument; } catch (e) { return null; }
};
"""

# Rooms the panel leaves out (COUCH_VOICE_HIDE_ROOMS) or the only rooms it
# lists (COUCH_VOICE_ONLY_ROOMS, empty: all): JSON lists of room names or ids.
HIDE_ROOMS = json.dumps([str(r) for r in json.loads(os.environ.get("COUCH_VOICE_HIDE_ROOMS") or "[]")])
ONLY_ROOMS = json.dumps([str(r) for r in json.loads(os.environ.get("COUCH_VOICE_ONLY_ROOMS") or "[]")])

STATUS = """
((hide, only) => {""" + CALL_FRAME + """
  const c = window.mxMatrixClientPeg && window.mxMatrixClientPeg.get();
  if (!c) return { loggedIn: false };
  if (!c.isInitialSyncComplete()) return { loggedIn: true, ready: false };
  const me = c.getUserId(), device = c.getDeviceId();
  const listed = (r) => !hide.includes(r.name) && !hide.includes(r.roomId)
    && (only.length === 0 || only.includes(r.name) || only.includes(r.roomId));
  let call = null;
  const rooms = c.getVisibleRooms()
    .filter((r) => r.getMyMembership() === "join")
    .map((r) => {
      const ms = c.matrixRTC.getRoomSession(r).memberships;
      // Our own call counts in any room, listed or not.
      if (ms.some((m) => m.sender === me && m.deviceId === device)) call = { room: r.roomId, name: r.name };
      if (!listed(r)) return null;
      const people = [...new Set(ms.map((m) => m.sender))].map((u) => (r.getMember(u) || {}).name || u);
      return { id: r.roomId, name: r.name, people, last: r.getLastActiveTimestamp() };
    })
    .filter((r) => r)
    .sort((a, b) => (b.people.length > 0) - (a.people.length > 0) || b.last - a.last)
    .slice(0, 20);
  const mic = callDoc() && callDoc().querySelector('[data-testid="incall_mute"]');
  if (call) call.muted = mic ? mic.getAttribute("aria-checked") !== "true" : null;
  return { loggedIn: true, ready: true, user: me, rooms, call };
})(""" + HIDE_ROOMS + ", " + ONLY_ROOMS + """)
"""

JOIN = """
((room) => {
  window.mxDispatcher.dispatch({
    action: "view_room", room_id: room, view_call: true, voiceOnly: true, skipLobby: true,
    metricsTrigger: undefined,
  });
  return true;
})(%s)
"""

# Click a call button; for mute/unmute only when the mic isn't already so.
PRESS = """
((id, wantMicOn) => {""" + CALL_FRAME + """
  const b = callDoc() && callDoc().querySelector(`[data-testid="${id}"]`);
  if (!b) return "not in a call";
  if (wantMicOn !== null && (b.getAttribute("aria-checked") === "true") === wantMicOn) return "";
  b.click();
  return "";
})(%s, %s)
"""


def page_url():
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json", timeout=3) as r:
            targets = json.load(r)
    except OSError:
        sys.exit("couch-voice: Element is not running (no debugging port %d)" % PORT)
    for t in targets:
        if t.get("type") == "page" and t.get("url", "").startswith("vector://vector/webapp"):
            return t["webSocketDebuggerUrl"]
    sys.exit("couch-voice: Element has no app page open")


async def evaluate(expr):
    async with websockets.connect(page_url(), max_size=None) as ws:
        await ws.send(json.dumps({
            "id": 1,
            "method": "Runtime.evaluate",
            "params": {"expression": expr, "returnByValue": True, "awaitPromise": True},
        }))
        while True:
            msg = json.loads(await ws.recv())
            if msg.get("id") == 1:
                res = msg.get("result", {})
                if "exceptionDetails" in res:
                    sys.exit("couch-voice: " + res["exceptionDetails"].get("text", "script error"))
                return res.get("result", {}).get("value")


def run(expr):
    return asyncio.run(evaluate(expr))


def press(test_id, want_mic_on=None):
    err = run(PRESS % (json.dumps(test_id), json.dumps(want_mic_on)))
    if err:
        sys.exit("couch-voice: " + err)


def http_json(url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        try:
            msg = json.load(e).get("error", "")
        except ValueError:
            msg = ""
        sys.exit(f"couch-voice: {msg or e}")
    except OSError as e:
        sys.exit(f"couch-voice: cannot reach {urllib.parse.urlsplit(url).netloc}: {e}")


def homeserver(user_id):
    """The client API base URL for @name:server (.well-known, else https://server)."""
    server = user_id.split(":", 1)[1]
    try:
        with urllib.request.urlopen(f"https://{server}/.well-known/matrix/client", timeout=10) as r:
            return json.load(r)["m.homeserver"]["base_url"].rstrip("/")
    except (OSError, ValueError, KeyError):
        return f"https://{server}"


def login():
    """Log in with a password and hand the new session to the running Element.

    Element's own login screen would need a mouse; this gets the same
    result (a new device of the account) from the Voice Chat panel.
    """
    creds = json.load(sys.stdin)
    user = creds["user"].strip()
    if not user.startswith("@") or ":" not in user:
        sys.exit("couch-voice: give the full Matrix ID, like @name:example.org")
    hs = homeserver(user)
    res = http_json(f"{hs}/_matrix/client/v3/login", {
        "type": "m.login.password",
        "identifier": {"type": "m.id.user", "user": user},
        "password": creds["password"],
        "initial_device_display_name": "Couch voice chat",
    })
    run("window.mxLoginWithAccessToken(%s, %s).then(() => true)"
        % (json.dumps(res.get("well_known", {}).get("m.homeserver", {}).get("base_url", hs)),
           json.dumps(res["access_token"])))


def element_windows():
    out = subprocess.run(["xdotool", "search", "--class", "^element-desktop$"], capture_output=True, text=True)
    return out.stdout.split()


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "status"
    if cmd == "status":
        print(json.dumps(run(STATUS), indent=2))
    elif cmd == "join" and len(argv) == 3:
        status = run(STATUS)
        if status.get("call") and status["call"]["room"] != argv[2]:
            press("incall_leave")
        run(JOIN % json.dumps(argv[2]))
    elif cmd == "leave":
        press("incall_leave")
    elif cmd in ("mute", "unmute"):
        press("incall_mute", cmd == "unmute")
    elif cmd == "login":
        login()
    elif cmd == "shown":
        # Hidden (--hidden) and minimized windows are unmapped: not "visible".
        out = subprocess.run(["xdotool", "search", "--onlyvisible", "--class", "^element-desktop$"],
                             capture_output=True, text=True)
        print(json.dumps(bool(out.stdout.split())))
    elif cmd == "show":
        # A second start makes the running Element show and focus its window.
        subprocess.Popen([ELEMENT], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    elif cmd == "hide":
        # --wait: at start; under an X11 WM Element's own --hidden does not
        # always keep the window from showing.
        wait = 60 if "--wait" in argv else 0
        while not element_windows() and wait > 0:
            time.sleep(1)
            wait -= 1
        for w in element_windows():
            subprocess.run(["xdotool", "windowminimize", w], check=False)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
