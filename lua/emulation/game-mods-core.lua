-- game-mods-core.lua — the engine behind game-mods.lua: resolve a mod's download
-- from GitHub (a release, or the repo itself), GameBanana or a direct URL,
-- fetch it into the mods cache, extract it, and install it where the emulator
-- or native port expects it.
--
-- Network and archive tools (curl, jq, unzip, 7z, unrar, flips) arrive on PATH
-- from modules/emulation/mods.nix; nothing here assumes a system install.

local M = {}

local env = nil   -- set by init(): home / mods / romRoot / retroarch

-- ---------------------------------------------------------------- utilities

local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function run(cmd)
  local p = io.popen(cmd .. " 2>&1")
  if not p then return "", false end
  local out = p:read("*a")
  local ok = p:close()
  return out or "", ok
end

local function ok(cmd) local _, good = run(cmd); return good end

local function log(fmt, ...)
  print(select("#", ...) > 0 and string.format(fmt, ...) or fmt)
end

local function expand(p)
  if p and p:sub(1, 2) == "~/" then return env.home .. p:sub(2) end
  return p
end

local function exists(p) return ok("test -e " .. shq(p)) end
local function is_dir(p) return ok("test -d " .. shq(p)) end
local function mkdir_p(p) return ok("mkdir -p " .. shq(p)) end
local function basename(p) return p:match("([^/]+)$") or p end

