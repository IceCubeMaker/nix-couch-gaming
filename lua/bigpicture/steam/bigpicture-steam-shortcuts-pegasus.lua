-- bigpicture-steam-shortcuts-pegasus.lua — ROM list + local artwork from the
-- scraped Pegasus metadata (2026-11-05).
--
-- Each platform folder has <dir>/.metadata/metadata.pegasus.txt (written by
-- the scraper, bigpicture-pegasus-scrape.lua): one `game:` block per game
-- with its ROM `file:` (or a `files:` list for multi-disc games) and
-- `assets.<kind>:` paths to covers, screenshots, logos. Most ROMs live in
-- per-game subfolders, which the old top-level-only scan never saw, and the
-- art is already on disk, so Steam's grid images are symlinks to it instead
-- of downloads.

local M = {}

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

-- Pegasus resolves relative paths against the metadata file's folder.
local function resolve(base, path)
  if path:sub(1, 1) == "/" then return path end
  return base .. "/" .. path
end

-- A handful of GameCube/GBA Pegasus entries were scraped from an Action Replay
-- disc or bonus file instead of the game ROM: their `game:` title is a cheat
-- name while `file:` still points at the real ROM. Those titles made Steam
-- show "Action Replay ... Mario Kart" instead of the game, and SGDB fetched
-- unrelated art. Prefer the ROM filename in that case.
local function looksLikeSidecar(title)
  local t = title:lower()
  return t:find("action replay", 1, true) ~= nil
      or t:find("cheat", 1, true) ~= nil
      or t:find("codes", 1, true) ~= nil
      or t:find("bonus items", 1, true) ~= nil
      or t:find("minigame", 1, true) ~= nil
end

local function titleFromFile(path)
  return (path:match("([^/]+)$") or path):gsub("%.[%w]+$", "")
end

local function parse(metaPath)
  local f = io.open(metaPath, "r")
  if not f then return nil end
  local base = metaPath:match("^(.*)/") or "."
  local games, cur, lastKey = {}, nil, nil
  for line in f:lines() do
    local key, value = line:match("^([%w%._]+):%s*(.-)%s*$")
    if key then
      lastKey = key
      if key == "game" then
        cur = { title = value, files = {}, assets = {} }
        games[#games + 1] = cur
      elseif cur and (key == "file" or key == "files") and value ~= "" then
        cur.files[#cur.files + 1] = resolve(base, value)
      elseif cur and key:match("^assets%.") and value ~= "" then
        cur.assets[key:sub(8)] = resolve(base, value)
      end
    elseif cur and lastKey == "files" then
      local item = line:match("^%s+(%S.-)%s*$")
      if item then cur.files[#cur.files + 1] = resolve(base, item) end
    end
  end
  f:close()
  return games
end

-- { { path, title, assets }, ... } for the platform folder, or nil when it
-- has no metadata file. Games whose ROM file is missing are dropped.
function M.games(platformDir)
  local list = parse(platformDir .. "/.metadata/metadata.pegasus.txt")
    or parse(platformDir .. "/metadata.pegasus.txt")
  if not list then return nil end
  local out = {}
  for _, g in ipairs(list) do
    local path = g.files[1]
    if path and exists(path) then
      local title = looksLikeSidecar(g.title) and titleFromFile(path) or g.title
      out[#out + 1] = { path = path, title = title, assets = g.assets }
    end
  end
  return out
end

-- Steam grid slots: file suffix, the Steam-sized version
-- bigpicture-steam-art-fit.lua makes (nil: used as is), and the asset kinds
-- to take it from, best first.
M.SLOTS = {
  { suffix = "p", fit = "portrait", size = "600x900", kinds = { "boxFront", "box_front", "poster" } },
  { suffix = "", fit = "wide", size = "920x430", kinds = { "boxFront", "box_front", "poster" } },
  { suffix = "_hero", fit = "hero", size = "1920x620", kinds = { "background", "fanart", "screenshot", "titlescreen" } },
  { suffix = "_logo", kinds = { "wheel", "logo" } }, -- transparent, any size works
}

-- Where the fitted copy of `src` for a slot lives:
-- <platform>/.metadata/covers/X.png -> <platform>/.metadata/steam/portrait/X.jpg
function M.fitted(src, fit)
  local dir, name = src:match("^(.*)/[^/]+/([^/]+)$")
  if not dir then return nil end
  return dir .. "/steam/" .. fit .. "/" .. name:gsub("%.%w+$", "") .. ".jpg"
end

-- Appends shell commands to `cmds` that put a game's art into Steam's grid
-- folder: the fitted JPG (copied, replacing a raw link from an earlier run)
-- when bigpicture-steam-art-fit.lua has made it, else a link to the raw
-- scraped file. Real files someone put there by hand are never replaced.
function M.linkArt(assets, gridId, gridDir, cmds, quote)
  for _, slot in ipairs(M.SLOTS) do
    local base = gridDir .. "/" .. gridId .. slot.suffix
    local png, jpg = quote(base .. ".png"), quote(base .. ".jpg")
    for _, kind in ipairs(slot.kinds) do
      local src = assets[kind]
      local fit = src and slot.fit and M.fitted(src, slot.fit)
      if fit then
        cmds[#cmds + 1] = ("if [ -f %s ] && [ ! -e %s ] && { [ ! -e %s ] || [ -L %s ]; }; then cp %s %s.tmp && mv -f %s.tmp %s && rm -f %s; fi")
          :format(quote(fit), jpg, png, png, quote(fit), jpg, jpg, jpg, png)
      end
    end
    for _, kind in ipairs(slot.kinds) do
      local src = assets[kind]
      if src then
        cmds[#cmds + 1] = ("[ -e %s ] || [ -e %s ] || { [ -e %s ] && ln -sfn %s %s; }")
          :format(png, jpg, quote(src), quote(src), png)
      end
    end
  end
end

return M
