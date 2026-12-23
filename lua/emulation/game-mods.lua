#!/usr/bin/env lua
-- game-mods.lua — download and install mods for emulated games and the native
-- PC ports, without touching the ROMs themselves.
--
--   game-mods                     interactive menu (what the desktop entry runs)
--   game-mods list [game]         show the games and their available mods
--   game-mods info <game> <mod>   one mod's source, target and notes
--   game-mods install <game> <mod> [--variant hd|4k] [--rom FILE]
--   game-mods apply <patch> <rom> [out]   apply a downloaded .bps/.ips patch
--   game-mods where               show the folders this uses
--
-- Texture packs install into RetroArch's Mupen64Plus folders; port mods into
-- the native ports' mods folders; ROM hacks download only the patch, which is
-- applied to a ROM you already own. ROMs are never downloaded.
--
-- The environment (folders, which games are enabled) is set by the wrapper in
-- modules/emulation/mods.nix.

-- The catalog sits next to this file; run from its own folder when the
-- source path has no directory part.
local SELF_DIR = (debug.getinfo(1, "S").source or ""):match("^@(.*)/") or "."

local catalog = dofile(SELF_DIR .. "/game-mods-catalog.lua")

local home = os.getenv("GAME_MODS_HOME") or os.getenv("HOME") or "."
local env = {
  home = home,
  mods = os.getenv("GAME_MODS_DIR") or (home .. "/Games/Mods"),
  romRoot = os.getenv("GAME_MODS_ROM_ROOT") or (home .. "/Games/ROMs"),
  retroarch = os.getenv("GAME_MODS_RETROARCH") or (home .. "/.config/retroarch"),
  dolphin = os.getenv("GAME_MODS_DOLPHIN") or (home .. "/.local/share/dolphin-emu"),
  ryujinx = os.getenv("GAME_MODS_RYUJINX") or (home .. "/.config/Ryujinx"),
}
local core = dofile(SELF_DIR .. "/game-mods-core.lua").init(env)

-- Only show the games the Setup Manager enables. Unset (running the script
-- by hand) means every game; set but empty (mods.games = [ ]) means none.
local enabled = nil
do
  local raw = os.getenv("GAME_MODS_GAMES")
  if raw ~= nil then
    enabled = {}
    for key in raw:gmatch("[^,]+") do enabled[key] = true end
  end
end

local function is_enabled(key) return enabled == nil or enabled[key] == true end

