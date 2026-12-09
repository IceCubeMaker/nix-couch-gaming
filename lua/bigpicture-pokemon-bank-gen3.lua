-- bigpicture-pokemon-bank-gen3.lua — Gen 3 read/WRITE logic for the Pokémon bank.
-- Loaded (dofile) by bigpicture-pokemon-bank.lua. Returns a table of Gen-3
-- helpers bound to the shared helpers (U) and species data (DATA).
--
-- Gen 3 fixed box slots: empty = PID 0; Pokémon bytes are self-contained, so
-- deposit = zero a slot, withdraw = fill an empty slot, + recompute the affected
-- section checksums. Party is a compact list in section 1.

return function(U, DATA)
local M = {}

local G3_SIG = 0x08012025
local G3_SIZES = {[0]=3884,[1]=3968,[2]=3968,[3]=3968,[4]=3848,[5]=3968,[6]=3968,
                  [7]=3968,[8]=3968,[9]=3968,[10]=3968,[11]=3968,[12]=3968,[13]=2000}
local G3_ORDER = {"GAEM","GAME","GEAM","GEMA","GMAE","GMEA","AGEM","AGME","AEGM","AEMG","AMGE","AMEG",
                  "EGAM","EGMA","EAGM","EAMG","EMGA","EMAG","MGAE","MGEA","MAGE","MAEG","MEGA","MEAG"}
local G3_CHARS = { [0x00]=" ", [0xAE]="-", [0xBA]="/" }
for i=0,9  do G3_CHARS[0xA1+i]=tostring(i) end
for i=0,25 do G3_CHARS[0xBB+i]=string.char(0x41+i) end
for i=0,25 do G3_CHARS[0xD5+i]=string.char(0x61+i) end

local function g3u16(t,o) return U.get(t,o)|(U.get(t,o+1)<<8) end
local function g3u32(t,o) return U.get(t,o)|(U.get(t,o+1)<<8)|(U.get(t,o+2)<<16)|(U.get(t,o+3)<<24) end

