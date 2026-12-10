#!/usr/bin/env lua
-- cemu-graphicpacks.lua — turn the declared Cemu graphic packs on in Cemu's
-- settings.xml, leaving every other setting in that file alone.
--
-- Usage: lua cemu-graphicpacks.lua <spec-file> [settings.xml]
--
-- The spec is one pack per line; a pack's presets follow it, indented:
--
--   pack <TAB> graphicPacks/BreathOfTheWild/Graphics/rules.txt
--   preset <TAB> Resolution <TAB> 2560x1440 (2K)
--   preset <TAB> Shadows <TAB> High (200%)
--   pack <TAB> graphicPacks/BreathOfTheWild/Mods/FPS++/rules.txt
--
-- (Menu settings add tags after these fields; see below.)
--
-- A `preset` line belongs to the `pack` line above it. The category may be
-- empty for a pack whose presets have no category.
--
-- Cemu matches an <Entry> to an installed pack by its rules.txt path either
-- absolute or relative to Cemu's *data* dir (GraphicPack2::
-- GetNormalizedPathString), which is why the spec carries the relative form:
-- the packs live on a store path that changes every time the pinned release
-- does, and an absolute path baked into settings.xml would go stale on the
-- next bump.
--
-- Only the <GraphicPack> element is rewritten. Cemu rewrites the entire
-- settings.xml whenever it saves, so this is a merge, not a generator:
-- window size, graphics API, game paths and account settings all survive.
-- The flip side is that packs enabled by hand in Cemu's own menu are
-- replaced by this list on the next apply -- the setup file and the
-- player's menu picks are the source of truth for which packs are on.

local specPath = arg[1]
if not specPath then
  io.stderr:write("cemu-graphicpacks: no spec given\n")
  os.exit(2)
end

local home = os.getenv("HOME") or ""
local settingsPath = arg[2]
if not settingsPath or settingsPath == "" then
  settingsPath = home .. "/.config/Cemu/settings.xml"
end

local function xmlEscape(s)
  return (tostring(s)
    :gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    :gsub('"', "&quot;"))
end

-- Menu settings (gaming/modules/emulation/menu-setting.nix) tag their lines
-- with <TAB> id <TAB> value <TAB> 1-if-default after the three fields; only
-- the lines of the player's pick (~/.local/state/couch-gaming/overrides.tsv)
-- or of the default are used. A `none` line stands in for a value that turns
-- its packs off.
local function split(line)
  local c = {}
  for field in (line .. "\t"):gmatch("([^\t]*)\t") do c[#c + 1] = field end
  return c
end

local picks = {}
do
  local state = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/couch-gaming"
  local h = io.open(state .. "/overrides.tsv", "r")
  if h then
    for line in h:lines() do
      local k, v = line:match("^([^\t]+)\t(.*)$")
      if k then picks[k] = v end
    end
    h:close()
  end
end

local lines = {}
do
  local spec = io.open(specPath, "r")
  if not spec then
    io.stderr:write("cemu-graphicpacks: cannot read spec " .. specPath .. "\n")
    os.exit(2)
  end
  for line in spec:lines() do
    if line ~= "" and line:sub(1, 1) ~= "#" then lines[#lines + 1] = split(line) end
  end
  spec:close()
end

-- Which value each menu setting uses: the pick if the spec offers it, else
-- the default.
local chosen, offered = {}, {}
for _, c in ipairs(lines) do
  local id, value = c[4], c[5]
  if id and id ~= "" then
    offered[id .. "\t" .. value] = true
    if c[6] == "1" then chosen[id] = chosen[id] or value end
  end
end
for id, value in pairs(picks) do
  if offered[id .. "\t" .. value] then chosen[id] = value end
end

-- spec -> ordered list of { path = ..., presets = { {category, preset}, ... } }
local packs = {}
do
  local current
  for _, c in ipairs(lines) do
    local kind, a, b, id = c[1], c[2] or "", c[3] or "", c[4]
    if not (id and id ~= "") or chosen[id] == c[5] then
      if kind == "pack" then
        current = { path = a, presets = {} }
        packs[#packs + 1] = current
      elseif kind == "preset" and current then
        current.presets[#current.presets + 1] = { category = a, preset = b }
      end
    end
  end
end

-- Cemu needs a settings.xml of its own to exist first; it writes one on its
-- first run. Creating a partial file here would lose the defaults Cemu fills
-- in (account, MLC path, input), so this is a no-op until then. The packs
-- themselves are already installed, so nothing is lost by waiting.
local f = io.open(settingsPath, "r")
if not f then
  print("cemu-graphicpacks: no " .. settingsPath .. " yet, skipping (run Cemu once)")
  return
end
local xml = f:read("*a")
f:close()

local entries = {}
for _, pack in ipairs(packs) do
  local parts = { ('    <Entry filename="%s">'):format(xmlEscape(pack.path)) }
  for _, p in ipairs(pack.presets) do
    parts[#parts + 1] = "      <Preset>"
    if p.category ~= "" then
      parts[#parts + 1] = ("        <category>%s</category>"):format(xmlEscape(p.category))
    end
    parts[#parts + 1] = ("        <preset>%s</preset>"):format(xmlEscape(p.preset))
    parts[#parts + 1] = "      </Preset>"
  end
  parts[#parts + 1] = "    </Entry>"
  entries[#entries + 1] = table.concat(parts, "\n")
end

local block
if #entries == 0 then
  block = "  <GraphicPack/>"
else
  block = "  <GraphicPack>\n" .. table.concat(entries, "\n") .. "\n  </GraphicPack>"
end

-- The replacement goes through a function, not a string: a preset name like
-- "High (200%)" is data, and as a gsub replacement string its "%)" reads as a
-- capture reference -- "invalid use of '%' in replacement string".
local newBlock = function() return "\n" .. block end

local replaced
if xml:find("<GraphicPack%s*/>") then
  replaced = xml:gsub("%s*<GraphicPack%s*/>", newBlock, 1)
elseif xml:find("<GraphicPack>") then
  replaced = xml:gsub("%s*<GraphicPack>.-</GraphicPack>", newBlock, 1)
else
  io.stderr:write("cemu-graphicpacks: no <GraphicPack> element in " .. settingsPath
    .. "; leaving it alone\n")
  os.exit(1)
end

if replaced == xml then
  print("cemu-graphicpacks: already up to date")
  return
end

local out, err = io.open(settingsPath, "w")
if not out then
  io.stderr:write("cemu-graphicpacks: cannot write " .. settingsPath .. ": "
    .. tostring(err) .. "\n")
  os.exit(1)
end
out:write(replaced)
out:close()
print(("cemu-graphicpacks: enabled %d pack(s)"):format(#packs))
