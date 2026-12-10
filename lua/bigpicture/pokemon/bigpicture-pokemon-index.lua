-- bigpicture-pokemon-index.lua — builds pokemon.json for the big picture
-- Pokémon viewer (see shell.qml's pokemonPanel / openPokemon). READ-ONLY: it
-- only ever reads emulator save files, never writes them.
--
-- Scans RetroArch + Dolphin save folders for Pokémon saves, parses the party +
-- PC boxes (species, nickname, level, gender, shiny, held item) and the
-- Pokédex owned/seen flags, grouped per game, and writes:
--   ~/.cache/bigpicture/pokemon.json
--
-- Save formats are parsed from their documented layouts (Bulbapedia / veekun /
-- PKHeX). Per-generation readers live in sibling
-- bigpicture-pokemon-index-gen*.lua modules, loaded below via dofile; this
-- file is just the dispatch table, directory scan, and JSON emit.

-- Sibling scripts resolve relative to *this file*, so the tree works from the
-- Nix store as well as from a checkout. debug.getinfo(1,"S").source is the
-- right primitive here, not arg[0]: under `lua -e 'dofile(...)'` arg[0] is the
-- interpreter, which would silently point at lua's own bin/. A non-absolute
-- source falls back to the historical path. (Extraction, Stage 2 step 1.7.)
local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "/etc/nixos/gaming/lua"

local HOME = os.getenv("HOME") or ""
local OUT  = HOME .. "/.cache/bigpicture/pokemon.json"
local DATA = dofile(SELF_DIR .. "/data/pokemon-species.lua")

os.execute('mkdir -p "' .. HOME .. '/.cache/bigpicture"')

local script_dir = (arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local U = dofile(script_dir .. "/bigpicture-pokemon-index-util.lua")(DATA)
local GEN1 = dofile(script_dir .. "/bigpicture-pokemon-index-gen1.lua")(DATA, U)
local GEN2 = dofile(script_dir .. "/bigpicture-pokemon-index-gen2.lua")(DATA, U)
local GEN3 = dofile(script_dir .. "/bigpicture-pokemon-index-gen3.lua")(DATA, U)
local GEN45 = dofile(script_dir .. "/bigpicture-pokemon-index-gen45.lua")(DATA, U)
local META = dofile(script_dir .. "/bigpicture-pokemon-index-meta.lua")

local json_escape, read_bytes, popen_lines = U.json_escape, U.read_bytes, U.popen_lines
local exp_for_level = U.exp_for_level

-- ── scan ────────────────────────────────────────────────────────────────────
-- Scan each emulator's own save path. modules/emulation/emulation.nix moves those dirs
-- under the configured save root (gaming.emulation.saveDir) and leaves a
-- symlink behind, and older setups symlink them elsewhere (e.g. the synced
-- game-saves-backup); either way the emulator path resolves to wherever the
-- saves really live. Only one path per emulator is scanned, so a save
-- reachable through a symlink cannot be counted twice.
local RA = HOME .. "/.config/retroarch/saves"
local SCAN = {
  { dir = RA .. "/Gambatte", system = "gb" },
  { dir = RA .. "/mGBA",     system = "gba" },
  { dir = RA .. "/DeSmuME",  system = "nds" },
  { dir = HOME .. "/.local/share/dolphin-emu/GBA/Saves", system = "gba" },
}

local READERS = {
  [1] = GEN1.read_gen1,
  [2] = GEN2.read_gen2,
  [3] = GEN3.read_gen3,
  [4] = GEN45.read_gen4,
  [5] = GEN45.read_gen5,
}

local games = {}
for _, s in ipairs(SCAN) do
  for _, path in ipairs(popen_lines(
    'find -H "' .. s.dir .. '" -maxdepth 1 -type f \\( -iname "*.srm" -o -iname "*.sav" -o -iname "*.dsv" \\) 2>/dev/null')) do
    local gen = META.detect(path)
    local reader = gen and READERS[gen]
    if reader and META.gen_system_ok(gen, s.system) then
      local d = read_bytes(path)
      if d then
        local name, stem = META.game_meta(path)
        local parsed = reader(d, name)
        if parsed then
          parsed.file = path; parsed.name = name; parsed.gen = gen
          parsed.system = s.system; parsed.romName = stem
          games[#games + 1] = parsed
        end
      end
    end
  end
end

-- national aggregate: caught in ANY game
local nationalMax, ownedSet = 151, {}
for _, g in ipairs(games) do
  if g.dex and g.dex.max > nationalMax then nationalMax = g.dex.max end
  for _, dex in ipairs(g.dex and g.dex.ownedList or {}) do ownedSet[dex] = true end
end
local nationalOwned = {}
for dex in pairs(ownedSet) do nationalOwned[#nationalOwned + 1] = dex end
table.sort(nationalOwned)

-- ── emit JSON ────────────────────────────────────────────────────────────────
local function arr_num(t) return "[" .. table.concat(t, ",") .. "]" end

local gparts = {}
local totalMons = 0
for _, g in ipairs(games) do
  totalMons = totalMons + #g.mons
  local mparts = {}
  for _, m in ipairs(g.mons) do
    -- progress to the next level from the current EXP (using the species'
    -- growth curve). Level 100 -> full bar, 0 to next.
    local _rate = DATA.growthRate[m.species] or 2
    local _cur  = exp_for_level(_rate, m.level)
    local _next = (m.level < 100) and exp_for_level(_rate, m.level + 1) or _cur
    local _span = _next - _cur
    local _into = (m.exp or 0) - _cur
    local expToNext = (m.level < 100) and math.max(0, _next - (m.exp or 0)) or 0
    local expPct = (m.level >= 100 or _span <= 0) and 1.0
                   or math.max(0, math.min(1, _into / _span))
    local mv = {}
    for _, mm in ipairs(m.moves or {}) do
      mv[#mv + 1] = string.format(
        '{"n":"%s","ty":"%s","pw":%d,"cat":"%s","pp":%d,"acc":%d,"desc":"%s"}',
        json_escape(mm.name), json_escape(mm.type), mm.power, json_escape(mm.cat),
        mm.pp, mm.acc, json_escape(mm.desc))
    end
    local ty = {}
    for _, tnm in ipairs(m.types or {}) do ty[#ty + 1] = '"' .. json_escape(tnm) .. '"' end
    local function stats(t)
      if not t then return "[]" end
      return "[" .. table.concat(t, ",") .. "]"
    end
    mparts[#mparts + 1] = string.format(
      '{"box":"%s","slot":%d,"species":%d,"name":"%s","nick":"%s","level":%d,"gender":"%s","shiny":%s,"item":"%s",'
      .. '"types":[%s],"exp":%d,"ivs":%s,"evs":%s,"moves":[%s],"ot":"%s","otid":%d,"otGender":"%s",'
      .. '"nature":"%s","ability":"%s","abilityDesc":"%s","friendship":%d,"metLevel":%d,"metLoc":"%s","ball":"%s","ballSlug":"%s","expToNext":%d,"expPct":%s}',
      json_escape(m.box), m.slot, m.species, json_escape(m.name), json_escape(m.nick),
      m.level, m.gender, tostring(m.shiny), json_escape(m.item),
      table.concat(ty, ","), m.exp or 0, stats(m.ivs), stats(m.evs), table.concat(mv, ","),
      json_escape(m.ot or ""), m.otid or 0, m.otGender or "",
      json_escape(m.nature or ""), json_escape(m.ability or ""), json_escape(m.abilityDesc or ""), m.friendship or -1,
      m.metLevel or 0, json_escape(m.metLoc or ""), json_escape(m.ball or ""), json_escape(m.ballSlug or ""),
      expToNext, string.format("%.4f", expPct))
  end
  gparts[#gparts + 1] = string.format(
    '{"name":"%s","gen":%d,"system":"%s","romName":"%s","file":"%s","trainer":"%s","curBox":%d,'
    .. '"dex":{"owned":%d,"seen":%d,"max":%d,"ownedList":%s},"mons":[%s]}',
    json_escape(g.name), g.gen, json_escape(g.system), json_escape(g.romName),
    json_escape(g.file or ""), json_escape(g.trainer or ""), g.curBox or 0,
    g.dex.owned, g.dex.seen, g.dex.max, arr_num(g.dex.ownedList),
    table.concat(mparts, ","))
end

-- only advertise games whose generation actually has a reader wired up
local sparts = {}
for _, g in ipairs(META.SUPPORTED) do
  if READERS[g.gen] then
    sparts[#sparts + 1] = string.format('{"name":"%s","gen":%d,"system":"%s","key":"%s","two":%s}',
      json_escape(g.name), g.gen, json_escape(g.system), json_escape(g.key), tostring(g.two == true))
  end
end

local json = string.format(
  '{"generated":%d,"total":%d,"national":{"max":%d,"owned":%s},"supported":[%s],"games":[%s]}',
  os.time(), totalMons, nationalMax, arr_num(nationalOwned),
  table.concat(sparts, ","), table.concat(gparts, ","))

local tmp = OUT .. ".tmp"
local f = io.open(tmp, "w")
if f then
  f:write(json); f:close(); os.rename(tmp, OUT)
  print(string.format("bigpicture-pokemon-index: %d Pokémon across %d game(s), national dex %d/%d",
    totalMons, #games, #nationalOwned, nationalMax))
else
  io.stderr:write("bigpicture-pokemon-index: cannot write " .. OUT .. "\n")
  os.exit(1)
end