-- Gen 3 experience-per-level (same curves as the reader) for box-mon levels
local function g3_exp_for_level(rate,n)
  local n3=n*n*n
  if rate==3 then return (4*n3)//5
  elseif rate==1 then return (5*n3)//4
  elseif rate==4 then return (6*n3)//5 - 15*n*n + 100*n - 140
  elseif rate==5 then
    if n<50 then return (n3*(100-n))//50 elseif n<68 then return (n3*(150-n))//100
    elseif n<98 then return (n3*((1911-10*n)//3))//500 else return (n3*(160-n))//100 end
  elseif rate==6 then
    if n<15 then return (n3*(((n+1)//3)+24))//50 elseif n<36 then return (n3*(n+14))//50
    else return (n3*((n//2)+32))//50 end
  end
  return n3
end
local function g3_level_from_exp(rate,exp)
  local lvl=1; for n=1,100 do if g3_exp_for_level(rate,n)<=exp then lvl=n else break end end; return lvl
end

local function g3_active(t)
  local best,bi=nil,-1
  for _,blk in ipairs({0,0xE000}) do
    local ok=0
    for sct=0,13 do if g3u32(t,blk+sct*4096+0x0FF8)==G3_SIG then ok=ok+1 end end
    if ok==14 then local idx=g3u32(t,blk+0x0FFC); if idx>bi then best,bi=blk,idx end end
  end
  return best
end
local function g3_sections(t,blk)
  local sec={}
  for sct=0,13 do sec[g3u16(t,blk+sct*4096+0x0FF4)]=blk+sct*4096 end
  return sec
end
local function g3_fix_checksums(t,sec)
  for id=0,13 do
    local base,acc=sec[id],0
    for i=0,G3_SIZES[id]-1,4 do acc=(acc+g3u32(t,base+i))&0xFFFFFFFF end
    local c=((acc>>16)+(acc&0xFFFF))&0xFFFF
    U.set(t,base+0x0FF6,c&0xFF); U.set(t,base+0x0FF7,(c>>8)&0xFF)
  end
end
local function g3_checksums_valid(t,sec)
  for id=0,13 do
    local base,acc=sec[id],0
    for i=0,G3_SIZES[id]-1,4 do acc=(acc+g3u32(t,base+i))&0xFFFFFFFF end
    local c=((acc>>16)+(acc&0xFFFF))&0xFFFF
    if g3u16(t,base+0x0FF6)~=c then return false end
  end
  return true
end

-- logical PC-buffer offset (0..33743) -> physical save offset (spans sections 5-13)
local function g3_pc_addr(sec,pcoff)
  local acc=0
  for id=5,13 do local sz=G3_SIZES[id]
    if pcoff<acc+sz then return sec[id]+(pcoff-acc) end
    acc=acc+sz end
  return nil
end

-- read the raw N bytes of a mon at a physical base (returns 0-based byte table)
local function g3_read_bytes(t, addr_of, n)
  local o={} for i=0,n-1 do o[i]=U.get(t, addr_of(i)) end return o
end
-- decode species(dex)/level/nick from an 80-byte box structure (bytes(i) accessor)
local function g3_decode_meta(bytes)
  local function ri(i) return bytes[i] or 0 end
  local pid = ri(0)|(ri(1)<<8)|(ri(2)<<16)|(ri(3)<<24)
  local otid= ri(4)|(ri(5)<<8)|(ri(6)<<16)|(ri(7)<<24)
  if pid==0 and otid==0 then return nil end
  local key=pid ~ otid
  local raw={}
  for i=0,44,4 do
    local w=(ri(0x20+i)|(ri(0x20+i+1)<<8)|(ri(0x20+i+2)<<16)|(ri(0x20+i+3)<<24)) ~ key
    raw[i]=w&0xFF; raw[i+1]=(w>>8)&0xFF; raw[i+2]=(w>>16)&0xFF; raw[i+3]=(w>>24)&0xFF
  end
  local order=G3_ORDER[(pid%24)+1]
  local g=(order:find("G")-1)*12
  local species=raw[g]|(raw[g+1]<<8)
  -- Hoenn internal order ≠ national order (was a flat -25, wrong past 300):
  local dex = (species>=1 and species<=251) and species
           or DATA.gen3IndexToDex[species]
  if not dex then return nil end
  local exp=raw[g+4]|(raw[g+5]<<8)|(raw[g+6]<<16)|(raw[g+7]<<24)
  local level=g3_level_from_exp(DATA.growthRate[dex] or 2, exp)
  local nick={} for i=0,9 do local c=ri(8+i); if c==0xFF then break end nick[#nick+1]=G3_CHARS[c] or "" end
  return dex, level, table.concat(nick)
end

-- population: sorted species-dex multiset across party + all box slots
local function g3_population(t)
  local sec=g3_sections(t, g3_active(t)); local out={}
  local pn=g3u32(t, sec[1]+0x0234)
  for i=0,pn-1 do
    local base=sec[1]+0x0238+i*100
    local d=g3_decode_meta(g3_read_bytes(t, function(k) return base+k end, 80))
    if d then out[#out+1]=d end
  end
  for slot=0,14*30-1 do
    local pcoff=4+slot*80
    local d=g3_decode_meta(g3_read_bytes(t, function(k) return g3_pc_addr(sec,pcoff+k) end, 80))
    if d then out[#out+1]=d end
  end
  table.sort(out); return out
end
local function g3_has_species(t, dex)
  for _,d in ipairs(g3_population(t)) do if d==dex then return true end end
  return false
end

-- extract a box-format (80B) Pokémon from party slot or box slot
local function g3_extract(t, source, slot)
  local sec=g3_sections(t, g3_active(t))
  local bytes
  if source=="party" then
    local n=g3u32(t, sec[1]+0x0234); if slot>=n then return nil end
    local base=sec[1]+0x0238+slot*100
    bytes=g3_read_bytes(t, function(k) return base+k end, 80)
  else
    local pcoff=4+slot*80
    bytes=g3_read_bytes(t, function(k) return g3_pc_addr(sec,pcoff+k) end, 80)
  end
  local dex,level,nick=g3_decode_meta(bytes)
  if not dex then return nil end
  return { bytes=bytes, dex=dex, level=level, nick=nick }
end
local function g3_remove(t, source, slot)
  local sec=g3_sections(t, g3_active(t))
  if source=="party" then
    local n=g3u32(t, sec[1]+0x0234)
    for j=slot,n-2 do
      local dst=sec[1]+0x0238+j*100; local src=sec[1]+0x0238+(j+1)*100
      for k=0,99 do U.set(t,dst+k,U.get(t,src+k)) end
    end
    for k=0,99 do U.set(t, sec[1]+0x0238+(n-1)*100+k, 0) end   -- zero the vacated slot
    U.set(t, sec[1]+0x0234, (n-1)&0xFF); U.set(t, sec[1]+0x0235,0); U.set(t, sec[1]+0x0236,0); U.set(t, sec[1]+0x0237,0)
  else
    local pcoff=4+slot*80
    for k=0,79 do local a=g3_pc_addr(sec,pcoff+k); if a then U.set(t,a,0) end end
  end
end
local function g3_first_empty_box(t)
  local sec=g3_sections(t, g3_active(t))
  for slot=0,14*30-1 do
    local pcoff=4+slot*80
    local pid=U.get(t,g3_pc_addr(sec,pcoff))|(U.get(t,g3_pc_addr(sec,pcoff+1))<<8)
      |(U.get(t,g3_pc_addr(sec,pcoff+2))<<16)|(U.get(t,g3_pc_addr(sec,pcoff+3))<<24)
    if pid==0 then return slot end
  end
  return nil
end
local function g3_add_box(t, mon)
  local sec=g3_sections(t, g3_active(t))
  local slot=g3_first_empty_box(t)
  if not slot then return false,"all boxes full" end
  local pcoff=4+slot*80
  for k=0,79 do local a=g3_pc_addr(sec,pcoff+k); if a then U.set(t, a, mon.bytes[k] or 0) end end
  return true
end
local function g3_party_count(t) local sec=g3_sections(t,g3_active(t)); return g3u32(t,sec[1]+0x0234) end

M.g3_extract = g3_extract
M.g3_remove = g3_remove
M.g3_add_box = g3_add_box
M.g3_population = g3_population
M.g3_has_species = g3_has_species
M.g3_party_count = g3_party_count
M.g3_fix_checksums = g3_fix_checksums
M.g3_checksums_valid = g3_checksums_valid
M.g3_sections = g3_sections
M.g3_active = g3_active
M.g3_pc_addr = g3_pc_addr
M.g3u32 = g3u32

-- generic safe write for slot-based gens (Gen 3/4/5): apply mutate, recompute
-- checksums, then VERIFY (all checksums valid + species population changed by
-- exactly `delta`) before backing up + atomically replacing.
local function slot_safe_write(savepath, mutate, fix, valid, pop, delta)
  local orig = U.read_file(savepath); if not orig or #orig < 0x8000 then return false,"unreadable save" end
  local t = U.to_bytes(orig)
  local before = pop(t)
  local ok,err = mutate(t); if not ok then return false, err end
  fix(t)
  if not valid(t) then return false, "checksum invalid after write" end
  local after = pop(t)
  if #after ~= #before + delta then
    return false, string.format("population delta %d, expected %d", #after-#before, delta) end
  local stamp=os.date("%Y%m%d-%H%M%S")
  local backup=savepath..".bank-backup-"..stamp
  if not U.write_file(backup, orig) then return false,"backup failed" end
  local out=U.from_bytes(t)
  U.write_file(savepath..".bank-tmp", out); os.rename(savepath..".bank-tmp", savepath)
  return true, backup
end
M.slot_safe_write = slot_safe_write

return M
end