local function each_game(fn)
  for key, g in pairs(catalog.games) do g.id = key end
  local keys = {}
  for key in pairs(catalog.games) do
    if is_enabled(key) then keys[#keys + 1] = key end
  end
  table.sort(keys)
  for _, key in ipairs(keys) do fn(key, catalog.games[key]) end
end

local function find_game(key)
  if catalog.games[key] and is_enabled(key) then return key, catalog.games[key] end
  return nil
end

-- A mod by its exact id, or by a prefix that matches exactly one mod.
-- Returns the mod, or nil and a message.
local function find_mod(game, want)
  if not want or want == "" then return nil, "no mod given" end
  local hits = {}
  for _, m in ipairs(game.mods) do
    if m.id == want then return m end
    if m.id:sub(1, #want) == want then hits[#hits + 1] = m.id end
  end
  if #hits == 1 then
    for _, m in ipairs(game.mods) do
      if m.id == hits[1] then return m end
    end
  end
  if #hits > 1 then
    return nil, "'" .. want .. "' matches several mods: " .. table.concat(hits, ", ")
  end
  return nil, "unknown mod: " .. want
end

local function variants_of(mod)
  if not mod.variants then return nil end
  local names = {}
  for k in pairs(mod.variants) do names[#names + 1] = k end
  table.sort(names)
  return names
end

-- ------------------------------------------------------------------ commands

local function cmd_list(filter)
  each_game(function(key, g)
    if filter and filter ~= key then return end
    print(string.format("%s  (%s)  [%s]", g.name, key, g.platform))
    for _, m in ipairs(g.mods) do
      local v = variants_of(m)
      print(string.format("    %-18s %s%s", m.id, m.name,
        v and ("  <" .. table.concat(v, "|") .. ">") or ""))
    end
  end)
end

-- Minimal JSON for `list --json` (strings, numbers, booleans, arrays, objects).
local function json(v)
  local t = type(v)
  if t == "nil" then return "null"
  elseif t == "boolean" or t == "number" then return tostring(v)
  elseif t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" }
      return map[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
  elseif t == "table" then
    if v[1] ~= nil or next(v) == nil then
      local out = {}
      for _, x in ipairs(v) do out[#out + 1] = json(x) end
      return "[" .. table.concat(out, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = json(tostring(k)) .. ":" .. json(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
  end
  return "null"
end

-- Machine-readable list for the Emulator Settings app.
local function cmd_list_json()
  local games = {}
  each_game(function(key, g)
    local mods = {}
    for _, m in ipairs(g.mods) do
      mods[#mods + 1] = {
        id = m.id, name = m.name, kind = m.kind, target = m.target,
        note = m.note, variants = variants_of(m) or {}, installed = core.installed(key, m.id) or false,
      }
    end
    games[#games + 1] = { key = key, name = g.name, platform = g.platform, mods = mods }
  end)
  print(json(games))
end

local function cmd_info(game_key, mod_id)
  local key, g = find_game(game_key)
  if not key then return print("unknown game: " .. tostring(game_key)) end
  local m, err
  if mod_id then
    m, err = find_mod(g, mod_id)
    if not m then return print(err) end
  end
  local list = m and { m } or g.mods
  for _, mod in ipairs(list) do
    print(string.format("%s :: %s  (%s)", g.name, mod.name, mod.id))
    print("  kind:   " .. mod.kind .. "  source: " .. mod.source)
    print("  target: " .. mod.target .. "  format: " .. (mod.format or "?"))
    local v = variants_of(mod)
    if v then print("  variants: " .. table.concat(v, ", ")) end
    if mod.note then print("  note:   " .. mod.note) end
  end
end

local function cmd_install(game_key, mod_id, variant, rom)
  local key, g = find_game(game_key)
  if not key then return print("unknown game: " .. tostring(game_key)), false end
  if not mod_id or mod_id == "" then
    print("usage: game-mods install <game> <mod> [--variant hd|4k] [--rom FILE]")
    return false
  end
  local m, err = find_mod(g, mod_id)
  if not m then return print(err), false end

  if m.variants and not variant then variant = "hd" end
  local path, err = core.install(key, g, m, { variant = variant })
  if not path then print("error: " .. err) return false end

  if m.target == "rom-patch" then
    core.mark_installed(key, m.id, path)
    print("\npatch saved: " .. path)
    -- Without --rom, the game's own ROM from the ROM folder. A mod with
    -- `romOut` gets its own platform subfolder, so the patched game shows up
    -- as a separate tile next to the original.
    local own = not rom and core.own_rom(g)
    rom = rom or own
    if rom then
      local ext = rom:match("%.([^.]+)$") or "sfc"
      local out
      if own and m.romOut then
        local platformDir = env.romRoot .. "/" .. g.rom:match("^([^/]+)/")
        out = platformDir .. "/" .. m.romOut .. "/" .. m.romOut .. "." .. ext
      else
        out = rom:gsub("%.[^.]+$", "") .. " (" .. m.id .. ")." .. ext
      end
      local made, aerr = core.apply_patch(path, rom, out)
      if not made then print("error: " .. aerr) return false end
      core.mark_installed(key, m.id, made)
      print("patched ROM: " .. made)
    else
      print("apply it to a ROM you own:  game-mods apply " .. path .. " <your-rom>")
    end
    if m.note then print("note: " .. m.note) end
    return true
  end

  core.mark_installed(key, m.id, path)
  print("installed to: " .. path)
  if m.note then print("note: " .. m.note) end
  return true
end

local function cmd_apply(patch, rom, out)
  if not patch or not rom then return print("usage: game-mods apply <patch> <rom> [out]"), false end
  if not out then
    out = rom:gsub("%.[^.]+$", "") .. " (mod)." .. (rom:match("%.([^.]+)$") or "sfc")
  end
  local made, err = core.apply_patch(patch, rom, out)
  if not made then print("error: " .. err) return false end
  print("patched ROM: " .. made)
  return true
end

local function cmd_where()
  print("mods:      " .. env.mods)
  print("ROMs:      " .. env.romRoot)
  print("RetroArch: " .. env.retroarch)
  print("Ryujinx:   " .. env.ryujinx .. "/mods/contents")
  print("native ports: ~/.local/share/sm64coopdx/mods, ~/.local/share/2ship/mods, ~/.config/Zelda64Recompiled/mods")
end

local function usage()
  print("usage: game-mods [list|info|install|apply|where] ...")
  print("  list [game]                 show games and mods")
  print("  info <game> <mod>          one mod's details")
  print("  install <game> <mod> [--variant hd|4k] [--rom FILE]")
  print("  apply <patch> <rom> [out]  apply a .bps/.ips patch to your ROM")
  print("  where                      show the folders used")
  print("Run with no arguments for the interactive menu.")
end

-- ---------------------------------------------------------------------- menu

local function pick(prompt, items)
  for i, label in ipairs(items) do print(string.format("  %2d) %s", i, label)) end
  io.write(prompt .. " ")
  local n = tonumber(io.read())
  if n and items[n] then return items[n] end
  return nil
end

local function menu()
  local game_keys = {}
  each_game(function(key, g) game_keys[#game_keys + 1] = { key = key, g = g } end)
  if #game_keys == 0 then return print("no games enabled in the Setup Manager") end

  print("== Game Mods ==")
  local labels = {}
  for _, e in ipairs(game_keys) do labels[#labels + 1] = e.g.name end
  local chosen = pick("game:", labels)
  if not chosen then return end
  local g, key
  for _, e in ipairs(game_keys) do if e.g.name == chosen then g, key = e.g, e.key end end

  local mod_labels = {}
  for _, m in ipairs(g.mods) do mod_labels[#mod_labels + 1] = m.name end
  local mod_name = pick("mod:", mod_labels)
  if not mod_name then return end
  local m
  for _, x in ipairs(g.mods) do if x.name == mod_name then m = x end end

  local variant
  local vs = variants_of(m)
  if vs then variant = pick("variant:", vs) end

  local rom
  if m.target == "rom-patch" then
    io.write("path to your ROM (blank to just download the patch): ")
    rom = io.read()
    if rom == "" then rom = nil end
  end
  cmd_install(key, m.id, variant, rom)
  io.write("\npress Enter to close ")
  io.read()
end

-- ------------------------------------------------------------------ dispatch

-- --variant and --rom take a value; both the usage text above and every
-- example in this file write it space-separated ("--rom FILE"), so that
-- has to work, not just "--rom=FILE". A bare --rom/--variant with nothing
-- (or another flag) after it still falls back to a boolean, same as any
-- other unrecognised --flag.
local VALUE_FLAGS = { variant = true, rom = true }

local positional, flags = {}, {}
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    local k, v = a:match("^%-%-([%w-]+)=(.*)$")
    if k then
      flags[k] = v
    elseif a:sub(1, 2) == "--" then
      local name = a:sub(3)
      if VALUE_FLAGS[name] and arg[i + 1] and arg[i + 1]:sub(1, 2) ~= "--" then
        i = i + 1
        flags[name] = arg[i]
      else
        flags[name] = true
      end
    else
      positional[#positional + 1] = a
    end
    i = i + 1
  end
end

local cmd = positional[1] or "menu"
local game_arg, mod_arg = positional[2], positional[3]

if cmd == "help" or flags.help then
  usage()
elseif cmd == "list" and flags.json then
  cmd_list_json()
elseif cmd == "list" then
  cmd_list(game_arg)
elseif cmd == "info" then
  cmd_info(game_arg, mod_arg)
elseif cmd == "install" then
  os.exit(cmd_install(game_arg, mod_arg, flags.variant, flags.rom) and 0 or 1)
elseif cmd == "apply" then
  os.exit(cmd_apply(game_arg, mod_arg, positional[4]) and 0 or 1)
elseif cmd == "where" then
  cmd_where()
elseif cmd == "menu" then
  menu()
else
  usage()
  os.exit(2)
end
