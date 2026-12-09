-- bigpicture-pokemon-index-gen1.lua — Gen 1 (RBY) save reader.
-- See bigpicture-pokemon-index.lua for the dispatch table and scan loop.
--
-- Documented offsets (Bulbapedia "Save data structure (Gen I)" + computed,
-- self-consistent, party block ends exactly at the box region 0x30C0):
--   dex owned 0x25A3 (19B), seen 0x25B6 (19B)
--   party: count 0x2F2C, species list 0x2F2D, data 0x2F34 (44B each),
--          nicknames 0x307E (11B each)
--   current box 0x30C0; stored boxes 1-12 at 0x4000.. / 0x6000.. (20 * 33B)
-- Per-mon: species(internal) @0x00, level @0x03.

return function(DATA, U)
  local b, u16be = U.b, U.u16be
  local gen1_decode, move_list, type_list = U.gen1_decode, U.move_list, U.type_list

  local GEN1 = {
    dexOwned = 0x25A3, dexSeen = 0x25B6, dexBytes = 19,
    partyCount = 0x2F2C, partySpecies = 0x2F2D, partyData = 0x2F34,
    partyOT = 0x303C, partyNick = 0x307E,
    currentBoxNum = 0x284C,   -- which box (0-11) is currently loaded
    currentBox = 0x30C0,      -- working copy of the active box
    storedBoxes = { 0x4000, 0x4462, 0x48C4, 0x4D26, 0x5188, 0x55EA,
                    0x6000, 0x6462, 0x68C4, 0x6D26, 0x7188, 0x75EA },
  }

  local function gen1_dex(d)
    local owned, list = 0, {}
    for i = 0, GEN1.dexBytes - 1 do
      local byte = b(d, GEN1.dexOwned + i)
      for bit = 0, 7 do
        local dex = i * 8 + bit + 1
        if dex <= 151 and (byte & (1 << bit)) ~= 0 then owned = owned + 1; list[#list + 1] = dex end
      end
    end
    local seen = 0
    for i = 0, GEN1.dexBytes - 1 do
      local byte = b(d, GEN1.dexSeen + i)
      for bit = 0, 7 do
        if (i * 8 + bit + 1) <= 151 and (byte & (1 << bit)) ~= 0 then seen = seen + 1 end
      end
    end
    return { owned = owned, seen = seen, max = 151, ownedList = list }
  end

  -- one mon from a raw structure at `base`; nickname read from `nick`.
  -- `party` picks the level offset: a BOX entry keeps its level at 0x03, but a
  -- PARTY entry leaves 0x03 at zero and stores the live level at 0x21 (the
  -- "box level" vs "party level" split -- reading 0x03 for a party mon yields 0
  -- and silently drops it).
  local function gen1_mon(d, base, nick, boxname, slot, game, party, ot)
    local internal = b(d, base)
    local dex = DATA.gen1IndexToDex[internal]
    if not dex then return nil end                    -- empty slot / MissingNo
    local level = party and b(d, base + 0x21) or b(d, base + 0x03)
    if level < 1 or level > 100 then return nil end
    -- DVs: 0x1B = Atk<<4|Def, 0x1C = Spd<<4|Spc. Gen 1 has no separate SpA/SpD --
    -- one "Special" stat -- and the HP DV is derived from the other four's LSBs.
    local dv1, dv2 = b(d, base + 0x1B), b(d, base + 0x1C)
    local atk, def = (dv1 >> 4) & 0xF, dv1 & 0xF
    local spd, spc = (dv2 >> 4) & 0xF, dv2 & 0xF
    local hp = ((atk & 1) << 3) | ((def & 1) << 2) | ((spd & 1) << 1) | (spc & 1)
    -- "stat experience" (the Gen 1/2 ancestor of EVs), big-endian 16-bit each
    local ehp, eatk = u16be(d, base + 0x11), u16be(d, base + 0x13)
    local edef, espd = u16be(d, base + 0x15), u16be(d, base + 0x17)
    local espc = u16be(d, base + 0x19)
    return {
      box = boxname, slot = slot, species = dex,
      name = DATA.names[dex] or ("#" .. dex),
      nick = gen1_decode(d, nick, 10),
      level = level, gender = "", shiny = false, item = "", game = game,
      types = type_list(dex),
      exp = b(d, base + 0x0E) * 65536 + b(d, base + 0x0F) * 256 + b(d, base + 0x10),
      ivs = { hp, atk, def, spc, spc, spd },        -- Special fills both SpA/SpD
      evs = { ehp, eatk, edef, espc, espc, espd },
      moves = move_list({ b(d, base + 0x08), b(d, base + 0x09), b(d, base + 0x0A), b(d, base + 0x0B) }),
      ot = ot and gen1_decode(d, ot, 10) or "", otid = u16be(d, base + 0x0C), otGender = "",
      nature = "", ability = "", abilityDesc = "", friendship = -1,    -- none exist in Gen 1
      metLevel = 0, metLoc = "", ball = "", ballSlug = "",  -- Gen 1 records no met data
    }
  end

  local function gen1_read_box(d, hdr, mons, cap, entryLen, boxname, game)
    local count = b(d, hdr)
    if count == 0 or count > cap then return end       -- 0 or uninitialised
    -- layout: [count][species*cap + 0xFF terminator][mons][OT names][nicks]
    local dataOff = hdr + 1 + (cap + 1)
    local otOff   = dataOff + cap * entryLen            -- OT names follow the mon data
    local nickOff = otOff + cap * 11                    -- then the nicknames
    for i = 0, count - 1 do
      local m = gen1_mon(d, dataOff + i * entryLen, nickOff + i * 11, boxname, i, game, false, otOff + i * 11)
      if m then mons[#mons + 1] = m end
    end
  end

  local function read_gen1(d, game)
    -- "uninitialised SRAM" guard: a fresh/empty battery reads 0xFF everywhere,
    -- which would otherwise decode as a full Pokédex + garbage party. A real
    -- save always has a party count of 0-6.
    local pc = b(d, GEN1.partyCount)
    if pc > 6 then return nil end

    local out = { trainer = gen1_decode(d, 0x2598, 8), mons = {} }
    out.dex = gen1_dex(d)

    -- party (44-byte entries, nicknames at 0x307E)
    for i = 0, pc - 1 do
      local m = gen1_mon(d, GEN1.partyData + i * 44, GEN1.partyNick + i * 11, "Party", i, game, true,
                         GEN1.partyOT + i * 11)
      if m then out.mons[#out.mons + 1] = m end
    end
    -- boxes: the active box lives in the working copy at 0x30C0 (its stored slot
    -- may still be empty/stale until the player next switches boxes), so read the
    -- active box from there and every other box from its stored slot -- no dupes.
    local active = b(d, GEN1.currentBoxNum) & 0x7F      -- current box number, 0-11
    out.curBox = active + 1                             -- 1-based, for the transfer UI
    for bi = 0, 11 do
      local off = (bi == active) and GEN1.currentBox or GEN1.storedBoxes[bi + 1]
      gen1_read_box(d, off, out.mons, 20, 33, "Box " .. (bi + 1), game)
    end
    return out
  end

  return { read_gen1 = read_gen1 }
end
