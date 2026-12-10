-- steam-window-guard.lua — shows Steam windows that mango never picked up,
-- and keeps Steam and its games fullscreen.
-- Runs as a user service (modules/console/steam-window-guard.nix).
--
-- WHY THIS EXISTS. Seen 2026-11-02 on mango 0.18: when Steam switches into
-- Big Picture (Guide button, or start-in-Big-Picture), its X11 window is
-- mapped and "IsViewable" with _NET_WM_STATE_FULLSCREEN already set. mango
-- never creates a client for it, so `mmsg get all-clients` has no Steam
-- window and nothing appears on screen. Steam itself thinks the UI is up and
-- forwards every new `steam` launch to it: "Steam won't open". Unmapping and
-- mapping the window again makes mango manage it at once (tested by hand).
--
-- HOW. Every POLL seconds, list Xwayland toplevels with WM_CLASS class
-- "steam" that are viewable and big enough to be a real window (Steam keeps
-- tiny 10x10/64x24 helper windows around). If one has no mango client with
-- the same title on two polls in a row, remap it. Two polls, so a window
-- that is only just mapping is never touched.
--
-- FULLSCREEN (2026-11-03). Steam and everything it launches should always be
-- fullscreen. The window_rules in mango/local.conf alone don't do it: mango
-- applies rules once, when the client appears, and Steam sets its title after
-- that and switches into Big Picture by retitling a window it already has.
-- So every poll, any mango client that is Steam's main window (library or Big
-- Picture), a `steam_app_*` window, or a process under Steam's game reaper
-- (`reaper SteamLaunch`; covers native games and odd app_ids) and isn't
-- fullscreen gets `togglefullscreen`. Steam's other windows (Friends List,
-- settings, Remote Play popups) keep the floating rule. Un-fullscreening one
-- by hand lasts until the next poll; that's what "always" means here.
--
-- FOCUS (2026-11-03). A game started from Big Picture often opened behind it
-- without focus, so the pad drove Big Picture and only a keyboard could get to
-- the game. Each game window (same test as above, minus Steam's own) gets
-- `focusid` once, the first poll it is seen; after that, focus is yours.
-- Windows already open when the guard starts are never touched.
--
-- SCREEN (2026-11-04). With STEAM_SCREEN set to an EDID model (wlr-randr's
-- "Model:" line; set in machine/local.nix, the TV there), Big Picture and
-- games are moved onto that screen while it is connected, so they draw at its
-- own resolution instead of being a scaled copy of another screen. Big Picture
-- is checked every poll (Steam turns the library window into it by retitling,
-- after any window rule has been applied); a game only the first time it is
-- seen, so dragging it elsewhere sticks. A moved window also gets focus.
--
-- INSTALL SCRIPTS (2026-11-05). Before a first launch Steam runs the game's
-- install script under Proton (`reaper SteamLaunch ... Install=1`) and waits
-- for it. Cyberpunk 2077's (REDlauncher MSI) opened a Wine window that mango
-- never managed, same bug as Big Picture, so "Launching..." hung forever. So
-- Wine windows (WM_CLASS "*.exe") are remapped like Steam's own, except
-- Proton's xalia.exe overlay. Install-script windows get focus but are not
-- forced fullscreen; only real game processes are.

local POLL = 2
local MIN_SIZE = 200
local MIN_WINE_W, MIN_WINE_H = 100, 50 -- installer dialogs can be small
local XWININFO = os.getenv("XWININFO") or "xwininfo"
local XDOTOOL = os.getenv("XDOTOOL") or "xdotool"
local MMSG = os.getenv("MMSG") or "mmsg"
local WLR_RANDR = os.getenv("WLR_RANDR") or "wlr-randr"
-- The service inherits DISPLAY from the user manager; do not hardcode :0.
local XENV = os.getenv("DISPLAY") and ("DISPLAY=" .. os.getenv("DISPLAY") .. " ") or ""
local SCREEN = os.getenv("STEAM_SCREEN") or ""
local RUN_DIR = os.getenv("XDG_RUNTIME_DIR") or ""

local function sh(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  local out = p:read("a")
  p:close()
  return out
end

-- This service can start before mango does: find the newest mango socket.
local function mango_env()
  local sock = sh("ls -t " .. RUN_DIR .. "/mango-*.sock"):match("[^\n]+")
  return sock and ("MANGO_INSTANCE_SIGNATURE='" .. sock .. "' ") or ""
end

-- nil when mango can't be reached; else { titles = set, clients = list }.
local function mango_clients()
  local out = sh(mango_env() .. MMSG .. " get all-clients")
  if not out:find('"clients"', 1, true) then return nil end
  local titles, clients = {}, {}
  for obj in out:gmatch("{[^{}]*}") do
    local title = obj:match('"title":"(.-)","appid"')
    if title then
      titles[title] = true
      clients[#clients + 1] = {
        id = obj:match('"id":(%d+)'),
        pid = obj:match('"pid":(%d+)'),
        title = title,
        appid = obj:match('"appid":"(.-)"') or "",
        monitor = obj:match('"monitor":"(.-)"'),
        fullscreen = obj:find('"is_fullscreen":true', 1, true) ~= nil,
        geom = table.concat({ obj:match('"x":(%-?%d+),"y":(%-?%d+),"width":(%d+),"height":(%d+)') }, ","),
      }
    end
  end
  return { titles = titles, clients = clients }
end

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- "game" or "install" when pid is (a descendant of) Steam's game launcher,
-- `reaper SteamLaunch` (with Install=1 for an install script), else false.
local function launched_by_steam(pid)
  for _ = 1, 64 do
    if not pid or pid == "0" or pid == "1" then return false end
    local cmd = (read("/proc/" .. pid .. "/cmdline") or ""):gsub("%z", " ")
    if cmd:find("/reaper SteamLaunch", 1, true) then
      return cmd:find(" Install=1 ", 1, true) and "install" or "game"
    end
    local stat = read("/proc/" .. pid .. "/stat") or ""
    pid = stat:match("^%d+ %b() %S (%d+)")
  end
  return false
end

local function wants_fullscreen(c)
  if c.appid == "steam" then
    return c.title == "Steam" or c.title == "Steam Big Picture Mode"
  end
  return c.appid:match("^steam_app_") ~= nil or launched_by_steam(c.pid) == "game"
end

local function enforce_fullscreen(clients)
  for _, c in ipairs(clients) do
    if c.id and not c.fullscreen and wants_fullscreen(c) then
      io.stderr:write(("steam-window-guard: fullscreen %s %s %q\n"):format(c.id, c.appid, c.title))
      os.execute(mango_env() .. MMSG .. " dispatch togglefullscreen client," .. c.id .. " >/dev/null")
    end
  end
end

-- { [monitor name] = "x,y,w,h" } from mmsg, or {} when mango can't be reached.
local function monitor_boxes()
  local boxes = {}
  for obj in sh(mango_env() .. MMSG .. " get all-monitors"):gmatch('"name":"[^"]*","active".-"height":%d+') do
    local name = obj:match('"name":"(.-)"')
    local box = { obj:match('"x":(%-?%d+),"y":(%-?%d+),"width":(%d+),"height":(%d+)') }
    if name and #box == 4 then boxes[name] = table.concat(box, ",") end
  end
  return boxes
end

-- Fullscreen in name only: the client says is_fullscreen but still has its
-- floating box (seen 2026-11-05: Big Picture at 4,38 = gap + top bar, so the
-- wallpaper showed along two edges). Turning fullscreen off and on again lays
-- it out properly. Two polls in a row, so a window mid-transition is left alone.
local misfit = {}
local function fix_misfit_fullscreen(clients)
  local boxes, next_misfit = monitor_boxes(), {}
  for _, c in ipairs(clients) do
    local box = c.monitor and boxes[c.monitor]
    if c.id and c.fullscreen and box and c.geom ~= box and wants_fullscreen(c) then
      if misfit[c.id] then
        io.stderr:write(("steam-window-guard: refit %s %q (%s, screen %s)\n"):format(c.id, c.title, c.geom, box))
        local cmd = mango_env() .. MMSG .. " dispatch togglefullscreen client," .. c.id .. " >/dev/null"
        os.execute(cmd .. " && sleep 0.3 && " .. cmd)
      else
        next_misfit[c.id] = true
      end
    end
  end
  misfit = next_misfit
end

local function steam_x_windows()
  local wins = {}
  local tree = sh(XENV .. XWININFO .. " -root -tree")
  for id, title, class, w, h in tree:gmatch('(0x%x+) "([^"\n]*)": %("[^"]*" "([^"]*)"%)%s+(%d+)x(%d+)') do
    w, h = tonumber(w), tonumber(h)
    local wine = class:lower():match("%.exe$") and class:lower() ~= "xalia.exe"
    if (class == "steam" and w >= MIN_SIZE and h >= MIN_SIZE)
      or (wine and w >= MIN_WINE_W and h >= MIN_WINE_H) then
      local info = sh(XENV .. XWININFO .. " -id " .. id)
      if info:find("IsViewable", 1, true) then wins[#wins + 1] = { id = id, title = title } end
    end
  end
  return wins
end

-- A game or an install-script window: focused when it appears, moved to STEAM_SCREEN.
local function is_game(c)
  return c.appid ~= "steam" and (wants_fullscreen(c) or launched_by_steam(c.pid) == "install")
end

local seen = nil -- client ids already handled; nil until the first poll
local function focus_new_games(clients)
  local first = seen == nil
  seen = seen or {}
  for _, c in ipairs(clients) do
    if c.id and not seen[c.id] then
      seen[c.id] = true
      if not first and is_game(c) then
        io.stderr:write(("steam-window-guard: focus %s %s %q\n"):format(c.id, c.appid, c.title))
        os.execute(mango_env() .. MMSG .. " dispatch focusid client," .. c.id .. " >/dev/null")
      end
    end
  end
end

-- FOCUS BIG PICTURE WHEN IDLE (2026-11-27, fixed 2026-11-28). When a game
-- closes, X sometimes leaves focus on wlroots' invisible helper instead of
-- handing it back to Big Picture, so the TV goes dark while Steam is still
-- running. Ask mango who it is focusing: its client ids are decimal mango ids,
-- while _NET_ACTIVE_WINDOW is an X window id (hex). Comparing the two never
-- matched, so Big Picture was refocused over kitty, Heroic and other apps.
-- No numeric focused client means nothing managed has focus: put Big Picture
-- back on top. A deliberately focused app is a managed client: leave it alone.
local function focus_big_picture_when_idle(clients)
  for _, c in ipairs(clients) do
    if c.id and is_game(c) then return end
  end
  local bp
  for _, c in ipairs(clients) do
    if c.id and c.appid == "steam" and c.title == "Steam Big Picture Mode" then
      bp = c
      break
    end
  end
  if not bp then return end
  local focused = sh(mango_env() .. MMSG .. " get focusing-client"):match('"id":(%d+)')
  if focused then return end
  io.stderr:write(("steam-window-guard: focus idle %s %q\n"):format(bp.id, bp.title))
  os.execute(mango_env() .. MMSG .. " dispatch focusid client," .. bp.id .. " >/dev/null")
end

-- Connector of the enabled output whose model contains SCREEN, or nil.
local function screen_output()
  if SCREEN == "" then return nil end
  local name, model, enabled
  local function hit() return name and enabled and model and model:find(SCREEN, 1, true) and name end
  for line in sh("WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0} " .. WLR_RANDR):gmatch("[^\n]+") do
    local n = line:match("^(%S+)")
    if n then
      if hit() then return name end
      name, model, enabled = n, nil, false
    else
      model = model or line:match("^%s+Model:%s*(.-)%s*$")
      if line:match("^%s+Enabled:%s*yes") then enabled = true end
    end
  end
  return hit() or nil
end

local placed = nil -- game client ids already placed; nil until the first poll
local function move_to_screen(clients)
  local out = screen_output()
  local first = placed == nil
  placed = placed or {}
  for _, c in ipairs(clients) do
    if c.id then
      local bp = c.appid == "steam" and c.title == "Steam Big Picture Mode"
      local game = is_game(c) and not placed[c.id]
      if is_game(c) then placed[c.id] = true end
      if out and c.monitor and c.monitor ~= out and (bp or (game and not first)) then
        io.stderr:write(("steam-window-guard: move %s %s %q to %s\n"):format(c.id, c.appid, c.title, out))
        os.execute(mango_env() .. MMSG .. " dispatch tagmon," .. out .. " client," .. c.id .. " >/dev/null")
        os.execute(mango_env() .. MMSG .. " dispatch focusid client," .. c.id .. " >/dev/null")
      end
    end
  end
end

local suspect = {}
while true do
  local mango = mango_clients()
  local titles = mango and mango.titles
  local next_suspect = {}
  if mango then
    enforce_fullscreen(mango.clients)
    fix_misfit_fullscreen(mango.clients)
    focus_new_games(mango.clients)
    focus_big_picture_when_idle(mango.clients)
    move_to_screen(mango.clients)
  end
  if titles then
    for _, w in ipairs(steam_x_windows()) do
      if not titles[w.title] then
        if suspect[w.id] then
          io.stderr:write(("steam-window-guard: remapping %s %q\n"):format(w.id, w.title))
          os.execute(XENV .. XDOTOOL .. " windowunmap " .. w.id
            .. " && sleep 0.5 && " .. XENV .. XDOTOOL .. " windowmap " .. w.id)
        else
          next_suspect[w.id] = true
        end
      end
    end
  end
  suspect = next_suspect
  os.execute("sleep " .. POLL)
end
