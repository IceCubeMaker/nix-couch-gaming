-- bigpicture-pokemon-index-gen45.lua — Gen 4/5 (DS) save readers.
-- See bigpicture-pokemon-index.lua for the dispatch table and scan loop.
--
-- Gen 4 and Gen 5 share one Pokémon structure (136B box / 236B party in Gen 4,
-- 220B party in Gen 5): PID @0x00, checksum @0x06, then four 32B blocks @0x08
-- that are BOTH encrypted and shuffled. Decryption is an LCRNG seeded with the
-- checksum (seed = seed*0x41C64E6D + 0x6073; each 16-bit word ^= seed >> 16);
-- the block order is (PID >> 13) & 31, mod 24. Species are national dex numbers
-- directly. Level is derived from EXP (the party-only stat block is separately
-- encrypted, and EXP is authoritative anyway).
-- Validated against real Platinum, HeartGold, Black and Black 2 saves.

return function(DATA, U)
  local b, u16le, u32le = U.b, U.u16le, U.u32le
  local move_list, type_list = U.move_list, U.type_list
  local level_from_exp, gen3_gender = U.level_from_exp, U.gen3_gender

  local DS_ORDER = {
    "ABCD","ABDC","ACBD","ACDB","ADBC","ADCB","BACD","BADC","BCAD","BCDA","BDAC","BDCA",
    "CABD","CADB","CBAD","CBDA","CDAB","CDBA","DABC","DACB","DBAC","DBCA","DCAB","DCBA",
  }

  local function ds_decrypt(d, off)
    local pid  = u32le(d, off)
    local seed = u16le(d, off + 6)          -- checksum seeds the PRNG
    local raw  = {}
    for i = 0, 126, 2 do
      seed = (seed * 0x41C64E6D + 0x6073) & 0xFFFFFFFF
      local w = u16le(d, off + 8 + i) ~ ((seed >> 16) & 0xFFFF)
      raw[i] = w & 0xFF; raw[i + 1] = (w >> 8) & 0xFF
    end
    local order = DS_ORDER[((pid >> 13) & 31) % 24 + 1]
    local pos = {}
    for i = 1, 4 do pos[order:sub(i, i)] = (i - 1) * 32 end
    return pid, raw, pos
  end

  -- Gen 4 uses a proprietary 2-byte table; Gen 5 stores plain UTF-16.
  local function gen4_decode(raw, base, len)
    local out = {}
    for i = 0, len - 2, 2 do
      local c = (raw[base + i] or 0) | ((raw[base + i + 1] or 0) << 8)
      if c == 0xFFFF or c == 0 then break end
      if c >= 0x0121 and c <= 0x012A then out[#out + 1] = string.char(0x30 + c - 0x0121)
      elseif c >= 0x012B and c <= 0x0144 then out[#out + 1] = string.char(0x41 + c - 0x012B)
      elseif c >= 0x0145 and c <= 0x015E then out[#out + 1] = string.char(0x61 + c - 0x0145)
      elseif c == 0x0002 then out[#out + 1] = " "
      else out[#out + 1] = "" end
    end
    return (table.concat(out):gsub("%s+$", ""))
  end
  local function gen5_decode(raw, base, len)
    local out = {}
    for i = 0, len - 2, 2 do
      local c = (raw[base + i] or 0) | ((raw[base + i + 1] or 0) << 8)
      if c == 0xFFFF or c == 0 then break end
      if c >= 32 and c < 127 then out[#out + 1] = string.char(c) else out[#out + 1] = "" end
    end
    return (table.concat(out):gsub("%s+$", ""))
  end

  local function ds_mon(d, off, gen, game, boxname, slot)
    local pid, raw, pos = ds_decrypt(d, off)
    local A, B, C, D = pos["A"], pos["B"], pos["C"], pos["D"]
    if not A or not B or not C or not D then return nil end
    local species = raw[A] | (raw[A + 1] << 8)
    local maxdex = (gen == 4) and 493 or 649
    if species < 1 or species > maxdex then return nil end
    local tid = raw[A + 4] | (raw[A + 5] << 8)
    local sid = raw[A + 6] | (raw[A + 7] << 8)
    local exp = raw[A + 8] | (raw[A + 9] << 8) | (raw[A + 10] << 16) | (raw[A + 11] << 24)
    local level = level_from_exp(DATA.growthRate[species] or 2, exp)
    if level < 1 or level > 100 then return nil end
    local shiny = (tid ~ sid ~ (pid & 0xFFFF) ~ ((pid >> 16) & 0xFFFF)) < 8
    local nick = (gen == 4) and gen4_decode(raw, C, 22) or gen5_decode(raw, C, 22)
    local otname = (gen == 4) and gen4_decode(raw, D, 16) or gen5_decode(raw, D, 16)
    -- A block: item@2, friendship@0x0C, ability id@0x0D, EVs@0x10..
    local abilId = raw[A + 0x0D]
    local evs = { raw[A + 0x10], raw[A + 0x11], raw[A + 0x12],
                  raw[A + 0x14], raw[A + 0x15], raw[A + 0x13] }   -- HP,Atk,Def,SpA,SpD,Spe
    -- B block: moves@0..6, IV word @0x10
    local moves = { raw[B] | (raw[B + 1] << 8), raw[B + 2] | (raw[B + 3] << 8),
                    raw[B + 4] | (raw[B + 5] << 8), raw[B + 6] | (raw[B + 7] << 8) }
    local ivw = raw[B + 0x10] | (raw[B + 0x11] << 8) | (raw[B + 0x12] << 16) | (raw[B + 0x13] << 24)
    local ivs = { ivw & 31, (ivw >> 5) & 31, (ivw >> 10) & 31,
                  (ivw >> 20) & 31, (ivw >> 25) & 31, (ivw >> 15) & 31 }
    -- D block: ball @0x1B, met level (bits 0-6) + OT gender (bit 7) @0x1C
    local ball = raw[D + 0x1B]
    local metByte = raw[D + 0x1C]
    return {
      box = boxname, slot = slot, species = species,
      name = DATA.names[species] or ("#" .. species),
      nick = nick, level = level, gender = gen3_gender(species, pid), shiny = shiny,
      item = "", game = game,          -- Gen 4/5 item index table not bundled
      types = type_list(species), exp = exp,
      ivs = ivs, evs = evs, moves = move_list(moves),
      ot = otname, otid = tid, otGender = (((metByte >> 7) & 1) == 1) and "f" or "m",
      nature = DATA.natures[pid % 25] or "",
      ability = DATA.abilities[abilId] or "", abilityDesc = DATA.abilityDesc[abilId] or "",
      friendship = raw[A + 0x0C],
      metLevel = metByte & 0x7F, metLoc = "",       -- DS location table not bundled yet
      ball = DATA.balls[ball] or "", ballSlug = DATA.ballSlugs[ball] or "",
    }
  end

  -- dex flags live at game-specific offsets and encode forms; rather than guess,
  -- derive "owned" from the species actually present in the party/boxes. For a
  -- living-dex style save that matches; for a partial playthrough it under-counts
  -- anything seen-but-not-kept, which is the honest, safe direction to be wrong in.
  local function ds_dex_from_mons(mons, maxdex)
    local set, list = {}, {}
    for _, m in ipairs(mons) do set[m.species] = true end
    for k in pairs(set) do list[#list + 1] = k end
    table.sort(list)
    return { owned = #list, seen = #list, max = maxdex, ownedList = list }
  end

  -- Gen 4: the general block's footer carries its own size + a magic; that's how
  -- DP / Platinum / HGSS are told apart (their block sizes differ).
  local GEN4_MAGIC = 0x20060623
  local GEN4_VARIANTS = {
    { gsize = 0xC100, pcount = 0x94, box = 0xC104 },   -- Diamond/Pearl
    { gsize = 0xCF2C, pcount = 0x9C, box = 0xCF30 },   -- Platinum
    { gsize = 0xF628, pcount = 0x94, box = 0xF700 },   -- HeartGold/SoulSilver
  }

  local function read_gen4(d, game)
    if #d < 0x40000 then return nil end
    local V
    for _, v in ipairs(GEN4_VARIANTS) do
      local tail = v.gsize - 0x0C
      if u32le(d, tail) == v.gsize and u32le(d, tail + 4) == GEN4_MAGIC then V = v break end
    end
    if not V then return nil end

    local out = { trainer = "", mons = {} }
    local pc = u32le(d, V.pcount)
    if pc <= 6 then
      for i = 0, pc - 1 do
        local m = ds_mon(d, V.pcount + 4 + i * 236, 4, game, "Party", i)
        if m then out.mons[#out.mons + 1] = m end
      end
    end
    for bx = 0, 17 do                       -- 18 boxes x 30
      for i = 0, 29 do
        local m = ds_mon(d, V.box + (bx * 30 + i) * 136, 4, game, "Box " .. (bx + 1), i)
        if m then out.mons[#out.mons + 1] = m end
      end
    end
    out.dex = ds_dex_from_mons(out.mons, 493)
    return out
  end

  -- Gen 5: one layout for BW and B2W2 alike. Boxes are NOT a contiguous slot
  -- array: each box is its own 0x1000-strided block (0xFF0 bytes of slots + a
  -- CRC16 footer), so box i slot j lives at 0x400 + i*0x1000 + j*136 — verified
  -- against a real White 2 save (the old contiguous read misparsed boxes 2+).
  local GEN5 = { pcount = 0x18E04, box = 0x400, boxStride = 0x1000 }

  local function read_gen5(d, game)
    if #d < 0x40000 then return nil end
    local out = { trainer = "", mons = {} }
    local pc = u32le(d, GEN5.pcount)
    if pc <= 6 then
      for i = 0, pc - 1 do
        local m = ds_mon(d, GEN5.pcount + 4 + i * 220, 5, game, "Party", i)
        if m then out.mons[#out.mons + 1] = m end
      end
    end
    for bx = 0, 23 do                       -- 24 boxes x 30
      for i = 0, 29 do
        local m = ds_mon(d, GEN5.box + bx * GEN5.boxStride + i * 136, 5, game, "Box " .. (bx + 1), i)
        if m then out.mons[#out.mons + 1] = m end
      end
    end
    if #out.mons == 0 then return nil end
    out.dex = ds_dex_from_mons(out.mons, 649)
    return out
  end

  return { read_gen4 = read_gen4, read_gen5 = read_gen5 }
end
