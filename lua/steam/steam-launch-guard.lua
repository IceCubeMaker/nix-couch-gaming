-- steam-launch-guard.lua — makes "click Steam, nothing happens" fix itself.
-- Called from the Steam wrapper (extraPreBwrapCmds in
-- modules/console/console.nix) on every `steam` launch, before
-- the launch itself; it must return quickly and never block it.
--
-- WHY THIS EXISTS. Steam is single-instance: a second `steam` only forwards
-- its command line to the running client. If that client has lost its UI,
-- every launch goes to it and nothing appears. Seen 2026-11-02: with
-- "StartupMode" "7" (start in Big Picture, left over from the old
-- -bigpicture setup) in ~/.steam/registry.vdf, a relaunch flipped the desktop
-- UI into Big Picture. When that window was closed from the compositor, the
-- client stayed alive with no window. Every later launch logged
-- "CreateMainWindow: ensure gamepadui window exists" and nothing more.
--
-- WHAT IT DOES.
--   * Steam not running: drop StartupMode 7 from registry.vdf, so the client
--     starts on the desktop UI, and turn GPUAccelWebViewsV3 back on: with it
--     off, steamwebhelper runs --disable-gpu and draws Big Picture on the
--     CPU (~1.5 cores busy, visibly laggy). Chromium falls back to software
--     by itself if the GPU process keeps crashing, so forcing it is safe. Only safe while Steam is down, because the
--     client rewrites that file on exit.
--   * Steam running with no window and no game: let the launch go through,
--     then check again from a detached watcher. If there is still no Steam
--     window and no game, shut the client down and launch again with the
--     same arguments. A running game (a reaper process) always means hands
--     off, so this never kills a game.
-- Window check is mango's `mmsg`. Outside mango it does nothing.

local HOME = os.getenv("HOME") or ""
local REGISTRY = HOME .. "/.steam/registry.vdf"
local PIDFILE = HOME .. "/.steam/steam.pid"
local WAIT_FOR_WINDOW = 15 -- seconds a forwarded launch gets to show a window

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function sh(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  local out = p:read("a")
  local ok = p:close()
  return out, ok
end

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

local function steam_pid()
  local pid = (read(PIDFILE) or ""):match("%d+")
  if not pid then return nil end
  local cmdline = read("/proc/" .. pid .. "/cmdline") or ""
  if cmdline:find("ubuntu12_32/steam", 1, true) then return pid end
  return nil
end

-- nil = can't tell (not on mango): the caller does nothing then.
local function has_steam_window()
  local out, ok = sh("mmsg get all-clients")
  if not ok or not out:find('"clients"', 1, true) then return nil end
  -- Steam's own windows are app_id "steam"; games are steam_app_<id>.
  return out:find('"appid":"steam"', 1, true) ~= nil
end

local function game_running()
  local _, ok = sh("pgrep -u \"$(id -u)\" -f '[r]eaper SteamLaunch'")
  return ok
end

-- A client younger than this may just not have drawn its window yet (login,
-- self-update), so it is never treated as stuck.
local MIN_AGE = 60

local function stuck(pid)
  local age = tonumber((sh("ps -o etimes= -p " .. pid))) or 0
  return age >= MIN_AGE and has_steam_window() == false and not game_running()
end

local function fix_registry()
  local s = read(REGISTRY)
  if not s then return end
  local fixed, n = s:gsub('\n[ \t]*"StartupMode"[ \t]*"7"[^\n]*', "")
  local m
  fixed, m = fixed:gsub('("GPUAccelWebViewsV3"[ \t]*)"0"', '%1"1"')
  if n + m == 0 then return end
  local f = io.open(REGISTRY, "w")
  if f then f:write(fixed); f:close() end
end

local function watch(wrapper, args)
  os.execute("sleep " .. WAIT_FOR_WINDOW)
  local pid = steam_pid()
  if not pid or not stuck(pid) then return end
  io.stderr:write("steam-launch-guard: Steam has no window, restarting it\n")
  os.execute("STEAM_LAUNCH_GUARD=1 " .. quote(wrapper) .. " -shutdown >/dev/null 2>&1 &")
  for _ = 1, 30 do
    os.execute("sleep 1")
    if not steam_pid() then break end
  end
  if steam_pid() then os.execute("kill -9 " .. pid) ; os.execute("sleep 2") end
  fix_registry()
  local q = {}
  for _, a in ipairs(args) do q[#q + 1] = quote(a) end
  os.execute("STEAM_LAUNCH_GUARD=1 setsid -f " .. quote(wrapper) .. " "
    .. table.concat(q, " ") .. " >/dev/null 2>&1")
end

-- argv: [--watch] <steam wrapper path> [steam args...]
local mode = arg[1] == "--watch" and table.remove(arg, 1)
local wrapper = table.remove(arg, 1)
if not wrapper then os.exit(0) end

if mode then
  watch(wrapper, arg)
else
  local pid = steam_pid()
  if not pid then
    fix_registry()
  elseif os.getenv("STEAM_LAUNCH_GUARD") == nil and stuck(pid) then
    local q = { "setsid", "-f", quote(arg[-1]), quote(arg[0]), "--watch", quote(wrapper) }
    for _, a in ipairs(arg) do q[#q + 1] = quote(a) end
    os.execute(table.concat(q, " ") .. " >/dev/null 2>&1")
  end
end
