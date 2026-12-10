-- bigpicture-steam-shortcuts.lua — one Steam library shortcut per ROM.
--
-- Turns every file under an enabled emulation platform's ROM folder into a
-- Steam "non-Steam game" entry, launched through bigpicture-retroarch (the
-- exact dispatcher gaming/bigpicture/emulator-launch.nix already installs and the
-- TUI already calls) so a ROM opened from real Steam Big Picture runs
-- through the identical emulator-selection logic as everywhere else in this
-- flake — one launch path, not two that can quietly drift apart.
--
-- Refuses to touch shortcuts.vdf while Steam is running: Steam keeps its own
-- in-memory copy and overwrites the file with it on exit, so an edit made
-- while Steam is up is silently lost the moment Steam next closes. Safe call
-- sites are therefore: before Steam starts (console mode's ExecStartPre in
-- modules/console/console.nix), or the fallback timer catching up
-- ROMs added while a previous session's Steam was running.
--
-- Games come from each platform's scraped Pegasus metadata when it has one
-- (bigpicture-steam-shortcuts-pegasus.lua: ROMs in subfolders, local art),
-- plus any top-level ROM file it doesn't list.
--
-- Entries this script owns are tagged "bigpicture-rom" so a re-run can
-- replace exactly its own entries and leave anything added by hand alone.
--
-- Env: ROM_ROOT, BIGPICTURE_PLATFORMS ("key:dir:label,key2:dir2:label2"),
-- BIGPICTURE_RETROARCH (absolute path), STEAMGRIDDB_API_KEY (may be empty),
-- BIGPICTURE_HIDE_EXT (optional: "key:ext,ext key2:ext", file types of a
-- platform that get no tile),
-- BIGPICTURE_CURL (absolute path), BIGPICTURE_APPS (optional: one non-ROM
-- shortcut per line, "title<TAB>exe<TAB>launch options<TAB>label<TAB>art dir",
-- the art dir optional),
-- BIGPICTURE_ROM_OVERRIDES (optional: one per line,
-- "platform<TAB>rom file<TAB>exe<TAB>launch options<TAB>label"): that ROM's
-- tile launches `exe` instead of the platform emulator (a native recomp/port
-- of one game).

local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "."
local vdf = dofile(SELF_DIR .. "/bigpicture-steam-shortcuts-vdf.lua")
local art = dofile(SELF_DIR .. "/bigpicture-steam-shortcuts-art.lua")
local pegasus = dofile(SELF_DIR .. "/bigpicture-steam-shortcuts-pegasus.lua")

local HOME = os.getenv("HOME") or ""
local ROM_ROOT = os.getenv("ROM_ROOT") or (HOME .. "/Games/ROMs")
local RETROARCH = os.getenv("BIGPICTURE_RETROARCH") or "/run/current-system/sw/bin/bigpicture-retroarch"
local API_KEY = os.getenv("STEAMGRIDDB_API_KEY") or ""
local MANAGED_TAG = "bigpicture-rom"

local function log(msg) io.stderr:write("bigpicture-steam-shortcuts: " .. msg .. "\n") end

local function shellQuote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function steamIsRunning()
  local h = io.popen("pgrep -x steam >/dev/null 2>&1; echo $?")
  if not h then return false end
  local code = h:read("*l")
  h:close()
  return code == "0"
end

-- Non-numeric userdata entries ("0", anon/deauthorized placeholders) and
-- steam's own bookkeeping folders are never a real profile.
local function findUserdataDir()
  local base = HOME .. "/.local/share/Steam/userdata"
  local h = io.popen("ls -1 " .. shellQuote(base) .. " 2>/dev/null")
  if not h then return nil end
  local best, bestMtime = nil, -1
  for id in h:lines() do
    if id:match("^%d+$") and id ~= "0" then
      local statH = io.popen("stat -c %Y " .. shellQuote(base .. "/" .. id) .. " 2>/dev/null")
      local mtime = tonumber(statH and statH:read("*l") or "0") or 0
      if statH then statH:close() end
      if mtime > bestMtime then best, bestMtime = id, mtime end
    end
  end
  h:close()
  if not best then return nil end
  return base .. "/" .. best
