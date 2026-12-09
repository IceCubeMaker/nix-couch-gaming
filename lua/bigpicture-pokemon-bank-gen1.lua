-- bigpicture-pokemon-bank-gen1.lua — Gen 1 read/WRITE logic for the Pokémon bank.
-- Loaded (dofile) by bigpicture-pokemon-bank.lua. Returns a table of Gen-1
-- helpers bound to the shared helpers (U) and species data (DATA).

return function(U, DATA)
local M = {}

M.GEN1 = {
  csum = 0x3523, csumLo = 0x2598, csumHi = 0x3522,
  pCount=0x2F2C, pSpecies=0x2F2D, pData=0x2F34, pOT=0x303C, pNick=0x307E, pEntry=44,
  boxNumOff=0x284C, curBox=0x30C0, boxCap=20, boxEntry=33,
}
-- current box block layout (relative to curBox): count, species(cap+1), data, OT, nick
local GEN1 = M.GEN1
local function g1_box_offs(base)
  local dataOff = base + 1 + (GEN1.boxCap + 1)
  local otOff   = dataOff + GEN1.boxCap * GEN1.boxEntry
  local nickOff = otOff + GEN1.boxCap * 11
  return dataOff, otOff, nickOff
end

local function g1_checksum(t)
  local s = 0
  for off = GEN1.csumLo, GEN1.csumHi do s = (s + U.get(t, off)) & 0xFF end
  return (255 - s) & 0xFF
end
local function g1_fix_checksum(t) U.set(t, GEN1.csum, g1_checksum(t)) end

-- extract a normalized BOX-format Pokémon (33B data + 11 OT + 11 nick + internal)
-- from either the party or the current box, fixing the party level (0x21 -> 0x03).
local function g1_extract(t, source, slot)
  local internal, data, ot, nick
  if source == "party" then
    local n = U.get(t, GEN1.pCount); if slot >= n then return nil end
    internal = U.get(t, GEN1.pSpecies + slot)
    local d0 = GEN1.pData + slot * GEN1.pEntry
    data = {}; for i=0,GEN1.boxEntry-1 do data[i]=U.get(t, d0+i) end
    data[0x03] = U.get(t, d0 + 0x21)               -- party live level -> box level
    ot={}; for i=0,10 do ot[i]=U.get(t, GEN1.pOT + slot*11 + i) end
    nick={}; for i=0,10 do nick[i]=U.get(t, GEN1.pNick + slot*11 + i) end
  else
    local base = GEN1.curBox
    local n = U.get(t, base); if slot >= n then return nil end
    local dataOff, otOff, nickOff = g1_box_offs(base)
    internal = U.get(t, base + 1 + slot)
    data={}; for i=0,GEN1.boxEntry-1 do data[i]=U.get(t, dataOff + slot*GEN1.boxEntry + i) end
    ot={}; for i=0,10 do ot[i]=U.get(t, otOff + slot*11 + i) end
    nick={}; for i=0,10 do nick[i]=U.get(t, nickOff + slot*11 + i) end
  end
  return { internal=internal, data=data, ot=ot, nick=nick }
end

-- remove entry `slot` from the party OR current box (compacts, fixes count/list)
local function g1_remove(t, source, slot)
  if source == "party" then
    local n = U.get(t, GEN1.pCount)
    for j = slot, n-2 do
      U.set(t, GEN1.pSpecies+j, U.get(t, GEN1.pSpecies+j+1))
      U.copy_range(t, GEN1.pData+(j+1)*GEN1.pEntry, GEN1.pData+j*GEN1.pEntry, GEN1.pEntry)
      U.copy_range(t, GEN1.pOT+(j+1)*11, GEN1.pOT+j*11, 11)
      U.copy_range(t, GEN1.pNick+(j+1)*11, GEN1.pNick+j*11, 11)
    end
    U.set(t, GEN1.pCount, n-1)
    U.set(t, GEN1.pSpecies+(n-1), 0xFF)
  else
    local base=GEN1.curBox; local n=U.get(t, base)
    local dataOff, otOff, nickOff = g1_box_offs(base)
    for j = slot, n-2 do
      U.set(t, base+1+j, U.get(t, base+1+j+1))
      U.copy_range(t, dataOff+(j+1)*GEN1.boxEntry, dataOff+j*GEN1.boxEntry, GEN1.boxEntry)
      U.copy_range(t, otOff+(j+1)*11, otOff+j*11, 11)
      U.copy_range(t, nickOff+(j+1)*11, nickOff+j*11, 11)
    end
    U.set(t, base, n-1)
    U.set(t, base+1+(n-1), 0xFF)
  end
end

