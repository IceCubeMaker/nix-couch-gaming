-- bigpicture-pokemon-index-util.lua — shared byte/helper functions for the
-- per-generation readers in bigpicture-pokemon-index-gen*.lua. Constructed
-- with the species DATA table (from data/pokemon-species.lua) since several
-- helpers (move_list, type_list, ability_name, gen3_gender) look species info
-- up in it.

return function(DATA)
  local U = {}

  function U.json_escape(s)
    return (tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", " "))
  end

  function U.read_bytes(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local d = f:read("*a")
    f:close()
    return d
  end

  -- 0-based byte access into a Lua string
  function U.b(d, off) return d:byte(off + 1) or 0 end
  function U.u16le(d, off) return U.b(d, off) + U.b(d, off + 1) * 256 end
  function U.u32le(d, off)
    return U.b(d, off) | (U.b(d, off + 1) << 8) | (U.b(d, off + 2) << 16) | (U.b(d, off + 3) << 24)
  end
  function U.u16be(d, off) return U.b(d, off) * 256 + U.b(d, off + 1) end

  function U.popen_lines(cmd)
    local t, h = {}, io.popen(cmd)
    if not h then return t end
    for line in h:lines() do t[#t + 1] = line end
    h:close()
    return t
  end

  -- ── Gen 1 (RBY) character set → ASCII (enough for names/nicknames) ──────
  -- Reused by Gen 2 (GSC shares the same charset).
  function U.gen1_decode(d, off, len)
    local out = {}
    for i = 0, len - 1 do
      local c = U.b(d, off + i)
      if c == 0x50 or c == 0x00 then break end           -- terminator
      if c >= 0x80 and c <= 0x99 then out[#out + 1] = string.char(0x41 + c - 0x80)      -- A-Z
      elseif c >= 0xA0 and c <= 0xB9 then out[#out + 1] = string.char(0x61 + c - 0xA0)  -- a-z
      elseif c == 0x7F then out[#out + 1] = " "
      elseif c >= 0xF6 and c <= 0xFF then out[#out + 1] = string.char(0x30 + c - 0xF6)  -- 0-9
      else out[#out + 1] = "" end
    end
    return (table.concat(out):gsub("%s+$", ""))
  end

  -- experience needed at level n, per growth rate (box Pokémon store only EXP).
  -- Shared by Gen 3 and Gen 4/5 (and the main entry point's XP-bar math).
  function U.exp_for_level(rate, n)
    local n3 = n * n * n
    if rate == 3 then return (4 * n3) // 5
    elseif rate == 1 then return (5 * n3) // 4
    elseif rate == 4 then return (6 * n3) // 5 - 15 * n * n + 100 * n - 140
    elseif rate == 5 then
      if n < 50 then return (n3 * (100 - n)) // 50
      elseif n < 68 then return (n3 * (150 - n)) // 100
      elseif n < 98 then return (n3 * ((1911 - 10 * n) // 3)) // 500
      else return (n3 * (160 - n)) // 100 end
    elseif rate == 6 then
      if n < 15 then return (n3 * (((n + 1) // 3) + 24)) // 50
      elseif n < 36 then return (n3 * (n + 14)) // 50
      else return (n3 * ((n // 2) + 32)) // 50 end
    end
    return n3
  end
  function U.level_from_exp(rate, exp)
    local lvl = 1
    for n = 1, 100 do
      if U.exp_for_level(rate, n) <= exp then lvl = n else break end
    end
    return lvl
  end

  -- shared helpers for the detail fields every reader fills in
  local MOVE_CAT = { [1] = "Status", [2] = "Physical", [3] = "Special" }
  function U.move_list(ids)
    local out = {}
    for _, id in ipairs(ids) do
      if id and id > 0 then
        local mi = DATA.moveInfo[id]
        out[#out + 1] = {
          name = DATA.moves[id] or ("Move #" .. id),
          type = (mi and DATA.typeNames[mi[1]]) or "",
          power = mi and mi[2] or 0, pp = mi and mi[3] or 0, acc = mi and mi[4] or 0,
          cat = (mi and MOVE_CAT[mi[5]]) or "", desc = DATA.moveDesc[id] or "",
        }
      end
    end
    return out
  end
  function U.type_list(dex)
    local out, t = {}, DATA.speciesTypes[dex]
    if t then
      if t[1] and t[1] > 0 then out[#out + 1] = DATA.typeNames[t[1]] or "" end
      if t[2] and t[2] > 0 then out[#out + 1] = DATA.typeNames[t[2]] or "" end
    end
    return out
  end
  function U.ability_name(dex, slot)   -- slot 0/1, Gen 3+
    local a = DATA.speciesAbilities[dex]
    if not a then return "" end
    local id = (slot == 1 and a[2] ~= 0) and a[2] or a[1]
    return DATA.abilities[id] or ""
  end

  -- Gen 3+ gender from PID vs the species' female ratio (in eighths).
  -- Shared by the Gen 3 and Gen 4/5 (DS) readers.
  local GEN3_GENDER_THRESH = { [0] = 0, [1] = 31, [2] = 63, [3] = 95, [4] = 127,
                               [5] = 159, [6] = 191, [7] = 223, [8] = 254 }
  function U.gen3_gender(dex, pid)
    local gr = DATA.genderRate[dex]
    if gr == nil or gr == -1 then return "" end
    if gr == 0 then return "m" end
    if gr == 8 then return "f" end
    return ((pid & 0xFF) < (GEN3_GENDER_THRESH[gr] or 127)) and "f" or "m"
  end

  return U
end
