-- bigpicture-tui-launch.lua — launch dispatch for the Big Picture TUI.
--
-- The terminal equivalent of the QML AppShelf launch branches: pick the same
-- client for a game and detach it, so the TUI can stay (or be re-entered) while
-- the game runs. The QML shell additionally drove bigpicture-track.lua to
-- fullscreen the new window and resume the grid on close; a TUI has no grid to
-- resume, so this deliberately just spawns the client.

local M = {}

-- gamepad-nav.py (gaming.controllers.mouse/nav — see
-- modules/controllers/controllers.nix) drives the desktop/TUIs from a pad and goes
-- silent while this file exists, so the same pad can control an actual game
-- without the virtual mouse/keyboard fighting it. The archived QML shell kept
-- this current by publishing it from bigpicture-track.lua on every launch;
-- this terminal port has no equivalent watcher, so nothing has been touching
-- it here — only the ROM/emulator path below is wired up, since
-- bigpicture-retroarch execs the real emulator as its own process (waiting
-- on it really does mean the game ended). Steam/GOG/itch only signal an
-- already-running client over a URI and return almost immediately, so there
-- is no single process here whose lifetime matches the actual game's — left
-- as a known gap.
local GAME_MARKER = "/tmp/bigpicture-game-active"

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function on_path(bin)
  local h = io.popen("command -v " .. bin .. " 2>/dev/null")
  if not h then return false end
  local line = h:read("*l")
  h:close()
  return line ~= nil and line ~= ""
end

M.has_bigpicture = on_path("bigpicture-retroarch")

-- The command that would be run for a game, without running it. Used for the
-- detail card so the user can see what `l` will do.
function M.command_for(game)
  if not game then return nil end
  if game.kind == "rom" then
    local emu = os.getenv("BIGPICTURE_RETROARCH") or "bigpicture-retroarch"
    return ("%s %s %s"):format(emu, shell_quote(game.system or ""), shell_quote(game.path or ""))
  elseif game.kind == "steam" then
    return ("steam %s"):format(shell_quote("steam://rungameid/" .. tostring(game.appid)))
  elseif game.kind == "gog" then
    return ("xdg-open %s"):format(shell_quote(
      "heroic://launch?appName=" .. tostring(game.gogAppName or "") .. "&runner=gog"))
  elseif game.kind == "itch" then
    return "itch"
  elseif game.kind == "desktop" then
    -- Already a shell-ready command line — see clean_exec() in
    -- bigpicture-tui-data.lua, which stripped the .desktop file's %-field
    -- codes before this ever got here.
    return game.exec
  end
  return nil
end

-- Spawn the command and return ok, message. Detached: the TUI keeps the
-- terminal, the client gets the display.
function M.launch(game)
  if game.kind == "rom" and not M.has_bigpicture then
    return false, "bigpicture-retroarch is not installed (enable gaming.bigpicture.parts.library and the backend)"
  end
  local cmd = M.command_for(game)
  if not cmd then return false, "no launcher for " .. tostring(game.kind) end
  if game.kind == "rom" then
    -- Touch the marker for exactly the emulator's run, then clear it —
    -- even if it crashes, since rm runs unconditionally after it exits.
    -- NOTE: launching a second ROM while one is already running clears the
    -- marker as soon as whichever one exits first, silencing gamepad-nav
    -- for the wrong reason while the other is still up. Rare from a
    -- one-game-at-a-time TV frontend; not guarded against here.
    os.execute(("(touch %s; %s; rm -f %s) >/dev/null 2>&1 &"):format(
      shell_quote(GAME_MARKER), cmd, shell_quote(GAME_MARKER)))
  else
    os.execute(cmd .. " >/dev/null 2>&1 &")
  end
  return true, "launched " .. (game.name or game.id)
end

function M.open_url(url)
  if not url or url == "" then return false, "nothing to open" end
  os.execute(("xdg-open %s >/dev/null 2>&1 &"):format(shell_quote(url)))
  return true, "opened in browser"
end

function M.install(game)
  if game.kind ~= "steam" or not game.appid then
    return false, "install is only handled for uninstalled Steam games"
  end
  if not game.uninstalled then
    return false, game.name .. " is already installed — press l to launch"
  end
  os.execute(("steam %s >/dev/null 2>&1 &"):format(shell_quote("steam://install/" .. game.appid)))
  return true, "install started for " .. game.name
end

return M
