-- bigpicture-tui.lua — the Big Picture TUI (entry point).
--
-- The terminal replacement for the archived Quickshell/QML shell. Same idea in
-- practice: one place to browse and launch the console-style game library, plus
-- the optional media sections (music, news, YouTube, netplay, captures) that
-- the Nix side turned on. It reads the JSON caches the bigpicture scrapers
-- already keep warm, so it does not reimplement any data collection.
--
--   bigpicture-tui
--
-- Keys: j/k move · arrows move · Tab / [ / ] switch section · 1-9 jump section
--       l launch game · i install (Steam) · f cycle filter · Enter detail/open
--       r refresh from caches (and scrapers, if enabled) · q quit
--       p power menu · o toggle on-screen keyboard · b pair a controller
--       w Wi-Fi picker -- each a no-op with a message if its program isn't
--       installed. All four, plus this file's own navigation keys, are also
--       reachable from the couch via a held controller chord (see
--       gaming.controllers.chords and scripts/controllers/gamepad-nav.py).

local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "."
local term = dofile(SELF_DIR .. "/pokemon-tui-term.lua")
local data_mod = dofile(SELF_DIR .. "/bigpicture-tui-data.lua")
local render = dofile(SELF_DIR .. "/bigpicture-tui-render.lua")
local launch = dofile(SELF_DIR .. "/bigpicture-tui-launch.lua")

local data = {
  sections = data_mod.sections,
  parts = data_mod.parts,
  filter = "all",
  games = {},
  metadata = {},
  filter_games = data_mod.filter_games,
  netplay_lobbies = data_mod.netplay_lobbies,
  launcher = launch,
}

local st = {
  section = data.sections[1] or "games",
  sel = {},
  top = {},
  detail = false,
  message = "",
  message_bad = false,
}

local function set_message(text, bad)
  st.message = (text or ""):gsub("%s+$", "")
  st.message_bad = bad and true or false
end

-- Couch-friendly extras (power menu, controller pairing, the Wi-Fi picker):
-- each is a separate, independently-optional program, so this just probes
-- PATH rather than assuming it's installed -- same tolerant pattern reload()
-- already uses for the scrapers. Takes over the terminal (this TUI's own
-- raw-mode screen is exactly what the launched program needs).
local function run_external(cmd)
  local prog = cmd:match("^(%S+)")
  if os.execute("command -v " .. prog .. " >/dev/null 2>&1") ~= true then
    set_message(prog .. " not installed", true)
    return
  end
  term.shutdown()
  os.execute(cmd)
  term.init()
  set_message("")
end

-- The on-screen keyboard toggles itself in the background (a Wayland layer,
-- not a terminal program), so this never touches the terminal.
local function run_background(cmd)
  local prog = cmd:match("^(%S+)")
  if os.execute("command -v " .. prog .. " >/dev/null 2>&1") ~= true then
    set_message(prog .. " not installed", true)
    return
  end
  os.execute(cmd)
  set_message("")
end

local function reload(run_scrapers)
  if run_scrapers then
    local ran = data_mod.refresh()
    if #ran > 0 then
      set_message("refreshed: " .. table.concat(ran, ", "))
    else
      set_message("no scrapers on PATH; showing cached data", true)
    end
  end
  data.games = data_mod.load_games()
  data.metadata = data_mod.game_metadata()
  for _, s in ipairs(data.sections) do
    if s == "music" then
      data.music = data_mod.load_music()
    elseif s == "news" then
      data.news = data_mod.load_news()
    elseif s == "youtube" then
      data.youtube = data_mod.load_youtube()
    elseif s == "netplay" then
      data.netplay = data_mod.load_netplay()
    elseif s == "captures" then
      data.captures = data_mod.load_captures()
    end
  end
end

