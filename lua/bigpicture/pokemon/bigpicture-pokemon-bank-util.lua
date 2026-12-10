-- bigpicture-pokemon-bank-util.lua — shared byte/hex/json/index helpers for the
-- Pokémon bank. Loaded (dofile) by bigpicture-pokemon-bank.lua. Returns a table.

local U = {}

-- ── byte / hex / json helpers ──────────────────────────────────────────────
U.read_file = function(p) local f=io.open(p,"rb"); if not f then return nil end local d=f:read("*a") f:close() return d end
U.write_file = function(p,d) local f=io.open(p,"wb"); if not f then return false end f:write(d) f:close() return true end
U.B = function(d,off) return d:byte(off+1) or 0 end
U.tohex = function(s) return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
U.fromhex = function(h) return (h:gsub("..", function(cc) return string.char(tonumber(cc,16)) end)) end
U.json_escape = function(s) return (tostring(s or ""):gsub("\\","\\\\"):gsub('"','\\"')) end

-- set byte at 0-based off in a byte-array table (1-based Lua)
U.to_bytes = function(str) local t={} for i=1,#str do t[i]=str:byte(i) end return t end
U.from_bytes = function(t) local c={} for i=1,#t do c[i]=string.char(t[i]) end return table.concat(c) end
U.from_bytes0 = function(t,n) local c={} for i=0,n-1 do c[#c+1]=string.char(t[i] or 0) end return table.concat(c) end
U.get = function(t,off) return t[off+1] or 0 end
U.set = function(t,off,v) t[off+1]=v & 0xFF end
U.copy_range = function(t,src,dst,len) -- move len bytes within table (0-based offs)
  if src==dst then return end
  if dst<src then for i=0,len-1 do t[dst+i+1]=t[src+i+1] end
  else for i=len-1,0,-1 do t[dst+i+1]=t[src+i+1] end end
end

-- ── bank index (very small hand JSON) ──────────────────────────────────────
-- entries stored one-per-line as JSON objects in index.json for simplicity.
U.load_index = function(INDEX)
  local d = U.read_file(INDEX)
  local out = {}
  if not d then return out end
  for line in d:gmatch("[^\n]+") do out[#out+1] = line end
  return out
end
U.entry_field = function(line, key)
  return line:match('"'..key..'":"(.-)"') or line:match('"'..key..'":(%-?%d+)')
end
U.save_index = function(INDEX, lines)
  U.write_file(INDEX, table.concat(lines, "\n") .. (#lines>0 and "\n" or ""))
end

return U
