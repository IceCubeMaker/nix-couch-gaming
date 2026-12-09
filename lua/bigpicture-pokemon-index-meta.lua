-- bigpicture-pokemon-index-meta.lua — filename-based generation detection and
-- the supported-games table for bigpicture-pokemon-index.lua.

local M = {}

local TITLES = {
  -- MOST SPECIFIC FIRST: these are substring matches, so "heartgold" has to be
  -- tested before "gold" (and "leafgreen" before "green"), or HeartGold gets
  -- mis-detected as a Gen 2 game and parsed with the wrong reader.
  { pat = "heartgold",  gen = 4 }, { pat = "soulsilver", gen = 4 },
  { pat = "firered",    gen = 3 }, { pat = "leafgreen",  gen = 3 },
  { pat = "diamond",    gen = 4 }, { pat = "pearl",      gen = 4 }, { pat = "platinum", gen = 4 },
  { pat = "ruby",       gen = 3 }, { pat = "sapphire",   gen = 3 }, { pat = "emerald",  gen = 3 },
  { pat = "gold",       gen = 2 }, { pat = "silver",     gen = 2 }, { pat = "crystal",  gen = 2 },
  { pat = "black",      gen = 5 }, { pat = "white",      gen = 5 },
  { pat = "red",        gen = 1 }, { pat = "blue",       gen = 1 },
  { pat = "green",      gen = 1 }, { pat = "yellow",     gen = 1 },
}

function M.detect(fname)
  local low = fname:lower()
  if not low:find("pok[eé]mon") and not low:find("pokemon") then return nil end
  -- spin-offs share words with the mainline titles ("Mystery Dungeon: Red
  -- Rescue Team" would match "red") but have completely different save formats
  if low:find("mystery dungeon") or low:find("ranger") or low:find("rumble")
     or low:find("trozei") or low:find("pinball") or low:find("dash") then return nil end
  for _, t in ipairs(TITLES) do
    if low:find(t.pat, 1, true) then return t.gen end
  end
  return nil
end

-- Mainline games each implemented reader can handle. Emitted into pokemon.json
-- (filtered to gens that actually have a READER below) so the viewer's "Games"
-- tab can show what's supported and cross-reference it against the library.
M.SUPPORTED = {
  -- `key` is the distinctive substring used to match a ROM in the library;
  -- `two` separates "Black 2"/"White 2" from their originals. Longest key wins
  -- first (so HeartGold claims its ROM before plain Gold can).
  { name = "Pokémon Red",        gen = 1, system = "gb",  key = "red" },
  { name = "Pokémon Blue",       gen = 1, system = "gb",  key = "blue" },
  { name = "Pokémon Yellow",     gen = 1, system = "gb",  key = "yellow" },
  { name = "Pokémon Gold",       gen = 2, system = "gbc", key = "gold" },
  { name = "Pokémon Silver",     gen = 2, system = "gbc", key = "silver" },
  { name = "Pokémon Crystal",    gen = 2, system = "gbc", key = "crystal" },
  { name = "Pokémon Ruby",       gen = 3, system = "gba", key = "ruby" },
  { name = "Pokémon Sapphire",   gen = 3, system = "gba", key = "sapphire" },
  { name = "Pokémon Emerald",    gen = 3, system = "gba", key = "emerald" },
  { name = "Pokémon FireRed",    gen = 3, system = "gba", key = "firered" },
  { name = "Pokémon LeafGreen",  gen = 3, system = "gba", key = "leafgreen" },
  { name = "Pokémon Diamond",    gen = 4, system = "nds", key = "diamond" },
  { name = "Pokémon Pearl",      gen = 4, system = "nds", key = "pearl" },
  { name = "Pokémon Platinum",   gen = 4, system = "nds", key = "platinum" },
  { name = "Pokémon HeartGold",  gen = 4, system = "nds", key = "heartgold" },
  { name = "Pokémon SoulSilver", gen = 4, system = "nds", key = "soulsilver" },
  { name = "Pokémon Black",      gen = 5, system = "nds", key = "black" },
  { name = "Pokémon White",      gen = 5, system = "nds", key = "white" },
  { name = "Pokémon Black 2",    gen = 5, system = "nds", key = "black", two = true },
  { name = "Pokémon White 2",    gen = 5, system = "nds", key = "white", two = true },
}

-- Guard against a save landing in the wrong emulator's dir (e.g. a Game Boy
-- Yellow .srm left over under mGBA/): a gen's console family must match the
-- scan dir's system, or the save is a stray and gets skipped. Otherwise an old
-- cross-core save (a barely-started game with just the intro mon) leaks into the
-- viewer for a game whose real, correct-core save is elsewhere/empty.
--   gen 1     -> Game Boy        (system "gb")
--   gen 2     -> Game Boy Color  (system "gb" or "gbc")
--   gen 3     -> Game Boy Advance(system "gba")
--   gen 4/5   -> Nintendo DS     (system "nds")
local GEN_SYSTEMS = {
  [1] = { gb = true, gbc = true },
  [2] = { gb = true, gbc = true },
  [3] = { gba = true },
  [4] = { nds = true },
  [5] = { nds = true },
}

function M.gen_system_ok(gen, system)
  local ok = GEN_SYSTEMS[gen]
  if not ok then return true end          -- unknown gen: don't second-guess
  return ok[system] == true
end

-- pretty game name + rom stem for launch-matching
function M.game_meta(path)
  local base = path:match("([^/]+)$") or path
  local stem = base:gsub("%.[^.]+$", "")
  -- drop trailing " (USA)"-style region tags for the display name
  local name = stem:gsub("%s*%b()", ""):gsub("%s*%b[]", ""):gsub("%s+$", "")
  return name, stem
end

return M