end

-- key:dir:label,key2:dir2:label2 -> { {key=,dir=,label=}, ... }
local function parsePlatforms(spec)
  local out = {}
  for chunk in (spec or ""):gmatch("[^,]+") do
    local key, dir, label = chunk:match("^([^:]+):([^:]+):(.+)$")
    if key then out[#out + 1] = { key = key, dir = dir, label = label } end
  end
  return out
end

-- "title\texe\targs\tlabel" lines -> { {title=,exe=,args=,label=}, ... }
local function parseApps(spec)
  local out = {}
  for line in (spec or ""):gmatch("[^\n]+") do
    local title, exe, args, label, artDir = line:match("^([^\t]+)\t([^\t]+)\t([^\t]*)\t([^\t]*)\t?([^\t]*)$")
    if title then out[#out + 1] = { title = title, exe = exe, args = args, label = label, art = artDir } end
  end
  return out
end

-- "platform\trom file\texe\targs\tlabel" lines ->
-- overrides["platform/rom file"] = { exe =, args =, label = }
local function parseOverrides(spec)
  local out = {}
  for line in (spec or ""):gmatch("[^\n]+") do
    local plat, file, exe, args, label = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]*)\t?([^\t]*)$")
    if plat then out[plat .. "/" .. file] = { exe = exe, args = args, label = label } end
  end
  return out
end

local OVERRIDES = parseOverrides(os.getenv("BIGPICTURE_ROM_OVERRIDES"))

-- A denylist rather than an allowlist: ROM extensions span dozens of
-- platforms (including none at all, for headerless dumps), where sidecar
-- junk a platform folder collects is a short, stable list.
local SKIP_EXT = {
  txt = true, nfo = true, xml = true, dat = true, db = true,
  jpg = true, jpeg = true, png = true, srm = true, state = true,
  sav = true, sgm = true, auto = true,
}

-- Per platform key, the extensions (lower case) whose files get no tile.
local HIDE_EXT = {}
for key, exts in (os.getenv("BIGPICTURE_HIDE_EXT") or ""):gmatch("([^%s:]+):(%S+)") do
  HIDE_EXT[key] = {}
  for e in exts:gmatch("[^,]+") do HIDE_EXT[key][e:lower()] = true end
end

local function hidden(platform, path)
  local h = HIDE_EXT[platform.key]
  return h ~= nil and h[(path:match("%.([%w]+)$") or ""):lower()] == true
end

-- Hand-picked art (assets/game-art/library.tsv, BIGPICTURE_ART_LIBRARY): it
-- wins over the local scrape and every download. Rows are
-- "platform<TAB>tile title<TAB>slot<TAB>file"; apps use platform "app".
local LIBRARY = os.getenv("BIGPICTURE_ART_LIBRARY") or ""
local LIBRARY_SLOT = { portrait = "p", wide = "", hero = "_hero", logo = "_logo" }

local function loadLibrary()
  local lib = {}
  local f = LIBRARY ~= "" and io.open(LIBRARY .. "/library.tsv", "r")
  if not f then return lib end
  for line in f:lines() do
    local plat, title, slot, file = line:match("^([^#\t][^\t]*)\t([^\t]+)\t([^\t]+)\t([^\t]+)$")
    if plat and LIBRARY_SLOT[slot] then
      local key = plat .. "\t" .. title:lower()
      lib[key] = lib[key] or {}
      table.insert(lib[key], { slot = slot, file = LIBRARY .. "/" .. file })
    end
  end
  f:close()
  return lib
end

