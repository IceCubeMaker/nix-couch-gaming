#!/usr/bin/env lua
-- pegasus-theme.lua — point Pegasus at the theme the setup selected, without
-- touching anything else in its settings file.
--
-- Usage: lua pegasus-theme.lua <theme-value> [settings-file]
--
--   <theme-value>    what to write, in Pegasus's own form: a path relative to
--                    its config dir, with a trailing slash -- "themes/gameOS/".
--   [settings-file]  default ~/.config/pegasus-frontend/settings.txt
--
-- settings.txt is Pegasus's own file and it rewrites the whole thing whenever
-- anything is changed in its menus: locale, fullscreen, which providers are
-- on, every key binding. So this edits the one `general.theme:` line in place
-- rather than generating the file -- writing a Nix-generated settings.txt
-- would silently throw away the rest every rebuild.
--
-- Because the switch is a line edit, choosing a different theme inside
-- Pegasus keeps working; it lasts until the next rebuild, which puts the
-- declared one back. That is the intended direction: the setup file is the
-- default, the menu is a try-before-you-commit.
--
-- Writes only when the value actually differs, so an unchanged rebuild
-- doesn't touch the file's mtime.

local KEY = "general.theme"

local value = arg[1]
if not value or value == "" then
  io.stderr:write("pegasus-theme: no theme value given\n")
  os.exit(2)
end

local home = os.getenv("HOME") or ""
local path = arg[2]
if not path or path == "" then
  path = home .. "/.config/pegasus-frontend/settings.txt"
end

local function readLines(p)
  local f = io.open(p, "r")
  if not f then return nil end
  local lines = {}
  for line in f:lines() do lines[#lines + 1] = line end
  f:close()
  return lines
end

local lines = readLines(path)

-- No settings.txt yet: Pegasus writes a full one on first exit, and a file
-- holding only this key is a valid starting point -- every other setting
-- stays at its built-in default until then.
if not lines then
  local f, err = io.open(path, "w")
  if not f then
    io.stderr:write("pegasus-theme: cannot create " .. path .. ": " .. tostring(err) .. "\n")
    os.exit(1)
  end
  f:write(KEY .. ": " .. value .. "\n")
  f:close()
  print("pegasus-theme: created " .. path .. " with " .. KEY .. ": " .. value)
  return
end

local found, changed = false, false
for i, line in ipairs(lines) do
  local key = line:match("^%s*([%w%.%-_]+)%s*:")
  if key == KEY then
    found = true
    local current = line:match("^%s*[%w%.%-_]+%s*:%s*(.-)%s*$")
    if current == value then
      print("pegasus-theme: already " .. value)
      return
    end
    lines[i] = KEY .. ": " .. value
    changed = true
    break
  end
end

if not found then
  table.insert(lines, 1, KEY .. ": " .. value)
  changed = true
end

if not changed then return end

local f, err = io.open(path, "w")
if not f then
  io.stderr:write("pegasus-theme: cannot write " .. path .. ": " .. tostring(err) .. "\n")
  os.exit(1)
end
f:write(table.concat(lines, "\n") .. "\n")
f:close()
print("pegasus-theme: set " .. KEY .. ": " .. value)
