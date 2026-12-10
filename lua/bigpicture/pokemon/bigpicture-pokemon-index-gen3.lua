-- bigpicture-pokemon-index-gen3.lua — Gen 3 (RSE/FRLG) save reader.
-- See bigpicture-pokemon-index.lua for the dispatch table and scan loop.
--
-- A GBA flash save is two 0xE000 blocks of 14 x 4096B sections. Each section
-- footer holds: id @0x0FF4, checksum @0x0FF6, signature @0x0FF8, save index
-- @0x0FFC. Sections are stored ROTATED, so they must be re-ordered by id. The
-- live block is the signed one with the highest save index (an unwritten block
-- reads 0xFFFFFFFF, which is why the signature check has to come first).
--   section 0  = trainer info (name, TID/SID, Pokédex flags)
--   section 1  = team/items   (party count @0x0234, six 100B mons @0x0238)
--   sections 5-13 = PC boxes, concatenated into one 33744B buffer
-- Each Pokémon's 48B data block @0x20 is XOR-encrypted with (PID ^ OTID) and
-- its four 12B substructures are shuffled by PID % 24.

return function(DATA, U)
  local b, u16le, u32le = U.b, U.u16le, U.u32le
  local move_list, type_list, ability_name = U.move_list, U.type_list, U.ability_name
  local level_from_exp, gen3_gender = U.level_from_exp, U.gen3_gender

  local GEN3_SIG   = 0x08012025
  local GEN3_ORDER = {
    "GAEM","GAME","GEAM","GEMA","GMAE","GMEA","AGEM","AGME","AEGM","AEMG","AMGE","AMEG",
    "EGAM","EGMA","EAGM","EAMG","EMGA","EMAG","MGAE","MGEA","MAGE","MAEG","MEGA","MEAG",
  }

  local GEN3_CHARS = { [0x00] = " ", [0xAD] = ".", [0xAE] = "-", [0xB8] = ",", [0xBA] = "/" }
  for i = 0, 9  do GEN3_CHARS[0xA1 + i] = tostring(i) end
  for i = 0, 25 do GEN3_CHARS[0xBB + i] = string.char(0x41 + i) end
  for i = 0, 25 do GEN3_CHARS[0xD5 + i] = string.char(0x61 + i) end

  local function gen3_decode(d, off, len)
    local out = {}
    for i = 0, len - 1 do
      local c = b(d, off + i)
      if c == 0xFF then break end
      out[#out + 1] = GEN3_CHARS[c] or ""
    end
    return (table.concat(out):gsub("%s+$", ""))
  end

  -- Gen 3 stores its own species indices: 1-251 match the national dex, but the
  -- Hoenn additions at 277-411 are in a different order than the national dex —
  -- mapped via DATA.gen3IndexToDex (data/pokemon-gen3-index.lua).
  -- (A flat `si - 25` shift was used here before; it's only right for 277-300,
  -- which made everything from Nincada onward show as the wrong species.)
  local function gen3_species_to_dex(si)
    if si >= 1 and si <= 251 then return si end
    return DATA.gen3IndexToDex[si]
  end

  -- decrypt one Pokémon's 48B data block into a 0-based byte table
  local function gen3_decrypt(src, off)
    local pid  = u32le(src, off)
    local otid = u32le(src, off + 4)
    local key  = pid ~ otid
    local raw  = {}
    for i = 0, 44, 4 do
      local w = u32le(src, off + 0x20 + i) ~ key
      raw[i] = w & 0xFF; raw[i + 1] = (w >> 8) & 0xFF
      raw[i + 2] = (w >> 16) & 0xFF; raw[i + 3] = (w >> 24) & 0xFF
    end
    return pid, otid, raw
  end

  local function gen3_mon(src, off, party, game, boxname, slot)
    local pid, otid, raw = gen3_decrypt(src, off)
    if pid == 0 and otid == 0 then return nil end          -- empty slot
    local order = GEN3_ORDER[(pid % 24) + 1]
    local pos = {}
    for i = 1, 4 do pos[order:sub(i, i)] = (i - 1) * 12 end
    local g, a, e, m = pos["G"], pos["A"], pos["E"], pos["M"]
    local species = raw[g] | (raw[g + 1] << 8)
    local dex = gen3_species_to_dex(species)
    if not dex then return nil end
    local item = raw[g + 2] | (raw[g + 3] << 8)
    local exp  = raw[g + 4] | (raw[g + 5] << 8) | (raw[g + 6] << 16) | (raw[g + 7] << 24)
    local friendship = raw[g + 9]
    local level = party and b(src, off + 0x54) or level_from_exp(DATA.growthRate[dex] or 2, exp)
    if level < 1 or level > 100 then return nil end
    local tid, sid = otid & 0xFFFF, (otid >> 16) & 0xFFFF
    local shiny = (tid ~ sid ~ (pid & 0xFFFF) ~ ((pid >> 16) & 0xFFFF)) < 8
    -- Misc block: met location (1B @1), origins (2B @2: metLevel 0-6, ball 11-14,
    -- OT gender 15), IVs (4B @4: 5 bits each, ability slot bit 31)
    local metLoc  = raw[m + 1]
    local origins = raw[m + 2] | (raw[m + 3] << 8)
    local ivw = raw[m + 4] | (raw[m + 5] << 8) | (raw[m + 6] << 16) | (raw[m + 7] << 24)
    local ivs = { ivw & 31, (ivw >> 5) & 31, (ivw >> 10) & 31,
                  (ivw >> 20) & 31, (ivw >> 25) & 31, (ivw >> 15) & 31 }   -- HP,Atk,Def,SpA,SpD,Spe
    local evs = { raw[e], raw[e + 1], raw[e + 2], raw[e + 4], raw[e + 5], raw[e + 3] }
    local moves = { raw[a] | (raw[a + 1] << 8), raw[a + 2] | (raw[a + 3] << 8),
                    raw[a + 4] | (raw[a + 5] << 8), raw[a + 6] | (raw[a + 7] << 8) }
    return {
      box = boxname, slot = slot, species = dex,
      name = DATA.names[dex] or ("#" .. dex),
      nick = gen3_decode(src, off + 0x08, 10),
      level = level, gender = gen3_gender(dex, pid), shiny = shiny,
      item = (item > 0 and DATA.gen3Items[item]) or "", game = game,
      types = type_list(dex), exp = exp,
      ivs = ivs, evs = evs, moves = move_list(moves),
      ot = gen3_decode(src, off + 0x14, 7), otid = tid,
      otGender = (((origins >> 15) & 1) == 1) and "f" or "m",
      nature = DATA.natures[pid % 25] or "", ability = ability_name(dex, (ivw >> 31) & 1),
      abilityDesc = (function() local a=DATA.speciesAbilities[dex]; if not a then return "" end
          local id=(((ivw>>31)&1)==1 and a[2]~=0) and a[2] or a[1]; return DATA.abilityDesc[id] or "" end)(),
      friendship = friendship,
      metLevel = origins & 0x7F, metLoc = DATA.gen3Locations[metLoc] or "",
      ball = DATA.balls[(origins >> 11) & 0xF] or "",
      ballSlug = DATA.ballSlugs[(origins >> 11) & 0xF] or "",
    }
  end

  local function gen3_dex(d, t)
    local owned, list = 0, {}
    for i = 0, 51 do
      local byte = b(d, t + 0x28 + i)
      for bit = 0, 7 do
        local n = i * 8 + bit + 1
        if n <= 386 and (byte & (1 << bit)) ~= 0 then owned = owned + 1; list[#list + 1] = n end
      end
    end
    local seen = 0
    for i = 0, 51 do
      local byte = b(d, t + 0x5C + i)
      for bit = 0, 7 do
        if (i * 8 + bit + 1) <= 386 and (byte & (1 << bit)) ~= 0 then seen = seen + 1 end
      end
    end
    return { owned = owned, seen = seen, max = 386, ownedList = list }
  end

  local function read_gen3(d, game)
    if #d < 0x1C000 then return nil end
    -- READ-side section selection: the game alternates between the two 0xE000
    -- blocks and stamps each section with a save index, and a mid-save power
    -- cut can leave the newest copy of different sections in different blocks —
    -- so pick the newest signed copy of each section id individually rather
    -- than committing to one whole block. (The transfer tool's WRITE path still
    -- requires one fully-signed block, which is what the game itself produces.)
    local best = {}
    for _, blk in ipairs({ 0x0000, 0xE000 }) do
      for sct = 0, 13 do
        local base = blk + sct * 4096
        if u32le(d, base + 0x0FF8) == GEN3_SIG then
          local sid = u16le(d, base + 0x0FF4)
          local idx = u32le(d, base + 0x0FFC)
          if sid <= 13 and (not best[sid] or idx > best[sid].idx) then
            best[sid] = { base = base, idx = idx }
          end
        end
      end
    end
    if not best[0] or not best[1] then return nil end

    local sec = {}
    for sid = 0, 13 do
      if best[sid] then sec[sid] = best[sid].base end
    end

    local out = { trainer = gen3_decode(d, sec[0] + 0x00, 7), mons = {} }
    out.dex = gen3_dex(d, sec[0])

    -- party: RSE keeps it at section1+0x0234, FRLG at +0x0034 (verified against
    -- real FireRed + Ruby saves — reading FRLG at the RSE offset silently finds
    -- an empty party). Probe both counts, using the game name as tiebreaker.
    local pOff = (function()
      local a, b2 = u32le(d, sec[1] + 0x0234), u32le(d, sec[1] + 0x0034)
      if a <= 6 and b2 > 6 then return 0x0234 end
      if b2 <= 6 and a > 6 then return 0x0034 end
      local low = game:lower()
      if low:find("firered") or low:find("leafgreen") then return 0x0034 end
      return 0x0234
    end)()
    local pc = u32le(d, sec[1] + pOff)
    if pc > 6 then return nil end
    for i = 0, pc - 1 do
      local m = gen3_mon(d, sec[1] + pOff + 4 + i * 100, true, game, "Party", i)
      if m then out.mons[#out.mons + 1] = m end
    end

    -- PC boxes: sections 5..13 concatenated (3968B each, 2000B for 13)
    local parts = {}
    for sct = 5, 13 do
      if not sec[sct] then return out end
      local len = (sct == 13) and 2000 or 3968
      parts[#parts + 1] = d:sub(sec[sct] + 1, sec[sct] + len)
    end
    local pcbuf = table.concat(parts)
    for bx = 0, 13 do
      for i = 0, 29 do
        local m = gen3_mon(pcbuf, 4 + (bx * 30 + i) * 80, false, game, "Box " .. (bx + 1), i)
        if m then out.mons[#out.mons + 1] = m end
      end
    end
    return out
  end

  return { read_gen3 = read_gen3 }
end
