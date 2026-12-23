-- bigpicture-steam-shortcuts-art.lua — SteamGridDB box art for a Steam ROM
-- shortcut: portrait grid, hero and logo, written straight into Steam's own
-- per-user grid folder under the ids Steam itself expects.
--
-- Same three asset types and the same "largest available" pick the archived
-- QML-era rom scraper used (bigpicture-rom-scrape-steamgriddb.lua, repo
-- nix-big-picture) — ported rather than re-derived, since that logic was
-- already fought over once. No SteamGridDB client library: plain curl +
-- pattern matching on the JSON, the same minimal-dependency style every
-- other *-scrape.lua in this tree uses.
--
-- dofile'd by bigpicture-steam-shortcuts.lua — not meant to run standalone.

local M = {}

local CURL = os.getenv("BIGPICTURE_CURL") or "curl"
local API = "https://www.steamgriddb.com/api/v2"

local function shellQuote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function urlencode(s)
  return (s:gsub("[^%w%-%.%_%~]", function(c)
    return string.format("%%%02X", c:byte())
  end))
end

-- HTTP status classes: "ok", "missing" (the server answered that there is
-- nothing: 404/410), "error" (no answer: network down, DNS, timeout, 5xx,
-- rate limit, bad key). Only "missing" may leave a .skip marker behind.
local function statusKind(code)
  code = tonumber(code) or 0
  if code >= 200 and code < 300 then return "ok" end
  if code == 404 or code == 410 then return "missing" end
  return "error"
end

-- body, kind
local function apiGet(path, apiKey)
  local h = io.popen(CURL .. " -s -m 15 -w '\\n%{http_code}' -H " .. shellQuote("Authorization: Bearer " .. apiKey)
    .. " " .. shellQuote(API .. path))
  if not h then return nil, "error" end
  local out = h:read("*a") or ""
  h:close()
  local body, code = out:match("^(.*)\n(%d%d%d)$")
  local kind = statusKind(code)
  if kind ~= "ok" then return nil, kind end
  if body == "" then return nil, "error" end
  return body, "ok"
end

-- true, or false plus the kind of failure ("missing" / "error")
local function download(url, dest)
  -- -f: an HTTP error is a failure, not a file. libretro's 404 page (315
  -- bytes of HTML) used to be kept as "<id>p.png", which Steam can't show,
  -- and since a file existed the game never got art again.
  local h = io.popen(CURL .. " -fsL -m 30 -w '%{http_code}' -o " .. shellQuote(dest) .. " " .. shellQuote(url))
  local code = h and h:read("*a") or ""
  local ok = h and h:close()
  if ok ~= true then
    os.remove(dest)
    local kind = statusKind(code)
    return false, kind == "ok" and "error" or kind
  end
  local f = io.open(dest, "rb")
  if not f then return false, "error" end
  local head = f:read(4) or ""
  f:close()
  if not (head == "\137PNG" or head:sub(1, 2) == "\255\216") then -- PNG or JPEG only
    os.remove(dest)
    return false, "missing"
  end
  return true
end

-- Picks the largest "width"/"height"-tagged entry out of a SteamGridDB list
-- response — those endpoints return no particular size order, and a first-hit
-- pick has previously left art looking soft next to the games around it.
local function bestUrl(body)
  local bestUrl_, bestArea = nil, -1
  if not body then return nil end
  for w, h, url in body:gmatch('"width":(%d+),"height":(%d+),.-"url":"(.-)"') do
    local area = tonumber(w) * tonumber(h)
    if area > bestArea then
      bestUrl_, bestArea = (url:gsub("\\/", "/")), area
    end
  end
  return bestUrl_
end

-- Each lookup returns its result (or nil) plus the kind from apiGet.
local function gameId(name, apiKey)
  local body, kind = apiGet("/search/autocomplete/" .. urlencode(name), apiKey)
  return body and body:match('"id":(%d+)'), kind
end

local function gridUrl(id, apiKey)
  -- 600x900-family portrait covers — the closest equivalent to a cartridge
  -- box scan for a ROM, and what Steam's own library grid uses natively.
  local body, kind = apiGet("/grids/game/" .. id .. "?dimensions=600x900,342x482,660x930&types=static", apiKey)
  return bestUrl(body), kind
