-- bigpicture-pegasus-scrape.lua — scrape ROM metadata/box art/video with
-- Skyscraper and export it as a Pegasus collection, per emulation platform.
--
-- Two phases per platform, both plain Skyscraper invocations: "gather" hits
-- ScreenScraper (and TheGamesDB as a second pass, filling in anything the
-- first missed) and caches results under ~/.skyscraper/cache/<platform>;
-- "export" (-f pegasus) combines that cache into
-- <ROM_DIR>/<platform>/.metadata/metadata.pegasus.txt + media, with every
-- entry's launch command set to bigpicture-retroarch — the same dispatcher
-- every other frontend here uses. modules/bigpicture/pegasus.nix points
-- Pegasus's game_dirs.txt at that .metadata folder, so nothing shows up in
-- Pegasus until this has been run at least once (see that module's own
-- header for why this is a manual, not automatic, step).
--
-- Usage: bigpicture-pegasus-scrape <platform-key>|all [--export-only]
--                                                    [--gather-only]
--
--   --export-only   rebuild the Pegasus collections from what is already in
--                   ~/.skyscraper/cache, touching no network. This is the one
--                   to run after changing artwork.xml, adding a platform, or
--                   wiping .metadata -- a full gather re-asks the scrapers for
--                   thousands of games that are already cached.
--   --gather-only   only refresh the cache, write no collection.
--   --only-missing  during gather, ask the scrapers only about files that
--                   have no cached data at all (Skyscraper's "onlymissing").
--                   This is the cheap way to close the gap the stats at the
--                   end of a run report -- a handful of unmatched ROMs out of
--                   thousands -- without re-asking for everything, which
--                   matters a lot when scraping anonymously.
--
-- Env: ROM_ROOT, BIGPICTURE_PLATFORMS
--        ("key:dir:skyscraperPlatform:label,key2:dir2:skyscraperPlatform2:label2"),
--      BIGPICTURE_RETROARCH (absolute path), SKYSCRAPER (absolute path),
--      SCREENSCRAPER_USER / SCREENSCRAPER_PASSWORD (may be empty -- scrapes
--        anonymously, which works but is far more rate-limited and single-
--        threaded), PEGASUS_VIDEOS ("1"/"0"), SKYSCRAPER_ARTWORK (artwork.xml
--        path; modules/bigpicture/pegasus.nix points it at the generated
--        /etc/skyscraper/artwork.xml).
--
-- Every Skyscraper call passes -a explicitly, gather included. Skyscraper
-- reads artwork.xml up front in *every* mode and exits immediately if it
-- cannot ("Cannot read artwork xml file ... Now exiting"), so leaving it to
-- the ~/.skyscraper/artwork.xml default means a machine that has never run
-- Skyscraper interactively -- or one whose ~/.skyscraper/artwork.xml is a
-- symlink to an /etc/skyscraper that a rebuild has since removed -- fails
-- every platform before it reaches the network.

local HOME = os.getenv("HOME") or ""
local ROM_ROOT = os.getenv("ROM_ROOT") or (HOME .. "/Games/ROMs")
local RETROARCH = os.getenv("BIGPICTURE_RETROARCH") or "/run/current-system/sw/bin/bigpicture-retroarch"
local SKYSCRAPER = os.getenv("SKYSCRAPER") or "Skyscraper"
local SS_USER = os.getenv("SCREENSCRAPER_USER") or ""
local SS_PASSWORD = os.getenv("SCREENSCRAPER_PASSWORD") or ""
local WANT_VIDEOS = os.getenv("PEGASUS_VIDEOS") == "1"
local ARTWORK = os.getenv("SKYSCRAPER_ARTWORK") or "/etc/skyscraper/artwork.xml"

-- "both" | "gather" | "export"; set from the command line further down, but
-- declared here so scrapePlatform closes over it rather than reading a global.
local MODE = "both"
local ONLY_MISSING = false

local function log(msg) io.stderr:write("bigpicture-pegasus-scrape: " .. msg .. "\n") end

local function shellQuote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- key:dir:skyscraperPlatform:label,... -> { {key=,dir=,skyPlatform=,label=}, ... }
local function parsePlatforms(spec)
  local out = {}
  for chunk in (spec or ""):gmatch("[^,]+") do
    local key, dir, skyPlatform, label = chunk:match("^([^:]+):([^:]+):([^:]+):(.+)$")
    if key then
      out[#out + 1] = { key = key, dir = dir, skyPlatform = skyPlatform, label = label }
    end
  end
  return out
end

local ALL_PLATFORMS = parsePlatforms(os.getenv("BIGPICTURE_PLATFORMS"))

-- Returns true only on a real exit status of 0. The previous version tested
-- `os.execute(cmd) ~= false`, which is never false here: Lua 5.3 returns nil
-- (not false) for a non-zero exit, so every failure read as success. That is
-- how a Skyscraper that quit on the first line of artwork.xml, for every
-- platform in a row, still finished with "done" and exit 0.
local function run(cmd)
  log("+ " .. cmd)
  local ok, how, code = os.execute(cmd)
  if ok == true and (code == nil or code == 0) then return true end
  log(("command failed (%s %s)"):format(tostring(how), tostring(code)))
  return false
end

local function gatherFlags()
  local flags = { "unattend", "nobrackets", "theinfront" }
  if WANT_VIDEOS then flags[#flags + 1] = "videos" end
  if ONLY_MISSING then flags[#flags + 1] = "onlymissing" end
  return table.concat(flags, ",")
end

local function exportFlags()
  local flags = { "unattend", "symlink", "manuals", "fanarts", "backcovers" }
  if WANT_VIDEOS then flags[#flags + 1] = "videos" end
  return table.concat(flags, ",")
end

-- true when the platform's ROM folder actually holds files. An enabled-but-
-- empty platform is normal here (the setup turns on more systems than the
-- disk has ROMs for), and running Skyscraper on one is not harmless: it
-- queries the scrapers for nothing and then writes an empty collection, which
-- Pegasus shows as a gameless system row.
local function hasRoms(dir)
  local pipe = io.popen(
    ("find %s -maxdepth 3 -type f ! -name '*.txt' -print -quit 2>/dev/null"):format(shellQuote(dir)))
  if not pipe then return true end
  local first = pipe:read("*l")
  pipe:close()
  return first ~= nil and first ~= ""
end

-- Ask the scrapers, fill ~/.skyscraper/cache. run()'s result is deliberately
-- ignored here: a source that rate-limits or times out means less art this
-- run, not a broken collection, and whatever is already cached still exports.
-- The export phase does check, because a failure there is the whole point.
local function gather(plat, romDir)
  local ssAuth = ""
  if SS_USER ~= "" then
    ssAuth = " -u " .. shellQuote(SS_USER .. ":" .. SS_PASSWORD)
  end
  run(SKYSCRAPER
    .. " -p " .. shellQuote(plat.skyPlatform)
    .. " -s screenscraper -i " .. shellQuote(romDir)
    .. ssAuth
    .. " -a " .. shellQuote(ARTWORK)
    .. " --flags " .. gatherFlags())

  -- Second pass: fills in anything ScreenScraper didn't have, without
  -- overwriting what it already found (Skyscraper's cache keeps the first
  -- source's result per field unless --refresh is passed, which this never
  -- does).
  run(SKYSCRAPER
    .. " -p " .. shellQuote(plat.skyPlatform)
    .. " -s thegamesdb -i " .. shellQuote(romDir)
    .. " -a " .. shellQuote(ARTWORK)
    .. " --flags " .. gatherFlags())
end

-- Combine the cache into a Pegasus collection. This is the phase that decides
-- what Pegasus actually shows, and it needs no network at all.
local function export(plat, romDir, outDir)
  local launchCmd = RETROARCH .. " " .. plat.key .. " {file.path}"
  local ok = run(SKYSCRAPER
    .. " -p " .. shellQuote(plat.skyPlatform)
    .. " -f pegasus -i " .. shellQuote(romDir)
    .. " -g " .. shellQuote(outDir)
    .. " -o " .. shellQuote(outDir)
    .. " -a " .. shellQuote(ARTWORK)
    .. " -e " .. shellQuote(launchCmd)
    .. " --flags " .. exportFlags())
  if not ok then
    log(plat.label .. ": export failed, see Skyscraper's own output above")
  end
  return ok
end

-- Runs the phases MODE asks for and returns true on success.
local function scrapePlatform(plat)
  local romDir = ROM_ROOT .. "/" .. plat.dir
  local outDir = romDir .. "/.metadata"

  if not hasRoms(romDir) then
    log(plat.label .. ": no ROMs in " .. romDir .. ", skipped")
    return true
  end

  log("=== " .. plat.label .. " (" .. plat.skyPlatform .. ") ===")
  os.execute("mkdir -p " .. shellQuote(outDir))

  if MODE ~= "export" then gather(plat, romDir) end
  if MODE == "gather" then return true end
  return export(plat, romDir, outDir)
end

local target = nil
for _, a in ipairs(arg) do
  if a == "--export-only" then MODE = "export"
  elseif a == "--gather-only" then MODE = "gather"
  elseif a == "--only-missing" then ONLY_MISSING = true
  elseif a:sub(1, 2) == "--" then
    log("unknown option: " .. a)
    os.exit(2)
  elseif not target then target = a end
end

if not target then
  log("usage: bigpicture-pegasus-scrape <platform-key>|all "
    .. "[--export-only] [--gather-only] [--only-missing]")
  os.exit(2)
end

if target == "all" then
  local failures = {}
  for _, plat in ipairs(ALL_PLATFORMS) do
    if not scrapePlatform(plat) then failures[#failures + 1] = plat.label end
  end
  if #failures > 0 then
    log("done, with failures: " .. table.concat(failures, ", "))
    os.exit(1)
  end
  log("done")
else
  local plat = nil
  for _, p in ipairs(ALL_PLATFORMS) do
    if p.key == target then plat = p end
  end
  if not plat then
    log("'" .. target .. "' is not an enabled emulation platform")
    os.exit(1)
  end
  if not scrapePlatform(plat) then os.exit(1) end
end