-- append a box-format Pokémon to the current box
local function g1_add_box(t, mon)
  local base=GEN1.curBox; local n=U.get(t, base)
  if n >= GEN1.boxCap then return false, "box full" end
  local dataOff, otOff, nickOff = g1_box_offs(base)
  U.set(t, base+1+n, mon.internal)
  U.set(t, base+1+n+1, 0xFF)
  for i=0,GEN1.boxEntry-1 do U.set(t, dataOff+n*GEN1.boxEntry+i, mon.data[i] or 0) end
  for i=0,10 do U.set(t, otOff+n*11+i, mon.ot[i] or 0) end
  for i=0,10 do U.set(t, nickOff+n*11+i, mon.nick[i] or 0) end
  U.set(t, base, n+1)
  return true
end

-- decode gen1 name bytes -> string (for display meta)
local function g1_name(bytes)
  local out={}
  for i=0,10 do local c=bytes[i] or 0x50
    if c==0x50 then break
    elseif c>=0x80 and c<=0x99 then out[#out+1]=string.char(0x41+c-0x80)
    elseif c>=0xA0 and c<=0xB9 then out[#out+1]=string.char(0x61+c-0xA0)
    elseif c>=0xF6 and c<=0xFF then out[#out+1]=string.char(0x30+c-0xF6)
    elseif c==0x7F then out[#out+1]=" " end
  end
  return table.concat(out)
end

-- count party + current-box Pokémon (for the safety diff)
local function g1_population(t)
  local ids={}
  local pn=U.get(t, GEN1.pCount)
  for i=0,pn-1 do ids[#ids+1]="p"..i..":"..U.get(t, GEN1.pSpecies+i) end
  local bn=U.get(t, GEN1.curBox)
  for i=0,bn-1 do ids[#ids+1]="b"..i..":"..U.get(t, GEN1.curBox+1+i) end
  return ids
end

M.g1_extract = g1_extract
M.g1_remove = g1_remove
M.g1_add_box = g1_add_box
M.g1_name = g1_name
M.g1_population = g1_population
M.g1_fix_checksum = g1_fix_checksum
M.g1_checksum = g1_checksum

-- ── safety wrapper ─────────────────────────────────────────────────────────
-- apply `mutate(t)` to a copy of the save; recompute checksum; VERIFY the only
-- bytes that changed are in the allowed window + checksum, that the checksum is
-- valid, and that the population changed exactly as expected; back up + atomic
-- replace on success, else abort.
local function g1_safe_write(savepath, mutate, expect_delta)
  local orig = U.read_file(savepath)
  if not orig or #orig < 0x8000 then return false, "unreadable save" end
  local t = U.to_bytes(orig)
  if U.get(t, GEN1.pCount) > 6 then return false, "save not initialised" end

  local before = g1_population(t)
  local ok, err = mutate(t)
  if not ok then return false, err end
  g1_fix_checksum(t)

  -- verify: checksum valid
  if U.get(t, GEN1.csum) ~= g1_checksum(t) then return false, "checksum mismatch (internal)" end
  -- verify: only allowed bytes changed (party block .. end of current box, + checksum)
  local winLo, winHi = GEN1.pCount, GEN1.curBox + 1122   -- party + current box block
  local out = U.from_bytes(t)
  for i = 0, #orig-1 do
    if out:byte(i+1) ~= orig:byte(i+1) then
      if not ((i >= winLo and i < winHi) or i == GEN1.csum) then
        return false, string.format("unexpected byte change at 0x%04X", i)
      end
    end
  end
  -- verify: population delta
  local after = g1_population(t)
  if #after ~= #before + expect_delta then
    return false, string.format("population delta %d, expected %d", #after-#before, expect_delta)
  end

  -- backup + atomic replace
  local stamp = os.date("%Y%m%d-%H%M%S")
  local backup = savepath .. ".bank-backup-" .. stamp
  if not U.write_file(backup, orig) then return false, "backup failed" end
  local tmp = savepath .. ".bank-tmp"
  if not U.write_file(tmp, out) then return false, "temp write failed" end
  os.rename(tmp, savepath)
  return true, backup
end

-- does the save already contain this national-dex species (party or current box)?
local function g1_has_species(t, dex)
  local pn = U.get(t, GEN1.pCount)
  for i=0,pn-1 do if DATA.gen1IndexToDex[U.get(t, GEN1.pSpecies+i)] == dex then return true end end
  local bn = U.get(t, GEN1.curBox)
  for i=0,bn-1 do if DATA.gen1IndexToDex[U.get(t, GEN1.curBox+1+i)] == dex then return true end end
  return false
end

M.g1_safe_write = g1_safe_write
M.g1_has_species = g1_has_species

return M
end
