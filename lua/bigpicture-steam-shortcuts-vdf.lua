-- bigpicture-steam-shortcuts-vdf.lua — shortcuts.vdf (Valve binary KeyValues)
-- read/write, plus the CRC32-based ids Steam derives a non-Steam shortcut's
-- appid and grid-art filename from.
--
-- The format is a generic nested ordered map with three leaf types: nested
-- map (0x00), string (0x01), int32 (0x02), each map closed by 0x08. The
-- whole file is one implicit unnamed root map holding a single child key,
-- "shortcuts", itself a map keyed "0","1",... (index as string) of per-game
-- maps. Encode/decode share this recursive shape on purpose — a value this
-- script doesn't understand (an unknown key an in-Steam edit added) round-
-- trips unchanged instead of being silently dropped.
--
-- dofile'd by bigpicture-steam-shortcuts.lua — not meant to run standalone.

local M = {}

-- ── CRC32 (polynomial 0xEDB88320, the same one zlib/PNG/Steam's own id use) ──

local CRC_TABLE = {}
for i = 0, 255 do
  local c = i
  for _ = 1, 8 do
    if c & 1 == 1 then c = 0xEDB88320 ~ (c >> 1) else c = c >> 1 end
  end
  CRC_TABLE[i] = c
end

local function crc32(s)
  local crc = 0xFFFFFFFF
  for i = 1, #s do
    crc = CRC_TABLE[(crc ~ s:byte(i)) & 0xFF] ~ (crc >> 8)
  end
  return (crc ~ 0xFFFFFFFF) & 0xFFFFFFFF
end
M.crc32 = crc32

-- Steam's own non-Steam-game id: crc32 of the *quoted* Exe field value
-- immediately followed by AppName, high bit forced set. `exe` here is the
-- bare path (no quotes) — this function adds the quotes itself, so callers
-- must pass the same bare path they wrap in quotes when writing the Exe
-- field, or the two will disagree and Steam will show a different game than
-- the art was fetched for.
function M.appid(exe, name)
  return crc32('"' .. exe .. '"' .. name) | 0x80000000
end

-- The id in a shortcut's grid-art filenames ("<id>p.png", "<id>_hero.png").
-- The current library uses the 32-bit appid itself (2026-11-05: this used to
-- be the old Big Picture's 64-bit (appid << 32 | 0x02000000), which also
-- printed negative, so Steam never found any of the art).
function M.gridId(appid)
  return appid & 0xFFFFFFFF
end

-- ── Binary KeyValues encode/decode ──────────────────────────────────────────
-- A "map" is an ordered list of {key, value} pairs; value is a nested map
-- (another such list), a Lua integer, or a string.

local function writeMap(buf, map)
  for _, kv in ipairs(map) do
    local key, val = kv[1], kv[2]
    if type(val) == "table" then
      buf[#buf + 1] = "\0" .. key .. "\0"
      writeMap(buf, val)
      buf[#buf + 1] = "\8"
    elseif math.type(val) == "integer" then
      buf[#buf + 1] = "\2" .. key .. "\0" .. string.pack("<I4", val & 0xFFFFFFFF)
    else
      buf[#buf + 1] = "\1" .. key .. "\0" .. tostring(val) .. "\0"
    end
  end
end

-- shortcuts: ordered list of {indexString, entryMap} — see the module header.
function M.encode(shortcuts)
  local buf = { "\0shortcuts\0" }
  writeMap(buf, shortcuts)
  buf[#buf + 1] = "\8" -- close "shortcuts"
  buf[#buf + 1] = "\8" -- close the implicit root
  return table.concat(buf)
end

local function readMap(data, pos)
  local out = {}
  while true do
    local typ = data:byte(pos)
    if typ == nil then error("bigpicture-steam-shortcuts-vdf: truncated file at byte " .. pos) end
    pos = pos + 1
    if typ == 8 then return out, pos end
    local keyEnd = data:find("\0", pos, true)
    local key = data:sub(pos, keyEnd - 1)
    pos = keyEnd + 1
    if typ == 0 then
      local val, nextPos = readMap(data, pos)
      out[#out + 1] = { key, val }
      pos = nextPos
    elseif typ == 1 then
      local valEnd = data:find("\0", pos, true)
      out[#out + 1] = { key, data:sub(pos, valEnd - 1) }
      pos = valEnd + 1
    elseif typ == 2 then
      out[#out + 1] = { key, (string.unpack("<I4", data, pos)) }
      pos = pos + 4
    else
      error("bigpicture-steam-shortcuts-vdf: unknown field type " .. typ .. " at byte " .. (pos - 1))
    end
  end
end

-- Returns the "shortcuts" map's entry list (ordered {indexString, entryMap}
-- pairs), or {} for a missing/empty file — an unconfigured shortcuts.vdf is
-- exactly as valid as one with every ROM in it, same degradation rule every
-- other part of this flake follows.
function M.decode(data)
  if data == nil or data == "" then return {} end
  local root = readMap(data, 1)
  for _, kv in ipairs(root) do
    if kv[1] == "shortcuts" then return kv[2] end
  end
  return {}
end

-- Look up a field's value inside one entry map (linear scan — entries have
-- ~15 fields, not worth indexing).
function M.field(entry, key)
  for _, kv in ipairs(entry) do
    if kv[1] == key then return kv[2] end
  end
  return nil
end

return M