end

local function heroUrl(id, apiKey)
  -- types=static rules out animated/webm heroes, which download fine but
  -- never decode as a still background.
  return bestUrl((apiGet("/heroes/game/" .. id .. "?types=static", apiKey)))
end

local function logoUrl(id, apiKey)
  local body = apiGet("/logos/game/" .. id, apiKey)
  local url = body and body:match('"url":"(.-)"')
  return url and (url:gsub("\\/", "/")) or nil
end

-- Libretro's public thumbnail repo: keyless, named by No-Intro title, so a
-- ROM called "Chrono Trigger (USA).sfc" maps straight to its box scan. Used
-- when there is no SteamGridDB key, and as the fallback when SteamGridDB
-- has nothing for a title. Portrait grid only (the repo has no heroes/logos).
local LIBRETRO = "https://thumbnails.libretro.com"
local LIBRETRO_SYSTEMS = {
  nes = "Nintendo - Nintendo Entertainment System",
  snes = "Nintendo - Super Nintendo Entertainment System",
  n64 = "Nintendo - Nintendo 64",
  gc = "Nintendo - GameCube",
  wii = "Nintendo - Wii",
  wiiu = "Nintendo - Wii U",
  gb = "Nintendo - Game Boy",
  gbc = "Nintendo - Game Boy Color",
  gba = "Nintendo - Game Boy Advance",
  nds = "Nintendo - Nintendo DS",
  n3ds = "Nintendo - Nintendo 3DS",
  ps1 = "Sony - PlayStation",
  ps2 = "Sony - PlayStation 2",
  ps3 = "Sony - PlayStation 3",
  psp = "Sony - PlayStation Portable",
  vita = "Sony - PlayStation Vita",
  mastersystem = "Sega - Master System - Mark III",
  genesis = "Sega - Mega Drive - Genesis",
  gamegear = "Sega - Game Gear",
  saturn = "Sega - Saturn",
  dreamcast = "Sega - Dreamcast",
  arcade = "MAME",
  neogeo = "SNK - Neo Geo",
  atari2600 = "Atari - 2600",
  atari7800 = "Atari - 7800",
  tg16 = "NEC - PC Engine - TurboGrafx 16",
  ngpc = "SNK - Neo Geo Pocket Color",
  wonderswan = "Bandai - WonderSwan",
  virtualboy = "Nintendo - Virtual Boy",
}

local function libretroPortrait(platformKey, romPath, dest)
  local system = LIBRETRO_SYSTEMS[platformKey]
  if not system or not romPath then return false, "missing" end
  local stem = (romPath:match("([^/]+)$") or romPath):gsub("%.[%w]+$", "")
  -- libretro replaces these filename-hostile characters with "_"
  stem = stem:gsub("[&%*/:`<>%?\\|]", "_")
  return download(LIBRETRO .. "/" .. urlencode(system) .. "/Named_Boxarts/" .. urlencode(stem) .. ".png", dest)
end

-- Lookups that got no answer (network/API errors) in this run. After a few
-- the rest of the run stops trying: offline, every game would otherwise
-- wait out its curl timeouts.
M.failed = 0
local GIVE_UP_AFTER = 3

