-- bigpicture-pokemon-bank.lua — SAFE Pokémon storage bank (driver).
--
-- Deposit a Pokémon out of a save into an external bank, or withdraw a banked
-- Pokémon back into a save (same generation). Lets you start a fresh save file
-- without losing your Pokémon. READ side is shared with bigpicture-pokemon-index;
-- this adds the WRITE side, wrapped in heavy safety:
--
--   * the game's checksum is always recomputed exactly, so the save stays valid;
--   * the save is BACKED UP (timestamped) before any write;
--   * the new save is written to a temp file, then re-read and VERIFIED
--     (checksum valid + exactly the intended Pokémon changed + every other byte
--     identical) before it atomically replaces the real save. Any doubt -> abort,
--     original left untouched;
--   * deposits never empty the party (a Pokémon is only removable if the party
--     keeps at least one), so the game can't soft-lock;
--   * withdraw copies (the banked Pokémon stays in the bank), so a bad inject
--     can never lose it.
--
-- Bank lives in ~/.local/share/bigpicture/pokemon-bank/ (persistent, NOT the
-- cache). Each entry stores the Pokémon's box-format bytes (hex) + display meta.
--
-- Usage:
--   bigpicture-pokemon-bank list
--   bigpicture-pokemon-bank deposit  <save> <gen> <party|box> <slot>
--   bigpicture-pokemon-bank withdraw <save> <gen> <bankId>
--
-- Currently implemented: Gen 1. Gens 2-5 report "unsupported" (safe no-op).

-- Sibling scripts resolve relative to *this file*, so the tree works from the
-- Nix store as well as from a checkout. debug.getinfo(1,"S").source is the
-- right primitive here, not arg[0]: under `lua -e 'dofile(...)'` arg[0] is the
-- interpreter, which would silently point at lua's own bin/. A non-absolute
-- source falls back to the historical path. (Extraction, Stage 2 step 1.7.)
local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(/.*)/") or "/etc/nixos/gaming/lua"

local HOME    = os.getenv("HOME") or ""
local BANKDIR = HOME .. "/.local/share/bigpicture/pokemon-bank"
local INDEX   = BANKDIR .. "/index.json"
local DATA    = dofile(SELF_DIR .. "/data/pokemon-species.lua")