-- The list the current section's cursor indexes, mirroring the renderer's
-- row builders (same order, same filter).
local function current_list()
  local s = st.section
  if s == "games" then
    return data_mod.filter_games(data.games, data.filter)
  elseif s == "music" then
    return (data.music or {}).albums or {}
  elseif s == "news" then
    local items = {}
    for _, it in ipairs((data.news or {}).items or {}) do items[#items + 1] = it end
    table.sort(items, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    return items
  elseif s == "youtube" then
    return data.youtube or {}
  elseif s == "captures" then
    return data.captures or {}
  elseif s == "netplay" then
    return data_mod.netplay_lobbies(data.netplay)
  end
  return {}
end

local function current_item()
  local items = current_list()
  return items[st.sel[st.section] or 1]
end

local function move(step)
  if st.detail then return end
  local n = #current_list()
  local key = st.section
  local sel = (st.sel[key] or 1) + step
  if n < 1 then sel = 1 else sel = math.max(1, math.min(sel, n)) end
  st.sel[key] = sel
end

local function jump(where)
  local n = #current_list()
  st.sel[st.section] = (where == "top") and 1 or math.max(1, n)
end

local function cycle_section(step)
  local ids = data.sections
  if #ids == 0 then return end
  local i = 1
  for k, id in ipairs(ids) do
    if id == st.section then i = k end
  end
  i = ((i - 1 + step) % #ids) + 1
  st.section = ids[i]
  st.detail = false
  set_message("")
end

local function cycle_filter()
  local filters = data_mod.game_filters
  local idx = 1
  for k, f in ipairs(filters) do
    if f == data.filter then idx = k end
  end
  data.filter = filters[(idx % #filters) + 1]
  st.sel.games, st.top.games = 1, 1
  set_message("filter: " .. data.filter)
end

local function launch_selected()
  if st.section ~= "games" then return end
  local g = current_item()
  if not g then return end
  local ok, msg = launch.launch(g)
  set_message(msg, not ok)
end

local function install_selected()
  if st.section ~= "games" then return end
  local g = current_item()
  if not g then return end
  local ok, msg = launch.install(g)
  set_message(msg, not ok)
end

local function open_selected()
  local it = current_item()
  if not it then return end
  local url
  if st.section == "news" then url = it.link
  elseif st.section == "youtube" then
    local id = it.id or it.videoId
    if id then url = "https://www.youtube.com/watch?v=" .. tostring(id) end
  end
  if url then
    local ok, msg = launch.open_url(url)
    set_message(msg, not ok)
  end
end

-- Sections that jump straight from a 1-9 press.
local function jump_section(n)
  local ids = data.sections
  if n >= 1 and n <= #ids then
    st.section = ids[n]
    st.detail = false
    set_message("")
  end
end

local function handle(key)
  if key == "q" or key == "ctrl-c" then
    term.shutdown()
    os.exit(0)
  elseif key == "j" or key == "down" then
    move(1)
  elseif key == "k" or key == "up" then
    move(-1)
  elseif key == "g" or key == "home" then
    jump("top")
  elseif key == "G" or key == "end" then
    jump("bottom")
  elseif key == "pageup" then
    jump("top")
  elseif key == "pagedown" then
    jump("bottom")
  elseif key == "tab" or key == "]" or key == "right" then
    cycle_section(1)
  elseif key == "[" or key == "left" then
    cycle_section(-1)
  elseif key == "enter" then
    if st.section == "games" then
      st.detail = not st.detail
    else
      open_selected()
    end
  elseif key == "esc" then
    -- B/Escape is the universal "back": close the detail card if open, and
    -- otherwise leave, so a controller can quit without a keyboard.
    if st.detail then
      st.detail = false
    else
      term.shutdown()
      os.exit(0)
    end
  elseif key == "l" then
    launch_selected()
  elseif key == "i" then
    install_selected()
  elseif key == "f" then
    cycle_filter()
  elseif key == "r" then
    reload(true)
  elseif key == "p" then
    run_external("power-menu")
  elseif key == "o" then
    run_background("toggle-osk")
  elseif key == "b" then
    run_external("pair-controller")
  elseif key == "w" then
    run_external("nmtui connect")
  elseif key:match("^%d$") then
    jump_section(tonumber(key))
  end
end

local function main()
  term.init()
  reload(false)
  local running = true
  while running do
    local rows, cols = term.size()
    render.draw(term, st, data, rows, cols)
    local key = term.readkey()
    if key == "quit" then
      running = false
    else
      handle(key)
    end
  end
  term.shutdown()
end

main()