local function list_files(root)
  local out = run("find " .. shq(root) .. " -type f 2>/dev/null")
  local files = {}
  for line in out:gsub("\r", ""):gmatch("[^\n]+") do files[#files + 1] = line end
  return files
end

local function ext_of(p) return (basename(p):match("%.([%w]+)$") or ""):lower() end

M.log, M.run, M.ok, M.shq = log, run, ok, shq
M.expand, M.exists, M.is_dir, M.mkdir_p = expand, exists, is_dir, mkdir_p

-- ------------------------------------------------------------ remote lookup

-- curl with network limits: give up on a dead host after 15 s or a stalled
-- transfer (< 1 KiB/s for 60 s), and never follow a redirect off https.
local CURL = "curl --connect-timeout 15 --speed-time 60 --speed-limit 1024"
  .. " --proto =https --proto-redir =https"

local function read_file(p)
  local f = io.open(p, "rb")
  if not f then return "" end
  local data = f:read("*a") or ""
  f:close()
  return data
end

-- GET `url` into a temp file. `config` is extra curl config (e.g. an auth
-- header) handed over on stdin, so secrets never appear on a command line.
-- Returns body_path, http_code (number) or nil, error.
local function fetch(url, config)
  local body, codef, errf = os.tmpname(), os.tmpname(), os.tmpname()
  local p = io.popen(CURL .. " --config - -sSL -A game-mods -o " .. shq(body)
    .. " -w '%{http_code}' " .. shq(url) .. " >" .. shq(codef) .. " 2>" .. shq(errf), "w")
  if not p then return nil, "could not start curl" end
  p:write(config or "")
  local good = p:close()
  local code = tonumber(read_file(codef):match("%d+") or "")
  local err = read_file(errf):gsub("%s+$", "")
  os.remove(codef); os.remove(errf)
  if not good then
    os.remove(body)
    return nil, err ~= "" and err or "curl failed"
  end
  return body, code or 0
end

-- [{ name = <asset file name>, url = <download url> }] for the latest release.
-- An API token in GITHUB_TOKEN / GH_TOKEN lifts the anonymous rate limit.
local function github_assets(repo)
  local token = os.getenv("GITHUB_TOKEN") or os.getenv("GH_TOKEN")
  local config = (token and token ~= "")
    and ('header = "Authorization: Bearer ' .. token:gsub('[\\"]', "\\%0") .. '"\n') or ""
  local api = "https://api.github.com/repos/" .. repo .. "/releases/latest"
  local tmp, code = fetch(api, config)
  if not tmp then
    return nil, "could not reach GitHub for " .. repo .. " (" .. code .. ")"
  end
  local msg = run("jq -r '.message? // empty' " .. shq(tmp)):gsub("%s+$", "")
  local out, parsed = run("jq -r '.assets[]? | [.name, .browser_download_url] | @tsv' " .. shq(tmp))
  os.remove(tmp)
  if code ~= 200 then
    if msg:match("[Rr]ate limit") or code == 429 then
      return nil, "GitHub rate limit reached (set GITHUB_TOKEN to raise it)"
    end
    local tail = msg ~= "" and (": " .. msg) or ""
    return nil, "GitHub answered HTTP " .. code .. " for " .. repo .. tail
  end
  if not parsed then return nil, "unexpected GitHub response for " .. repo end
  if out == "" then return nil, "no release assets for " .. repo end
  local assets = {}
  for line in out:gmatch("[^\n]+") do
    local name, url = line:match("([^\t]+)\t(.+)")
    if name and url then assets[#assets + 1] = { name = name, url = url } end
  end
  if #assets == 0 then return nil, "release has no downloadable assets" end
  return assets
end

-- Every file of a GameBanana mod (its _aFiles), as download assets. The
-- public apiv11 needs no key.
local function gamebanana_assets(id)
  local api = "https://gamebanana.com/apiv11/Mod/" .. tostring(id) .. "?_csvProperties=_aFiles"
  local tmp, code = fetch(api)
  if not tmp then
    return nil, "could not reach GameBanana for mod " .. tostring(id) .. " (" .. code .. ")"
  end
  if code ~= 200 then
    os.remove(tmp)
    return nil, "GameBanana answered HTTP " .. code .. " for mod " .. tostring(id)
  end
  local out, good = run("jq -r '._aFiles[]? | [._sFile, ._sDownloadUrl] | @tsv' " .. shq(tmp))
  os.remove(tmp)
  if not good then return nil, "unexpected GameBanana response for mod " .. tostring(id) end
  local assets = {}
  for line in out:gmatch("[^\n]+") do
    local name, url = line:match("^([^\t]+)\t(%S+)$")
    if name then assets[#assets + 1] = { name = name, url = url } end
  end
  if #assets == 0 then return nil, "GameBanana mod " .. tostring(id) .. " has no files" end
  return assets
end

-- A repository's files at a ref (default branch when unset), as one zip.
local function github_archive(repo, ref)
  ref = ref or "HEAD"
  return { { name = repo:gsub("/", "-") .. "-" .. ref .. ".zip",
             url = "https://github.com/" .. repo .. "/archive/" .. ref .. ".zip" } }
end

local function matches(assets, pattern)
  local hits = {}
  for _, a in ipairs(assets) do
    if a.name:match(pattern) then hits[#hits + 1] = a end
  end
  return hits
end

-- Resolve one mod to the concrete set of assets to download. A multipart pack
-- (name ...7z.001) pulls in its .002/.003 siblings too.
local function resolve_assets(mod, variant)
  local assets, err
  if mod.kind == "direct-url" then
    assets = { { name = basename(mod.source), url = mod.source } }
  elseif mod.kind == "gamebanana" then
    assets, err = gamebanana_assets(mod.source)
    if not assets then return nil, err end
  elseif mod.kind == "github-archive" then
    assets = github_archive(mod.source, mod.ref)
  else
    assets, err = github_assets(mod.source)
    if not assets then return nil, err end
  end

  local pattern = mod.asset or ".*"
  if mod.variants then
    variant = variant or "hd"
    pattern = mod.variants[variant]
    if not pattern then
      local names = {}
      for k in pairs(mod.variants) do names[#names + 1] = k end
      table.sort(names)
      return nil, "unknown variant '" .. tostring(variant) .. "' (choose " ..
        table.concat(names, ", ") .. ")"
    end
  end

  local hits = matches(assets, pattern)
  if #hits == 0 then
    return nil, "no asset matching '" .. pattern .. "' in " .. mod.source
  end

  -- Multipart: a hit ending .001 drags in every sibling with the same stem.
  local chosen = {}
  local seen = {}
  for _, hit in ipairs(hits) do
    local stem = hit.name:match("^(.*)%.%d%d%d$")
    if stem then
      for _, a in ipairs(assets) do
        if a.name:sub(1, #stem + 1) == stem .. "." and not seen[a.name] then
          seen[a.name] = true
          chosen[#chosen + 1] = a
        end
      end
    elseif not seen[hit.name] then
      seen[hit.name] = true
      chosen[#chosen + 1] = hit
    end
  end
  table.sort(chosen, function(a, b) return a.name < b.name end)
  return chosen
end

M.resolve_assets = resolve_assets

-- --------------------------------------------------------------- extraction

-- `format` pins the tool; without it the file name decides (GameBanana packs
-- come as .zip, .7z or .rar).
local function extract(archive, format, dest)
  mkdir_p(dest)
  local e = ext_of(archive)
  if format == "zip" or (not format and e == "zip") then
    return ok("unzip -o -q " .. shq(archive) .. " -d " .. shq(dest))
  end
  if format == "rar" or (not format and e == "rar") then
    return ok("unrar x -o+ -idq " .. shq(archive) .. " " .. shq(dest .. "/"))
  end
  return ok("7z x -y -bso0 -bsp0 -o" .. shq(dest) .. " " .. shq(archive))
end

-- The folder a mod's `path` names inside the extracted tree, wherever the
-- archive's own top folder put it (a GitHub archive adds "<repo>-<sha>/").
local function subdir(root, path)
  if not path then return root end
  if is_dir(root .. "/" .. path) then return root .. "/" .. path end
  local out = run("find " .. shq(root) .. " -mindepth 1 -maxdepth 1 -type d")
  for line in out:gmatch("[^\n]+") do
    if is_dir(line .. "/" .. path) then return line .. "/" .. path end
    if line:sub(-#path - 1) == "/" .. path then return line end
  end
  return nil
end

-- The shallowest folder under `root` holding a child named one of `names`
-- (exefs/romfs for a Switch or 3DS mod), so packs nested a level or two
-- deep still land with exefs/ right under the mod folder.
local function dir_with(root, names)
  local best, depth
  for _, n in ipairs(names) do
    local out = run("find " .. shq(root) .. " -type d -name " .. shq(n))
    for line in out:gmatch("[^\n]+") do
      local parent = line:match("^(.*)/[^/]+$")
      local _, d = parent:gsub("/", "")
      if not depth or d < depth then best, depth = parent, d end
    end
  end
  return best
end

-- Install the extracted tree at `src` following the mod's target.
local function install_target(game_id, mod, game, src)
  local target = mod.target

  if target == "retroarch-hts" then
    local found
    for _, f in ipairs(list_files(src)) do
      local e = ext_of(f)
      if e == "hts" or e == "htc" then found = f break end
    end
    if not found then return nil, "no .hts/.htc texture cache in the archive" end
    local dest = env.retroarch .. "/system/Mupen64Plus/cache"
    mkdir_p(dest)
    local out = dest .. "/" .. game.romName .. "_HIRESTEXTURES." .. ext_of(found)
    if not ok("cp -f " .. shq(found) .. " " .. shq(out)) then
      return nil, "could not write " .. out
    end
    return out

  elseif target == "retroarch-png" then
    -- The pack may be nested; use the folder holding the most image files.
    local counts, best, best_n = {}, nil, 0
    for _, f in ipairs(list_files(src)) do
      local e = ext_of(f)
      if e == "png" or e == "dds" then
        local dir = f:match("^(.*)/[^/]+$") or src
        counts[dir] = (counts[dir] or 0) + 1
        if counts[dir] > best_n then best, best_n = dir, counts[dir] end
      end
    end
    local from = best or src
    local dest = env.retroarch .. "/system/Mupen64Plus/hires_texture/" .. game.romName
    mkdir_p(dest)
    if not ok("cp -a " .. shq(from) .. "/. " .. shq(dest) .. "/") then
      return nil, "could not write " .. dest
    end
    return dest

  elseif target == "dolphin-textures" then
    -- Dolphin reads HD textures from Load/Textures/<GameID>/, GameID being
    -- the six-character disc id (GZ2E01 = Twilight Princess, USA). Packs
    -- ship either with that folder at the top of the archive or as a bare
    -- pile of .dds/.png, so prefer a top-level folder that looks like a disc
    -- id -- the pack author knows the id better than this catalogue does --
    -- and fall back to the catalogue's own gameId.
    --
    -- The catalogue's gameId is the disc on this machine, so it wins: a pack
    -- made for the USA disc (GLME01) still loads for a European one (GLMP01),
    -- the textures being the same. A top folder that is a disc id, or its
    -- region-free 3-letter stem (GM4), is stepped into rather than nested.
    local id = mod.gameId or game.gameId
    local topId
    for _, f in ipairs(list_files(src)) do
      local rel = f:sub(#src + 2)
      local first = rel:match("^([^/]+)/")
      if first and (first:match("^%u%u%u%u%d%d$")
          or (id and first == id:sub(1, 3))) then topId = first break end
    end
    if topId then src = src .. "/" .. topId end
    id = id or topId
    if not id then return nil, "no gameId for this pack, and none in the archive" end
    local dest = env.dolphin .. "/Load/Textures/" .. id
    mkdir_p(dest)
    if not ok("cp -a " .. shq(src) .. "/. " .. shq(dest) .. "/") then
      return nil, "could not write " .. dest
    end
    return dest

  elseif target == "ryujinx-mods" then
    -- Ryujinx: mods/contents/<title id>/<mod>/exefs|romfs. A .pchtxt only
    -- applies to the build its @nsobid names, so one folder can carry every
    -- version's patch.
    local from = dir_with(src, { "exefs", "romfs" })
    if not from then return nil, "no exefs/ or romfs/ folder in the download" end
    local tid = mod.titleId or game.titleId
    if not tid then return nil, "no titleId for this game" end
    local dest = env.ryujinx .. "/mods/contents/" .. tid:lower() .. "/" .. (mod.folder or mod.name)
    mkdir_p(dest)
    if not ok("cp -a " .. shq(from) .. "/. " .. shq(dest) .. "/") then
      return nil, "could not write " .. dest
    end
    return dest

  elseif target == "port-mods" then
    local dest = expand(mod.dest)
    if not dest then dest = env.mods .. "/" .. (mod.id or "mod") end
    mkdir_p(dest)
    if not ok("cp -a " .. shq(src) .. "/. " .. shq(dest) .. "/") then
      return nil, "could not write " .. dest
    end
    return dest

  elseif target == "rom-patch" then
    local ext = mod.patchExt or "bps"
    local found
    for _, f in ipairs(list_files(src)) do
      if ext_of(f) == ext and (not mod.patchName or basename(f):match(mod.patchName)) then
        found = f break
      end
    end
    if not found then return nil, "no ." .. ext .. " patch in the archive" end
    local destDir = env.mods .. "/" .. game_id .. "/patches"
    mkdir_p(destDir)
    local out = destDir .. "/" .. basename(found)
    if not ok("cp -f " .. shq(found) .. " " .. shq(out)) then
      return nil, "could not write " .. out
    end
    return out
  end

  return nil, "unknown target '" .. tostring(target) .. "'"
end

-- ---------------------------------------------------------------- public API

-- Download + install one mod. opts = { variant = "hd", ... }.
-- Returns the installed path (or patch path) on success, else nil, err.
function M.install(game_id, game, mod, opts)
  opts = opts or {}
  local assets, err = resolve_assets(mod, opts.variant)
  if not assets then return nil, err end

  local cache = env.mods .. "/cache/" .. game_id .. "/" .. mod.id
  mkdir_p(cache)

  local primary
  for _, a in ipairs(assets) do
    local file = cache .. "/" .. a.name
    if not exists(file) then
      log("downloading %s", a.name)
      -- Download to a .part file and only rename it into place once curl
      -- exits successfully. curl doesn't delete `-o`'s output on failure
      -- (a dropped connection, a retry exhaustion, ...), so writing
      -- straight to `file` would leave a truncated file behind that
      -- `exists(file)` sees as "cached" on the next run -- feeding a
      -- corrupt archive into extract() with a confusing error, instead of
      -- just downloading it again.
      local tmp = file .. ".part"
      if not ok(CURL .. " -fL --retry 3 --retry-delay 2 -o " .. shq(tmp) .. " " .. shq(a.url)) then
        ok("rm -f " .. shq(tmp))
        return nil, "download failed: " .. a.url
      end
      if not ok("mv -f " .. shq(tmp) .. " " .. shq(file)) then
        return nil, "could not save " .. file
      end
    else
      log("cached %s", a.name)
    end
    if a.name:match("%.001$") or a.name == assets[1].name then primary = primary or file end
  end
  if not primary then primary = cache .. "/" .. assets[1].name end

  -- `all`: a pack split into separate archives (not .001/.002 parts), each
  -- extracted over the same tree.
  local archives = { primary }
  if mod.all then
    archives = {}
    for _, a in ipairs(assets) do
      local n = a.name:match("%.(%d%d%d)$")
      if not n or n == "001" then archives[#archives + 1] = cache .. "/" .. a.name end
    end
  end
  local extractDir = cache .. "/extract"
  ok("rm -rf " .. shq(extractDir))
  for _, archive in ipairs(archives) do
    if mod.format == "raw" then -- a bare patch file, nothing to unpack
      mkdir_p(extractDir)
      if not ok("cp -f " .. shq(archive) .. " " .. shq(extractDir) .. "/") then
        return nil, "could not copy " .. basename(archive)
      end
    elseif not extract(archive, mod.format, extractDir) then
      return nil, "extraction failed for " .. basename(archive)
    end
  end

  local root = subdir(extractDir, mod.path)
  if not root then return nil, "no '" .. mod.path .. "' folder in the download" end
  local path, ierr = install_target(game_id, mod, game, root)
  ok("rm -rf " .. shq(extractDir)) -- the installed copy is what counts
  if not path then return nil, ierr end
  return path
end

-- The game's own ROM (catalogue `rom`, relative to the ROM folder), if present.
function M.own_rom(game)
  if not game.rom then return nil end
  local p = env.romRoot .. "/" .. game.rom
  if exists(p) then return p end
  return nil
end

-- Apply a patch to a copy of the user's own ROM via flips. Returns the output.
function M.apply_patch(patch, rom, out)
  if not exists(patch) then return nil, "patch not found: " .. patch end
  if not exists(rom) then return nil, "ROM not found: " .. rom end
  mkdir_p(out:match("^(.*)/[^/]+$") or ".")
  log("applying %s to %s", basename(patch), basename(rom))
  if ok("flips --apply " .. shq(patch) .. " " .. shq(rom) .. " " .. shq(out)) then
    return out
  end
  if ok("flips -a " .. shq(patch) .. " " .. shq(rom) .. " " .. shq(out)) then
    return out
  end
  return nil, "flips could not apply the patch"
end

-- Installed mods are recorded as <mods>/installed/<game>.<mod>, holding the
-- path they went to (the Emulator Settings app shows them as installed).
local function marker(game_id, mod_id)
  return env.mods .. "/installed/" .. game_id .. "." .. mod_id
end

function M.mark_installed(game_id, mod_id, path)
  mkdir_p(env.mods .. "/installed")
  local f = io.open(marker(game_id, mod_id), "w")
  if f then f:write(path, "\n"); f:close() end
end

-- The recorded install path, if the mod is recorded and that path still exists.
function M.installed(game_id, mod_id)
  local f = io.open(marker(game_id, mod_id), "r")
  if not f then return nil end
  local path = (f:read("*l") or "")
  f:close()
  if path ~= "" and exists(path) then return path end
  return nil
end

function M.init(e)
  env = e
  M.env = e
  return M
end

return M