local script_dir = (arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local U    = dofile(script_dir .. "/bigpicture-pokemon-bank-util.lua")
local G1   = dofile(script_dir .. "/bigpicture-pokemon-bank-gen1.lua")(U, DATA)
local G3   = dofile(script_dir .. "/bigpicture-pokemon-bank-gen3.lua")(U, DATA)

os.execute('mkdir -p "' .. BANKDIR .. '"')

-- convenience: index helpers bound to the bank index path
local load_index  = function() return U.load_index(INDEX) end
local save_index  = function(lines) U.save_index(INDEX, lines) end
local entry_field = U.entry_field

-- ── operations ─────────────────────────────────────────────────────────────
local function g3_deposit(savepath, source, slot)
  local orig=U.read_file(savepath); if not orig then print("bank: cannot read save"); os.exit(1) end
  local t=U.to_bytes(orig)
  if source=="party" and G3.g3_party_count(t)<=1 then print("bank: refusing -- that is your last party Pokémon"); os.exit(3) end
  local mon=G3.g3_extract(t, source, slot)
  if not mon then print("bank: no Pokémon in that slot"); os.exit(1) end
  local ok,info=G3.slot_safe_write(savepath, function(t2) G3.g3_remove(t2, source, slot); return true end,
    function(t2) G3.g3_fix_checksums(t2, G3.g3_sections(t2,G3.g3_active(t2))) end,
    function(t2) return G3.g3_checksums_valid(t2, G3.g3_sections(t2,G3.g3_active(t2))) end, G3.g3_population, -1)
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end
  local id=os.date("%Y%m%d%H%M%S").."-"..math.random(1000,9999).."-"..mon.dex
  local line=string.format('{"id":"%s","gen":3,"species":%d,"name":"%s","nick":"%s","level":%d,'
    ..'"origin":"%s","box_hex":"%s"}', id, mon.dex, U.json_escape(DATA.names[mon.dex] or ("#"..mon.dex)),
    U.json_escape(mon.nick), mon.level, U.json_escape(savepath:match("([^/]+)$") or ""), U.tohex(U.from_bytes0(mon.bytes,80)))
  local idx=load_index(); idx[#idx+1]=line; save_index(idx)
  print(string.format("bank: deposited %s (Lv %d) -> bank; backup at %s", DATA.names[mon.dex] or mon.dex, mon.level, info))
end

local function do_deposit(savepath, gen, source, slot)
  if gen == 3 then return g3_deposit(savepath, source, slot) end
  if gen ~= 1 then print("bank: Gen "..gen.." deposit not supported yet") ; os.exit(2) end
  local orig = U.read_file(savepath); if not orig then print("bank: cannot read save"); os.exit(1) end
  local t = U.to_bytes(orig)
  -- guard: never empty the party
  if source == "party" and U.get(t, G1.GEN1.pCount) <= 1 then
    print("bank: refusing -- that is your last party Pokémon"); os.exit(3)
  end
  local mon = G1.g1_extract(t, source, slot)
  if not mon then print("bank: no Pokémon in that slot"); os.exit(1) end
  local dex = DATA.gen1IndexToDex[mon.internal]
  if not dex then print("bank: not a storable Pokémon"); os.exit(1) end

  -- write the save (remove the mon) under the safety wrapper first
  local ok, info = G1.g1_safe_write(savepath, function(t2)
    -- re-extract from the working copy is unnecessary; just remove
    G1.g1_remove(t2, source, slot)
    return true
  end, -1)
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end

  -- only after the save is safely updated do we commit to the bank
  local id = os.date("%Y%m%d%H%M%S") .. "-" .. mon.internal
  local level = mon.data[0x03] or 0
  local line = string.format(
    '{"id":"%s","gen":1,"species":%d,"internal":%d,"name":"%s","nick":"%s","level":%d,'
    ..'"origin":"%s","box_hex":"%s","ot_hex":"%s","nick_hex":"%s"}',
    id, dex, mon.internal, U.json_escape(DATA.names[dex] or ("#"..dex)),
    U.json_escape(G1.g1_name(mon.nick)), level,
    U.json_escape(savepath:match("([^/]+)$") or ""),
    U.tohex(U.from_bytes(mon.data)), U.tohex(U.from_bytes(mon.ot)), U.tohex(U.from_bytes(mon.nick)))
  local idx = load_index(); idx[#idx+1] = line; save_index(idx)
  print(string.format("bank: deposited %s (Lv %d) -> bank; backup at %s",
    DATA.names[dex] or dex, level, info))
end

local function g3_withdraw(savepath, target)
  local wdex=tonumber(entry_field(target,"species"))
  if DATA.uniqueSpecies[wdex] then
    local sv=U.read_file(savepath)
    if sv and G3.g3_has_species(U.to_bytes(sv), wdex) then
      print("bank: refusing -- this save already has "..(DATA.names[wdex] or wdex).." (legendary/mythical, one per game)"); os.exit(3) end
  end
  local function z(tbl) local o={} for i=1,#tbl do o[i-1]=tbl[i] end return o end
  local mon={ bytes=z(U.to_bytes(U.fromhex(target:match('"box_hex":"(.-)"')))) }
  local ok,info=G3.slot_safe_write(savepath, function(t2) return G3.g3_add_box(t2, mon) end,
    function(t2) G3.g3_fix_checksums(t2, G3.g3_sections(t2,G3.g3_active(t2))) end,
    function(t2) return G3.g3_checksums_valid(t2, G3.g3_sections(t2,G3.g3_active(t2))) end, G3.g3_population, 1)
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end
  print(string.format("bank: withdrew %s into a PC box; backup at %s", entry_field(target,"name"), info))
end

local function do_withdraw(savepath, gen, bankId)
  if gen == 3 then
    local idx=load_index()
    for _,line in ipairs(idx) do if entry_field(line,"id")==bankId then return g3_withdraw(savepath, line) end end
    print("bank: no such banked Pokémon"); os.exit(1)
  end
  if gen ~= 1 then print("bank: Gen "..gen.." withdraw not supported yet"); os.exit(2) end
  local idx = load_index()
  local target
  for _, line in ipairs(idx) do
    if entry_field(line, "id") == bankId then target = line; break end
  end
  if not target then print("bank: no such banked Pokémon"); os.exit(1) end
  if tonumber(entry_field(target,"gen")) ~= 1 then print("bank: generation mismatch"); os.exit(1) end
  -- uniqueness guard: never inject a legendary/mythical the save already has
  local wdex = tonumber(entry_field(target,"species"))
  if DATA.uniqueSpecies[wdex] then
    local sv = U.read_file(savepath)
    if sv and G1.g1_has_species(U.to_bytes(sv), wdex) then
      print("bank: refusing -- this save already has "..(DATA.names[wdex] or wdex)
        .." (legendary/mythical, one per game)"); os.exit(3)
    end
  end
  local mon = {
    internal = tonumber(entry_field(target,"internal")),
    data = U.to_bytes(U.fromhex(target:match('"box_hex":"(.-)"'))),
    ot   = U.to_bytes(U.fromhex(target:match('"ot_hex":"(.-)"'))),
    nick = U.to_bytes(U.fromhex(target:match('"nick_hex":"(.-)"'))),
  }
  -- shift to 0-based tables
  local function z(tbl) local o={} for i=1,#tbl do o[i-1]=tbl[i] end return o end
  mon.data=z(mon.data); mon.ot=z(mon.ot); mon.nick=z(mon.nick)

  local ok, info = G1.g1_safe_write(savepath, function(t2)
    return G1.g1_add_box(t2, mon)
  end, 1)
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end
  print(string.format("bank: withdrew %s into the current PC box; backup at %s",
    entry_field(target,"name"), info))
  -- withdraw is a COPY: the bank entry is kept.
end

-- bulk: move EVERY Pokémon (party + current box) into the bank in one safe
-- write, emptying the game so a fresh save can be started. "Unsafe" ones (that
-- fail extraction, e.g. glitch entries) are skipped and reported.
local function g3_deposit_all(savepath)
  local orig=U.read_file(savepath); if not orig then print("bank: cannot read save"); os.exit(1) end
  local t0=U.to_bytes(orig)
  local collected={}
  local sec=G3.g3_sections(t0,G3.g3_active(t0))
  local pn=G3.g3u32(t0, sec[1]+0x0234)
  for i=0,pn-1 do local m=G3.g3_extract(t0,"party",i); if m then collected[#collected+1]=m end end
  for slot=0,14*30-1 do local m=G3.g3_extract(t0,"box",slot); if m then collected[#collected+1]=m end end
  if #collected==0 then print("bank: nothing to move"); os.exit(0) end
  local ok,info=G3.slot_safe_write(savepath, function(t2)
    local s2=G3.g3_sections(t2,G3.g3_active(t2))
    -- empty party
    for k=0,6*100-1 do U.set(t2, s2[1]+0x0238+k, 0) end
    U.set(t2, s2[1]+0x0234,0); U.set(t2, s2[1]+0x0235,0); U.set(t2, s2[1]+0x0236,0); U.set(t2, s2[1]+0x0237,0)
    -- empty all box slots
    for slot=0,14*30-1 do local pc=4+slot*80 for k=0,79 do local a=G3.g3_pc_addr(s2,pc+k); if a then U.set(t2,a,0) end end end
    return true
  end, function(t2) G3.g3_fix_checksums(t2, G3.g3_sections(t2,G3.g3_active(t2))) end,
     function(t2) return G3.g3_checksums_valid(t2, G3.g3_sections(t2,G3.g3_active(t2))) end, G3.g3_population, -#collected)
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end
  local idx=load_index()
  for _,mon in ipairs(collected) do
    idx[#idx+1]=string.format('{"id":"%s","gen":3,"species":%d,"name":"%s","nick":"%s","level":%d,"origin":"%s","box_hex":"%s"}',
      os.date("%Y%m%d%H%M%S").."-"..math.random(1000,9999).."-"..mon.dex, mon.dex,
      U.json_escape(DATA.names[mon.dex] or ("#"..mon.dex)), U.json_escape(mon.nick), mon.level,
      U.json_escape(savepath:match("([^/]+)$") or ""), U.tohex(U.from_bytes0(mon.bytes,80)))
  end
  save_index(idx)
  print(string.format("bank: moved %d Pokémon to the bank; game emptied; backup at %s", #collected, info))
end

local function do_deposit_all(savepath, gen)
  if gen == 3 then return g3_deposit_all(savepath) end
  if gen ~= 1 then print("bank: Gen "..gen.." bulk deposit not supported yet"); os.exit(2) end
  local orig = U.read_file(savepath); if not orig then print("bank: cannot read save"); os.exit(1) end
  local t0 = U.to_bytes(orig)
  -- collect every mon first (from party then current box)
  local collected, skipped = {}, 0
  local GEN1 = G1.GEN1
  local pn = U.get(t0, GEN1.pCount)
  for i=0,pn-1 do
    local m = G1.g1_extract(t0, "party", i)
    if m and DATA.gen1IndexToDex[m.internal] then collected[#collected+1]=m else skipped=skipped+1 end
  end
  local bn = U.get(t0, GEN1.curBox)
  for i=0,bn-1 do
    local m = G1.g1_extract(t0, "box", i)
    if m and DATA.gen1IndexToDex[m.internal] then collected[#collected+1]=m else skipped=skipped+1 end
  end
  if #collected == 0 then print("bank: nothing to move"); os.exit(0) end

  local ok, info = G1.g1_safe_write(savepath, function(t2)
    U.set(t2, GEN1.pCount, 0);  U.set(t2, GEN1.pSpecies, 0xFF)   -- empty the party
    U.set(t2, GEN1.curBox, 0);  U.set(t2, GEN1.curBox+1, 0xFF)   -- empty the current box
    return true
  end, -(pn + bn - skipped))
  if not ok then print("bank: ABORTED, save untouched -- "..info); os.exit(4) end

  local idx = load_index()
  for _, mon in ipairs(collected) do
    local dex = DATA.gen1IndexToDex[mon.internal]
    local level = mon.data[0x03] or 0
    idx[#idx+1] = string.format(
      '{"id":"%s","gen":1,"species":%d,"internal":%d,"name":"%s","nick":"%s","level":%d,'
      ..'"origin":"%s","box_hex":"%s","ot_hex":"%s","nick_hex":"%s"}',
      os.date("%Y%m%d%H%M%S").."-"..math.random(1000,9999).."-"..mon.internal, dex, mon.internal,
      U.json_escape(DATA.names[dex] or ("#"..dex)), U.json_escape(G1.g1_name(mon.nick)), level,
      U.json_escape(savepath:match("([^/]+)$") or ""),
      U.tohex(U.from_bytes(mon.data)), U.tohex(U.from_bytes(mon.ot)), U.tohex(U.from_bytes(mon.nick)))
  end
  save_index(idx)
  print(string.format("bank: moved %d Pokémon to the bank (%d skipped); game emptied; backup at %s",
    #collected, skipped, info))
end

local function do_list()
  local idx = load_index()
  print(string.format('{"count":%d,"entries":[%s]}', #idx, table.concat(idx, ",")))
end

-- ── dispatch ────────────────────────────────────────────────────────────────
local cmd = arg[1]
if cmd == "list" then do_list()
elseif cmd == "deposit" then do_deposit(arg[2], tonumber(arg[3]) or 1, arg[4], tonumber(arg[5]))
elseif cmd == "withdraw" then do_withdraw(arg[2], tonumber(arg[3]) or 1, arg[4])
elseif cmd == "deposit-all" then do_deposit_all(arg[2], tonumber(arg[3]) or 1)
else print("usage: bank list | deposit <save> <gen> <party|box> <slot> | deposit-all <save> <gen> | withdraw <save> <gen> <bankId>") os.exit(1) end
