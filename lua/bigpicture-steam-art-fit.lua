-- bigpicture-steam-art-fit.lua — Steam-sized artwork for every scraped ROM
-- (2026-11-05).
--
-- The scraped covers are whatever shape the box was (SNES/N64 landscape, Game
-- Boy square), and Steam stretches or crops them into its slots. This makes a
-- copy per slot at Steam's own size: the cover centred on a blurred, darkened
-- fill of itself for the portrait (600x900) and wide (920x430) capsules, and
-- the background/screenshot cropped to fill the hero (1920x620), scaled with
-- nearest-neighbour so pixel art stays sharp.
--
-- Output sits beside the scrape, <platform>/.metadata/steam/<slot>/<name>.jpg
-- (paths from bigpicture-steam-shortcuts-pegasus.lua); the shortcut sync
-- copies them into Steam's grid folder. Only missing or outdated files are
-- made, so a re-run costs seconds. Meant to run niced in the background
-- (modules/bigpicture/steam-art-fit.nix).
--
-- Env: ROM_ROOT, BIGPICTURE_PLATFORMS (as for the sync), ART_FIT_JOBS
-- (parallel jobs, default 4), MAGICK (path to magick).

local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "."
local pegasus = dofile(SELF_DIR .. "/bigpicture-steam-shortcuts-pegasus.lua")

local HOME = os.getenv("HOME") or ""
local ROM_ROOT = os.getenv("ROM_ROOT") or (HOME .. "/Games/ROMs")
local JOBS = tonumber(os.getenv("ART_FIT_JOBS") or "") or 4
local MAGICK = os.getenv("MAGICK") or "magick"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function log(msg) io.stderr:write("bigpicture-steam-art-fit: " .. msg .. "\n") end

local function mtime(path)
  local h = io.popen("stat -c %Y " .. q(path) .. " 2>/dev/null")
  local t = h and tonumber(h:read("*l") or "")
  if h then h:close() end
  return t
end

-- The blur runs on a 1/10 copy and is scaled back up: same look, a fraction
-- of the CPU of blurring at full size.
local function blurFill(src, out, size)
  local w, h = size:match("(%d+)x(%d+)")
  local small = ("%dx%d"):format(w // 10, h // 10)
  return ("%s %s -strip \\( -clone 0 -resize %s^ -gravity center -extent %s -blur 0x2 -resize %s! -fill black -colorize 35%% \\) \\( -clone 0 -resize %s \\) -delete 0 -gravity center -composite -quality 88 %s")
    :format(MAGICK, q(src), small, small, size, size, q(out))
end

local function heroFill(src, out, size)
  return ("%s %s -strip -filter point -resize %s^ -gravity center -extent %s -quality 88 %s")
    :format(MAGICK, q(src), size, size, q(out))
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local cmds, dirs, seen = {}, {}, {}
for chunk in (os.getenv("BIGPICTURE_PLATFORMS") or ""):gmatch("[^,]+") do
  local dir = chunk:match("^[^:]+:([^:]+):")
  for _, g in ipairs(dir and pegasus.games(ROM_ROOT .. "/" .. dir) or {}) do
    for _, slot in ipairs(pegasus.SLOTS) do
      if slot.fit then
        for _, kind in ipairs(slot.kinds) do
          local src = g.assets[kind]
          if src and exists(src) then
            local out = pegasus.fitted(src, slot.fit)
            if out and not seen[out] then
              seen[out] = true
              local done = mtime(out)
              if not done or done < (mtime(src) or 0) then
                dirs[out:match("^(.*)/")] = true
                local make = slot.fit == "hero" and heroFill or blurFill
                -- write to a temp name: a half-made file is never picked up
                cmds[#cmds + 1] = make(src, out .. ".part.jpg", slot.size) .. " && mv -f " .. q(out .. ".part.jpg") .. " " .. q(out)
              end
            end
            break -- first existing source wins
          end
        end
      end
    end
  end
end

for d in pairs(dirs) do os.execute("mkdir -p " .. q(d)) end
log(("%d image(s) to make, %d job(s)"):format(#cmds, JOBS))
if #cmds == 0 then return end

-- MAGICK_THREAD_LIMIT=1: parallelism comes from the jobs, not from threads
local x = io.popen("MAGICK_THREAD_LIMIT=1 xargs -0 -n1 -P " .. JOBS .. " sh -c", "w")
for _, c in ipairs(cmds) do x:write(c, "\0") end
local ok = x:close()
log(ok and "done" or "finished with errors (failed images are retried next run)")
