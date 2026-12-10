-- bigpicture-tui-data.lua — data access for the Big Picture TUI.
--
-- The terminal counterpart of the QML data scopes (AppsData / LibraryPools /
-- MusicData / NewsData). Reads the exact same JSON caches the bigpicture
-- scrapers write under ~/.cache/bigpicture/ and hands the renderer plain Lua
-- tables, so the scrapers and the frontend stay decoupled the way they were
-- when the consumer was QML.
--
-- Nothing here launches anything or runs a scraper; that is launch.lua.

local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "."
local json = dofile(SELF_DIR .. "/pokemon-tui-json.lua")

local M = {}

local HOME = os.getenv("HOME") or ""
M.cache = HOME .. "/.cache/bigpicture"

local function split_csv(s)
  local out = {}
  for part in (s or ""):gmatch("[^,%s]+") do out[#out + 1] = part end
  return out
end

-- Which sections the frontend shows. The Nix wrapper builds this from
-- gaming.bigpicture.sections.*; `games` is forced on because a launcher with no
-- library is broken (the same rule the QML shell hardcoded for Gaming).
M.sections = split_csv(os.getenv("BIGPICTURE_TUI_SECTIONS") or "games")
do
  local has_games = false
  for _, s in ipairs(M.sections) do
    if s == "games" then has_games = true end
  end
  if not has_games then table.insert(M.sections, 1, "games") end
end

-- Background parts that are allowed to run scrapers on demand. Set from
-- gaming.bigpicture.parts.*; empty means "read caches only, never scrape".
M.parts = {}
for _, p in ipairs(split_csv(os.getenv("BIGPICTURE_TUI_PARTS") or "library")) do
  M.parts[p] = true
end

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local raw = f:read("*a")
  f:close()
  return raw
end

local function decode_file(path, fallback)
  local raw = read(path)
  if not raw or raw == "" then return fallback end
  local ok, parsed = pcall(json.decode, raw)
  if not ok then return fallback end
  return parsed
end

local function index_ids(list)
  local out = {}
  for _, item in ipairs(list or {}) do
    if item.id ~= nil then out[item.id] = item end
  end
  return out
end

-- ── Games ────────────────────────────────────────────────────────────────────
-- The same sources LibraryPools merged: Steam (owned-but-not-installed, from
-- steam-library.json below — see installed_desktop_games() for the installed
-- half) + ROM + GOG + itch + installed desktop-entry games.

local function add_games(games, list, fn)
  for _, item in ipairs(list or {}) do
    local g = fn(item)
    if g and g.name and g.name ~= "" then games[#games + 1] = g end
  end
end

-- ── Installed desktop-entry games ───────────────────────────────────────────
-- The terminal counterpart of AppShelf's `apps` (DesktopEntries.applications
-- filtered to Categories=Game). Steam writes one NoDisplay=true *.desktop
-- entry per installed game (for taskbar/launcher integration, not the app
-- menu) — steam-library.json is deliberately only the owned-but-NOT-installed
-- half (see bigpicture-steam-library-scrape.lua), so without this scan an
-- installed Steam library never showed up here at all, only the games you
-- own but haven't installed. With no live desktop-entry binding available in
-- Lua (unlike Quickshell's DesktopEntries), this reads the same *.desktop
-- files directly instead.
--
-- notGames is kept in sync with the same list in the archived shell.qml /
-- bigpicture-boxart-scrape.lua: launcher/compat-tool apps upstream mistags
-- Categories=Game even though they aren't games themselves.
local NOT_GAMES = {
  itch = true, ["protonup-qt"] = true, steam = true,
  ["org.pegasus_frontend.Pegasus"] = true, ["com.libretro.RetroArch"] = true,
}

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Field codes a .desktop Exec= line may contain (freedesktop spec, §Exec) —
-- meaningless outside a real desktop session (file lists, icon, translated
-- name, the .desktop path itself); strip rather than hand "%U" etc. to a shell.
local function clean_exec(exec)
  local cleaned = (exec or ""):gsub("%%[fFuUdDnNickvm]", ""):gsub("%%%%", "%%")
  return cleaned:match("^%s*(.-)%s*$")
end

-- User dirs first (they shadow system ones, same as the freedesktop lookup
-- order), then every applications/ dir XDG_DATA_DIRS names.
local function desktop_dirs()
  local dirs, seen = {}, {}
  local function add(d)
    if d and d ~= "" and not seen[d] then seen[d] = true; dirs[#dirs + 1] = d end
  end
  add(HOME .. "/.local/share/applications")
  add(HOME .. "/.nix-profile/share/applications")
  add("/run/current-system/sw/share/applications")
  for d in (os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"):gmatch("[^:]+") do
    add(d .. "/applications")
  end
  return dirs
end

-- Parse just the [Desktop Entry] section (ignore any [Desktop Action ...]
-- sections that may follow it), and only the base, untranslated keys.
local function parse_desktop_entry(path)
  local raw = read(path)
  if not raw then return nil end
  local section = raw:match("%[Desktop Entry%](.-)\n%[") or raw:match("%[Desktop Entry%](.*)$")
  if not section then return nil end
  local function field(key)
    return section:match("\n" .. key .. "%s*=%s*([^\n]*)")
  end
  if (field("Type") or "Application") ~= "Application" then return nil end
  if (field("Hidden") or ""):lower() == "true" then return nil end
  local is_game = false
  for cat in (field("Categories") or ""):gmatch("[^;]+") do
    if cat == "Game" then is_game = true end
  end
  if not is_game then return nil end
  local id = path:match("([^/]+)%.desktop$")
  if not id or NOT_GAMES[id] then return nil end
  local exec = clean_exec(field("Exec"))
  if exec == "" then return nil end
  return { id = "desktop-" .. id, name = field("Name") or id, kind = "desktop", exec = exec }
end

-- One entry per unique desktop-entry id, first directory found wins (matches
-- the freedesktop shadowing order desktop_dirs() is built in).
local function installed_desktop_games()
  local out, seen_ids = {}, {}
  for _, dir in ipairs(desktop_dirs()) do
    local h = io.popen("find " .. shell_quote(dir)
      .. ' -maxdepth 2 -type f -name "*.desktop" 2>/dev/null')
    if h then
      for path in h:lines() do
        local id = path:match("([^/]+)%.desktop$")
        if id and not seen_ids[id] then
          seen_ids[id] = true
          local g = parse_desktop_entry(path)
          if g then out[#out + 1] = g end
        end
      end
      h:close()
    end
  end
  return out
end

function M.load_games()
  local games = {}
  add_games(games, decode_file(M.cache .. "/roms.json", {}), function(r)
    return {
      id = r.id,
      name = r.displayName or r.name,
      raw_name = r.name,
      kind = "rom",
      system = r.system,
      path = r.path,
      ext = r.ext,
    }
  end)
  add_games(games, decode_file(M.cache .. "/steam-library.json", {}), function(s)
    return {
      id = "steam-" .. tostring(s.appid),
      name = s.name,
      kind = "steam",
      appid = tostring(s.appid),
      uninstalled = true,
    }
  end)
  add_games(games, decode_file(M.cache .. "/gog-library.json", {}), function(g)
    return {
      id = "gog-" .. tostring(g.appName or g.name),
      name = g.name or g.appName,
      gogAppName = g.appName,
      kind = "gog",
    }
  end)
  add_games(games, decode_file(M.cache .. "/itch-library.json", {}), function(i)
    return {
      id = "itch-" .. tostring(i.id),
      name = i.title or i.name,
      kind = "itch",
      itchId = i.id,
    }
  end)
  add_games(games, installed_desktop_games(), function(d) return d end)

  table.sort(games, function(a, b)
    return a.name:lower() < b.name:lower()
  end)

  -- Decorate from the sibling caches the metadata scrapers keep warm.
  local new_items = index_ids(decode_file(M.cache .. "/new-items.json", {}))
  local playtime = decode_file(M.cache .. "/local-playtime.json", {})
  local recent = index_ids(decode_file(M.cache .. "/recently-played.json", {}))
  local colors = decode_file(M.cache .. "/tile-colors.json", {})
  for _, g in ipairs(games) do
    g.is_new = new_items[g.id] ~= nil
    g.playtime = tonumber(playtime[g.id] or playtime[g.name])
    g.last_played = recent[g.id] and recent[g.id].ts or nil
    g.color = colors[g.id]
  end
  return games
end

-- Per-save game metadata (hearts/rupees/... for the emulated games that have a
-- reader). Keyed by the scraper's romName, which is the raw roms.json name.
function M.game_metadata()
  local data = decode_file(M.cache .. "/game-metadata.json", {})
  local by_name = {}
  for _, m in ipairs(data.games or {}) do
    if m.romName ~= nil then by_name[m.romName] = m end
  end
  return by_name
end

M.game_filters = { "all", "rom", "steam", "recent", "new", "unplayed" }

function M.filter_games(games, filter)
  if filter == nil or filter == "all" then return games end
  local out = {}
  for _, g in ipairs(games) do
    local keep =
      (filter == "rom" and g.kind == "rom") or
      (filter == "steam" and g.kind == "steam") or
      (filter == "new" and g.is_new) or
      (filter == "recent" and g.last_played ~= nil) or
      (filter == "unplayed" and (g.playtime == nil or g.playtime == 0))
    if keep then out[#out + 1] = g end
  end
  if filter == "recent" then
    table.sort(out, function(a, b) return (a.last_played or 0) > (b.last_played or 0) end)
  end
  return out
end

-- ── Media sections ───────────────────────────────────────────────────────────

function M.load_music()
  return decode_file(M.cache .. "/music.json", { ok = false, albums = {}, artists = {}, playlists = {} })
end

function M.load_news()
  local data = decode_file(M.cache .. "/news.json", { items = {}, sources = {} })
  data.items = data.items or {}
  data.sources = data.sources or {}
  return data
end

function M.load_youtube()
  local data = decode_file(M.cache .. "/youtube-videos.json", {})
  if type(data) == "table" and data.videos then return data.videos end
  if type(data) == "table" then return data end
  return {}
end

function M.load_netplay()
  return decode_file(M.cache .. "/netplay.json", { games = {}, total = 0 })
end

-- Flatten the scraper's {romId -> [lobby, ...]} map into one deterministically
-- ordered list. Shared by the entry module (cursor state, current_list()) and
-- the renderer (netplay_rows()) so the two can never disagree on which lobby
-- sits at which position — a plain pairs() iteration order is unspecified and
-- would silently point the cursor at a different lobby than the highlighted row.
function M.netplay_lobbies(netplay)
  local out = {}
  for rom_id, lobbies in pairs((netplay or {}).games or {}) do
    for _, l in ipairs(lobbies) do
      local lobby = {}
      for k, v in pairs(l) do lobby[k] = v end
      lobby.rom_id = rom_id
      out[#out + 1] = lobby
    end
  end
  local function sort_key(l)
    return ("%-38s %-14s %2d players  %s"):format(l.game or l.rom_id, l.detail or "", l.players or 0, l.host or "")
  end
  table.sort(out, function(a, b) return sort_key(a) < sort_key(b) end)
  return out
end

function M.load_captures()
  local data = decode_file(M.cache .. "/captures.json", {})
  if type(data) == "table" and data.items then return data.items end
  if type(data) == "table" then return data end
  return {}
end

-- ── On-demand refresh ────────────────────────────────────────────────────────
-- Only runs scrapers the user left enabled in parts.*, and only ones actually on
-- PATH (the archive's flake provides them when the backend is installed). Always
-- safe to call: a missing binary just means the cache is used as-is.

local function on_path(bin)
  local h = io.popen("command -v " .. bin .. " 2>/dev/null")
  if not h then return false end
  local line = h:read("*l")
  h:close()
  return line ~= nil and line ~= ""
end

local function try_run(bin)
  if not on_path(bin) then return false end
  os.execute(bin .. " >/dev/null 2>&1")
  return true
end

function M.refresh()
  local ran = {}
  if M.parts.library then
    if try_run("bigpicture-rom-scrape") then ran[#ran + 1] = "rom" end
    if try_run("bigpicture-steam-library-scrape") then ran[#ran + 1] = "steam" end
  end
  if M.parts.metadata then
    if try_run("bigpicture-boxart-scrape") then ran[#ran + 1] = "boxart" end
  end
  return ran
end

return M