-- Shell commands copying a tile's library art over whatever is in the grid.
local function libraryArt(lib, platform, title, gridId, gridDir, cmds)
  for _, a in ipairs(lib[platform .. "\t" .. title:lower()] or {}) do
    local ext = a.file:match("%.(%w+)$") or "png"
    local base = gridDir .. "/" .. gridId .. LIBRARY_SLOT[a.slot]
    local dest, other = base .. "." .. ext, base .. (ext == "png" and ".jpg" or ".png")
    cmds[#cmds + 1] = ("cmp -s %s %s || { rm -f %s; install -m 644 %s %s.tmp && mv -f %s.tmp %s; }")
      :format(shellQuote(a.file), shellQuote(dest), shellQuote(other), shellQuote(a.file),
        shellQuote(dest), shellQuote(dest), shellQuote(dest))
  end
end

local function listRoms(dir)
  local out = {}
  local h = io.popen("find " .. shellQuote(dir) .. " -maxdepth 1 -type f 2>/dev/null")
  if not h then return out end
  for path in h:lines() do
    local ext = (path:match("%.([%w]+)$") or ""):lower()
    -- dot-files are transfers in progress (rsync's ".name.XXXXXX", rom-send's
    -- .part): a tile for one pointed at a file that is gone once it lands
    local hiddenFile = (path:match("([^/]+)$") or ""):sub(1, 1) == "."
    if not SKIP_EXT[ext] and ext ~= "part" and not hiddenFile then out[#out + 1] = path end
  end
  h:close()
  table.sort(out)
  return out
end

-- "Chrono_Trigger (USA) [!].sfc" -> "Chrono Trigger". Falls back to the
-- unstripped, extension-less name for the rare file that strips to nothing
-- (e.g. a disc literally named "(Disc 1).bin").
local function titleFromFilename(path)
  local raw = (path:match("([^/]+)$") or path):gsub("%.[%w]+$", "")
  local cleaned = raw:gsub("%b()", ""):gsub("%b[]", "")
  cleaned = cleaned:gsub("[_%.]", " ")
  cleaned = cleaned:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if cleaned ~= "" then return cleaned end
  return raw:gsub("[_%.]", " ")
end

-- Double-quoted argv-style escaping for Steam's LaunchOptions field — not
-- Lua's string.format("%q"), whose escapes (\ddd, backslash-newline) are
-- Lua source syntax, not a shape any non-Lua parser is expected to read.
local function quoteArg(s)
  return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

local function buildEntry(exe, launchOptions, title, label, icon)
  local appid = vdf.appid(exe, title)
  return {
    appid = appid,
    title = title,
    entry = {
      { "appid", appid },
      { "AppName", title },
      { "Exe", '"' .. exe .. '"' },
      { "StartDir", '"' .. (exe:match("^(.*)/") or "/") .. '"' },
      { "icon", icon or "" },
      { "ShortcutPath", "" },
      { "LaunchOptions", launchOptions },
      { "IsHidden", 0 },
      { "AllowDesktopConfig", 1 },
      { "AllowOverlay", 1 },
      { "OpenVR", 0 },
      { "Devkit", 0 },
      { "DevkitGameID", "" },
      { "DevkitOverrideAppID", 0 },
      { "LastPlayTime", 0 },
      { "FlatpakAppID", "" },
      { "tags", { { "0", MANAGED_TAG }, { "1", label } } },
    },
  }
end

local function entryHasTag(entry, tag)
  local tags = vdf.field(entry, "tags")
  if type(tags) ~= "table" then return false end
  for _, kv in ipairs(tags) do
    if kv[2] == tag then return true end
  end
  return false
end

-- mtimes of everything a run reads (platform folders, their metadata files,
-- scraped and Steam-fitted art folders) plus the settings and this script's
-- own path, which changes with every rebuild of it. One stat call, so it is
-- cheap even on a cold HDD where the full scan takes seconds.
local function inputSignature()
  local args = {}
  for _, p in ipairs(parsePlatforms(os.getenv("BIGPICTURE_PLATFORMS"))) do
    local d = shellQuote(ROM_ROOT .. "/" .. p.dir)
    args[#args + 1] = ("%s %s/metadata.pegasus.txt %s/.metadata %s/.metadata/* %s/.metadata/steam/*")
      :format(d, d, d, d, d)
  end
  local h = io.popen("stat -c '%n %Y' -- " .. table.concat(args, " ") .. " 2>/dev/null")
  local stats = h and h:read("*a") or ""
  if h then h:close() end
  return table.concat({ SELF_DIR, ROM_ROOT, RETROARCH, os.getenv("BIGPICTURE_PLATFORMS") or "",
    os.getenv("BIGPICTURE_APPS") or "", os.getenv("BIGPICTURE_HIDE_EXT") or "",
    os.getenv("BIGPICTURE_ROM_OVERRIDES") or "", LIBRARY, stats }, "\n")
end

-- --if-changed (used right before Steam starts, where every second shows):
-- skip when nothing changed since the last full run. The run after Steam
-- quits and the timer always do the full sync.
local IF_CHANGED = arg[1] == "--if-changed"

local function main()
  if steamIsRunning() then
    log("Steam is running — skipping (shortcuts.vdf would be overwritten on its next exit anyway)")
    return
  end

  local userdataDir = findUserdataDir()
  if not userdataDir then
    log("no Steam userdata profile found under ~/.local/share/Steam/userdata — has Steam been run once yet?")
    return
  end

  local configDir = userdataDir .. "/config"
  local gridDir = configDir .. "/grid"
  os.execute("mkdir -p " .. shellQuote(gridDir))

  local vdfPath = configDir .. "/shortcuts.vdf"
  local f = io.open(vdfPath, "rb")
  local existing = f and f:read("*a") or nil
  if f then f:close() end

  local sigPath = configDir .. "/shortcuts.bigpicture-sig"
  local sig = inputSignature()
  if IF_CHANGED and existing and existing:find(MANAGED_TAG, 1, true) then
    local sf = io.open(sigPath, "rb")
    local old = sf and sf:read("*a")
    if sf then sf:close() end
    if old == sig then
      log("no ROM or art changes since the last sync — skipping")
      return
    end
  end

  local decodeOk, oldEntries = pcall(vdf.decode, existing)
  if not decodeOk then
    log("could not parse existing shortcuts.vdf (" .. tostring(oldEntries) .. ") — leaving it untouched")
    return
  end
  local kept = {}
  for _, kv in ipairs(oldEntries) do
    if not entryHasTag(kv[2], MANAGED_TAG) then kept[#kept + 1] = kv end
  end

  local platforms = parsePlatforms(os.getenv("BIGPICTURE_PLATFORMS"))
  local built, titles = {}, {}
  local apps = parseApps(os.getenv("BIGPICTURE_APPS"))
  for _, app in ipairs(apps) do titles[app.title] = true end -- a ROM never takes an app's name
  -- Steam needs distinct names (the shortcut id is a hash of exe + name):
  -- a clash gets the platform, then the raw name ("Tetris (Game Boy)").
  local function uniqueTitle(raw, platform, fromFile)
    local clean = fromFile and titleFromFilename(raw .. ".x")
      or raw:gsub("%b()", ""):gsub("%b[]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if clean == "" then clean = raw end
    for _, t in ipairs({ clean, clean .. " (" .. platform.label .. ")", raw .. " (" .. platform.label .. ")" }) do
      if not titles[t] then titles[t] = true return t end
    end
    local n = 2
    while titles[clean .. " " .. n] do n = n + 1 end
    titles[clean .. " " .. n] = true
    return clean .. " " .. n
  end
  for _, platform in ipairs(platforms) do
    local dir = ROM_ROOT .. "/" .. platform.dir
    local listed = {}
    for _, g in ipairs(pegasus.games(dir) or {}) do
      listed[g.path] = true
      if not hidden(platform, g.path) then
        built[#built + 1] = { path = g.path, platform = platform, assets = g.assets,
          title = uniqueTitle(g.title, platform) }
      end
    end
    for _, path in ipairs(listRoms(dir)) do
      if not listed[path] and not hidden(platform, path) then
        local raw = (path:match("([^/]+)$") or path):gsub("%.[%w]+$", "")
        built[#built + 1] = { path = path, platform = platform, assets = {},
          title = uniqueTitle(raw, platform, true) }
      end
    end
  end

  local final = {}
  for _, kv in ipairs(kept) do final[#final + 1] = kv end
  local links = {}
  local library, picked = loadLibrary(), {}
  for _, rom in ipairs(built) do
    local file = rom.path:match("([^/]+)$") or rom.path
    local ov = OVERRIDES[rom.platform.key .. "/" .. file]
    local exe, args, label
    if ov then
      exe, args = ov.exe, ov.args
      label = ov.label ~= "" and ov.label or rom.platform.label
    else
      exe, args, label = RETROARCH, rom.platform.key .. " " .. quoteArg(rom.path), rom.platform.label
    end
    local e = buildEntry(exe, args, rom.title, label)
    final[#final + 1] = { "", e.entry } -- index placeholder, fixed up below
    rom.gridId = vdf.gridId(e.appid)
    rom.name = e.title
    pegasus.linkArt(rom.assets, rom.gridId, gridDir, links, shellQuote)
    libraryArt(library, rom.platform.key, rom.name, rom.gridId, gridDir, picked)
  end
  for _, app in ipairs(apps) do
    -- the icon is the copy in the grid folder, not the store path
    local gridId = vdf.gridId(vdf.appid(app.exe, app.title))
    local icon = app.art ~= "" and art.install(app.art, gridId, gridDir) or nil
    local e = buildEntry(app.exe, app.args, app.title, app.label, icon)
    final[#final + 1] = { "", e.entry }
    if app.art == "" then
      art.fetch(app.title, gridId, gridDir, API_KEY)
      art.wideFromHero(gridId, gridDir)
    end
    libraryArt(library, "app", app.title, gridId, gridDir, picked)
  end
  -- after the scrape links, so a pick replaces what they put there
  for _, c in ipairs(picked) do links[#links + 1] = c end
  -- one shell for all the links (thousands of games), run from a file: a
  -- shell reading a ~20 MB script from a pipe reads it a byte at a time
  -- (~9 s per run, which delayed Steam at every login)
  local linkScript = os.tmpname()
  local lf = io.open(linkScript, "w")
  if lf then
    lf:write(table.concat(links, "\n"), "\n"); lf:close()
    os.execute("/run/current-system/sw/bin/sh " .. shellQuote(linkScript))
  end
  os.remove(linkScript)
  -- download only what the local scrape didn't cover (fetch skips any
  -- game that already has a portrait)
  for _, rom in ipairs(built) do
    art.fetch(rom.name, rom.gridId, gridDir, API_KEY, rom.platform.key, rom.path)
  end
  -- re-index sequentially now that the final order (kept + new) is fixed
  for i, kv in ipairs(final) do kv[1] = tostring(i - 1) end

  if existing then
    local bakF = io.open(vdfPath .. ".bak", "wb")
    if bakF then bakF:write(existing); bakF:close() end
  end

  local out = io.open(vdfPath, "wb")
  if not out then
    log("could not open " .. vdfPath .. " for writing")
    return
  end
  out:write(vdf.encode(final))
  out:close()
  -- taken before the scan, so a change made during this run still counts
  local sf = io.open(sigPath, "wb")
  if sf then sf:write(sig); sf:close() end

  log(("wrote %d ROM and %d app shortcut(s), kept %d existing entry(ies) -> %s")
    :format(#built, #apps, #kept, vdfPath))
end

main()