-- Fetches grid/hero/logo for one shortcut into gridDir, named the way Steam
-- expects for a non-Steam game's 64-bit grid id: "<id>p.png" (portrait
-- grid), "<id>_hero.png", "<id>_logo.png". Skipped entirely (all three) when
-- any file already exists, or when a lookup previously came back empty —
-- see the .skip marker below — so a re-run only ever pays for new ROMs.
-- A lookup that failed (no network yet, SteamGridDB down) writes no marker:
-- it is retried on the next run instead of a week later.
function M.fetch(name, gridId, gridDir, apiKey, platformKey, romPath)
  apiKey = apiKey or ""

  local portrait = gridDir .. "/" .. gridId .. "p.png"
  local hero = gridDir .. "/" .. gridId .. "_hero.png"
  local logo = gridDir .. "/" .. gridId .. "_logo.png"
  local skip = gridDir .. "/" .. gridId .. ".skip"

  -- closed right away: thousands of games would otherwise run out of fds
  for _, p in ipairs({ portrait, gridDir .. "/" .. gridId .. "p.jpg" }) do
    local f = io.open(p, "rb")
    if f then f:close() return end
  end
  local skipF = io.open(skip, "r")
  if skipF then
    local age = os.time() - (skipF:read("*n") or 0)
    skipF:close()
    if age < 7 * 24 * 3600 then return end -- retried at most weekly
  end
  if M.failed >= GIVE_UP_AFTER then
    M.failed = M.failed + 1
    return
  end

  local got, errored = false, false
  local function note(kind)
    if kind == "error" then errored = true end
  end
  if apiKey ~= "" then
    local id, kind = gameId(name, apiKey)
    note(kind)
    if id then
      local gUrl, gKind = gridUrl(id, apiKey)
      note(gKind)
      if gUrl then
        local ok, why = download(gUrl, portrait)
        if ok then got = true else note(why) end
      end
      local hUrl = heroUrl(id, apiKey)
      if hUrl then download(hUrl, hero) end
      local lUrl = logoUrl(id, apiKey)
      if lUrl then download(lUrl, logo) end
    end
  end
  if not got then
    local ok, why = libretroPortrait(platformKey, romPath, portrait)
    if ok then got = true else note(why) end
  end

  if got then
    os.remove(skip)
  elseif errored then
    M.failed = M.failed + 1
  else
    local w = io.open(skip, "w"); if w then w:write(tostring(os.time())); w:close() end
  end
end

-- App shortcuts (Heroic etc.) have no scraped box art for Steam's wide
-- capsule. Make it from the hero Steam already has, the same blurred fill as
-- the ROM art-fit script; a real file placed by hand is never overwritten.
function M.wideFromHero(gridId, gridDir)
  local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
  local out = gridDir .. "/" .. gridId .. ".jpg"
  -- a wide capsule of either type already there (by hand, or an earlier run)
  for _, p in ipairs({ out, gridDir .. "/" .. gridId .. ".png" }) do
    local f = io.open(p, "rb")
    if f then f:close() return end
  end
  -- fetch() saves the hero as _hero.png; a hand-placed one may be a .jpg
  local hero
  for _, ext in ipairs({ "png", "jpg" }) do
    local p = gridDir .. "/" .. gridId .. "_hero." .. ext
    local f = io.open(p, "rb")
    if f then f:close() hero = p break end
  end
  if not hero then return end
  local part = out .. ".part.jpg"
  os.execute(
    ("magick %s -strip \\( -clone 0 -resize 92x43^ -gravity center -extent 92x43 -blur 0x2 -resize 920x430! -fill black -colorize 35%% \\) \\( -clone 0 -resize 920x430 \\) -delete 0 -gravity center -composite -quality 88 %s && mv -f %s %s 2>/dev/null")
      :format(q(hero), q(part), q(part), q(out))
  )
end

-- An app's own art (gaming.bigpicture.steamShortcuts.apps.<title>.art): copy
-- each file into its grid slot, over whatever was there, and drop the .jpg of
-- the same slot so Steam can't pick the old one. Copied rather than linked:
-- the folder is a store path an older generation may own.
local OWN_SLOTS = {
  { "portrait.png", "p" },
  { "wide.png", "" },
  { "hero.png", "_hero" },
  { "logo.png", "_logo" },
  { "icon.png", "_icon" },
}

-- Returns the copied icon's path, if the folder has an icon.
function M.install(dir, gridId, gridDir)
  local icon
  for _, s in ipairs(OWN_SLOTS) do
    local f = io.open(dir .. "/" .. s[1], "rb")
    if f then
      local data = f:read("*a")
      f:close()
      local base = gridDir .. "/" .. gridId .. s[2]
      os.remove(base .. ".jpg")
      local tmp = base .. ".png.part"
      local out = io.open(tmp, "wb")
      if out then
        out:write(data)
        out:close()
        os.remove(base .. ".png") -- may be a link into an old store path
        os.rename(tmp, base .. ".png")
        if s[1] == "icon.png" then icon = base .. ".png" end
      end
    end
  end
  os.remove(gridDir .. "/" .. gridId .. ".skip")
  return icon
end

return M
