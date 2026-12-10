-- bigpicture-pokemon-index-gen2.lua — Gen 2 (GSC) save reader.
-- See bigpicture-pokemon-index.lua for the dispatch table and scan loop.
--
-- Flat unencrypted SRAM like Gen 1, but the offsets differ between Crystal and
-- Gold/Silver, and species are stored as the national dex number directly (no
-- index table). Level lives at 0x1F for BOTH party and box entries (unlike Gen
-- 1's 0x03/0x21 split). Party/box blocks are laid out the same way as Gen 1:
--   [count][species list + 0xFF][mon data][OT names][nicknames]
-- Validated against real Crystal + Gold saves.

return function(DATA, U)
  local b, u16be = U.b, U.u16be
  local gen1_decode, move_list, type_list = U.gen1_decode, U.move_list, U.type_list

  local GEN2_LAYOUT = {
    crystal = { name = 0x200B, pcount = 0x2865, own = 0x2A27, seen = 0x2A47,
                curBoxNum = 0x2700, curBox = 0x2D10 },
    gs      = { name = 0x200B, pcount = 0x288A, own = 0x2A4C, seen = 0x2A6C,
                curBoxNum = 0x2724, curBox = 0x2D6C },
  }

  local function gen2_dex(d, L)
    local owned, list = 0, {}
    for i = 0, 31 do
      local byte = b(d, L.own + i)
      for bit = 0, 7 do
        local n = i * 8 + bit + 1
        if n <= 251 and (byte & (1 << bit)) ~= 0 then owned = owned + 1; list[#list + 1] = n end
      end
    end
    local seen = 0
    for i = 0, 31 do
      local byte = b(d, L.seen + i)
      for bit = 0, 7 do
        if (i * 8 + bit + 1) <= 251 and (byte & (1 << bit)) ~= 0 then seen = seen + 1 end
      end
    end
    return { owned = owned, seen = seen, max = 251, ownedList = list }
  end

  local function gen2_mon(d, base, nick, boxname, slot, game, ot)
    local species = b(d, base)                 -- national dex number, directly
    if species < 1 or species > 251 then return nil end
    local level = b(d, base + 0x1F)
    if level < 1 or level > 100 then return nil end
    local item = b(d, base + 0x01)
    -- DVs: 0x15 = Atk<<4 | Def, 0x16 = Spd<<4 | Spc
    local dv1, dv2 = b(d, base + 0x15), b(d, base + 0x16)
    local atk, def = (dv1 >> 4) & 0xF, dv1 & 0xF
    local spd, spc = (dv2 >> 4) & 0xF, dv2 & 0xF
    local shiny = (def == 10 and spd == 10 and spc == 10)
      and (atk == 2 or atk == 3 or atk == 6 or atk == 7
        or atk == 10 or atk == 11 or atk == 14 or atk == 15)
    -- gender comes from the Attack DV vs the species' female ratio (in eighths):
    -- female when AtkDV < ratio*2 (e.g. 50% female -> DV 0-7)
    local gr = DATA.genderRate[species]
    local gender = ""
    if gr == 0 then gender = "m"
    elseif gr == 8 then gender = "f"
    elseif gr ~= nil and gr ~= -1 then gender = (atk < gr * 2) and "f" or "m" end
    local hp = ((atk & 1) << 3) | ((def & 1) << 2) | ((spd & 1) << 1) | (spc & 1)
    -- stat experience (Gen 1/2 EV ancestor), big-endian 16-bit each
    local ehp, eatk = u16be(d, base + 0x0B), u16be(d, base + 0x0D)
    local edef, espd = u16be(d, base + 0x0F), u16be(d, base + 0x11)
    local espc = u16be(d, base + 0x13)
    return {
      box = boxname, slot = slot, species = species,
      name = DATA.names[species] or ("#" .. species),
      nick = gen1_decode(d, nick, 10),          -- Gen 2 reuses the Gen 1 charset
      level = level, gender = gender, shiny = shiny,
      item = (item > 0 and (DATA.gen2Items[item] or "")) or "", game = game,
      types = type_list(species),
      exp = b(d, base + 0x08) * 65536 + b(d, base + 0x09) * 256 + b(d, base + 0x0A),
      ivs = { hp, atk, def, spc, spc, spd },    -- Special fills SpA/SpD (Gen 2 has one)
      evs = { ehp, eatk, edef, espc, espc, espd },
      moves = move_list({ b(d, base + 0x02), b(d, base + 0x03), b(d, base + 0x04), b(d, base + 0x05) }),
      ot = ot and gen1_decode(d, ot, 10) or "", otid = u16be(d, base + 0x06), otGender = "",
      nature = "", ability = "", abilityDesc = "", friendship = b(d, base + 0x1B),
      metLevel = 0, metLoc = "", ball = "", ballSlug = "",  -- Gen 2 met data not surfaced
    }
  end

  local function gen2_read_box(d, hdr, mons, boxname, game)
    local count = b(d, hdr)
    if count == 0 or count > 20 then return end
    local dataOff = hdr + 1 + 21                -- count + 20 species + 0xFF terminator
    local otOff   = dataOff + 20 * 32           -- OT names follow the mon data
    local nickOff = otOff + 20 * 11             -- then the nicknames
    for i = 0, count - 1 do
      local m = gen2_mon(d, dataOff + i * 32, nickOff + i * 11, boxname, i, game, otOff + i * 11)
      if m then mons[#mons + 1] = m end
    end
  end

  local function read_gen2(d, game)
    local L = game:lower():find("crystal") and GEN2_LAYOUT.crystal or GEN2_LAYOUT.gs
    local pc = b(d, L.pcount)
    if pc > 6 then return nil end               -- uninitialised SRAM guard
    local pdata = L.pcount + 8                  -- count(1) + species list(6 + 0xFF)
    local pot   = pdata + 6 * 48
    local pnick = pot + 6 * 11

    local out = { trainer = gen1_decode(d, L.name, 8), mons = {} }
    out.dex = gen2_dex(d, L)
    for i = 0, pc - 1 do
      local m = gen2_mon(d, pdata + i * 48, pnick + i * 11, "Party", i, game, pot + i * 11)
      if m then out.mons[#out.mons + 1] = m end
    end
    -- same working-copy rule as Gen 1: the active box lives at curBox
    local active = b(d, L.curBoxNum) & 0x7F
    out.curBox = active + 1                             -- 1-based, for the transfer UI
    for bi = 0, 13 do
      local off
      if bi == active then off = L.curBox
      elseif bi < 7 then off = 0x4000 + bi * 0x450
      else off = 0x6000 + (bi - 7) * 0x450 end
      gen2_read_box(d, off, out.mons, "Box " .. (bi + 1), game)
    end
    return out
  end

  return { read_gen2 = read_gen2 }
end
