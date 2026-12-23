#!/usr/bin/env lua
-- emulation-settings.lua — merge declared emulator settings into each
-- emulator's own config file, leaving everything else (controller bindings,
-- game lists, window state) untouched.
--
-- Usage: lua emulation-settings.lua <spec-file>
--
-- The spec is tab-separated, one setting per line:
--   tool <TAB> file <TAB> target <TAB> raw <TAB> json
--
--   tool   ini | inilist | json | yaml | xml  (which tool applies the value)
--   target ini   "Section::Key"
--          inilist "Section::CountKey::ItemPrefix" (ensure `raw` is one of the
--                  numbered entries ItemPrefix0..N, adding it and bumping
--                  CountKey if missing; leaves the other entries alone)
--          json  a jq assignment path, e.g. .graphics_backend
--          yaml  a yq assignment path, e.g. .Video.Renderer
--          xml   an xpath, e.g. //Graphic/api
--   raw    the value exactly as the emulator writes it (ini and xml)
--   json   the same value as a JSON literal (json and yaml; JSON is valid YAML)
--
-- Blank lines and lines starting with # are skipped. The parser always emits
-- five fields, so an ini/xml line ends with an empty json field.
--
-- Menu settings (gaming/modules/emulation/menu-setting.nix) add three fields:
--   id <TAB> value <TAB> default
-- with one group of lines per value the menu offers. Only the lines of the
-- player's pick (~/.local/state/couch-gaming/overrides.tsv: id <TAB> value)
-- or else of the default are written, and only when that value differs from
-- the one written last time (applied.tsv), so a change made in the
-- emulator's own menu stays until the setting's value changes here.
-- couch-settings set/reset drop the id from applied.tsv first, so picking a
-- value in the menu always writes it, even the one written last time.
-- COUCH_SETTINGS_FORCE=1 writes them all again.
--
-- Files that the emulator needs to bootstrap itself (Ryujinx's Config.json,
-- Cemu's settings.xml) are only edited when they already exist -- a partial
-- file would be worse than none. ini/yaml files are created if missing.
--
-- A line that could not be written (a tool failed, a bad line) is reported on
-- stderr. With COUCH_SETTINGS_STRICT=1 (couch-settings sets it) the script
-- then exits 1; otherwise (home activation) it exits 0 so one bad file does
-- not stop the rest of the activation. A skipped line (its json/xml file or
-- xml node does not exist yet) is not a failure: it is written on a later run.

local home = os.getenv("HOME") or ""

local function expand(p)
  if p:sub(1, 2) == "~/" then return home .. p:sub(2) end
  return p
end

local function shquote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function exists(p)
  local f = io.open(p, "r")
  if f then f:close() return true end
  return false
end

local function mkdirp(p)
  local dir = p:match("^(.*)/[^/]*$")
  if dir and dir ~= "" then os.execute("mkdir -p " .. shquote(dir)) end
end

local function run(cmd)
  local ok = os.execute(cmd)
  if ok ~= true and ok ~= 0 then
    io.stderr:write("emulation-settings: failed: " .. cmd .. "\n")
    return false
  end
  return true
end

-- Split on tabs; the trailing tab guarantees the last (possibly empty) field.
local function split(line)
  local fields = {}
  for part in (line .. "\t"):gmatch("([^\t]*)\t") do
    fields[#fields + 1] = part
  end
  return fields
end

local function apply_ini(file, target, raw)
  local section, key = target:match("^(.-)::(.*)$")
  if not section or key == "" then
    io.stderr:write("emulation-settings: bad ini target: " .. target .. "\n")
    return false
  end
  mkdirp(file)
  return run("crudini --set " .. shquote(file) .. " " .. shquote(section)
      .. " " .. shquote(key) .. " " .. shquote(raw))
end

-- Ensure `raw` is present in a numbered INI list such as Dolphin's
-- ISOPaths = N / ISOPath0..ISOPathN-1. Existing entries (including ones the
-- user added in the UI) are kept; the value is only appended when missing, so
-- this is idempotent and never reorders or drops a path.
local function apply_inilist(file, target, raw)
  local section, countkey, prefix = target:match("^(.-)::(.-)::(.*)$")
  if not section or not countkey or prefix == "" then
    io.stderr:write("emulation-settings: bad inilist target: " .. target .. "\n")
    return false
  end
  mkdirp(file)
  local function get(key)
    local q = io.popen("crudini --get " .. shquote(file) .. " " .. shquote(section)
        .. " " .. shquote(key) .. " 2>/dev/null")
    local value = q and q:read("*a") or ""
    if q then q:close() end
    return (value:gsub("%s+$", ""))
  end
  local count = tonumber(get(countkey)) or 0
  for i = 0, count - 1 do
    if get(prefix .. i) == raw then return true end
  end
  return run("crudini --set " .. shquote(file) .. " " .. shquote(section)
      .. " " .. shquote(prefix .. count) .. " " .. shquote(raw))
    and run("crudini --set " .. shquote(file) .. " " .. shquote(section)
      .. " " .. shquote(countkey) .. " " .. tostring(count + 1))
end

-- Each apply_* returns true (written), false (failed) or nil (skipped for now).
local function apply_json(file, target, json)
  if not exists(file) then
    io.stderr:write("emulation-settings: skipping missing json: " .. file .. "\n")
    return nil
  end
  local tmp = file .. ".emulation-settings.tmp"
  if run("jq --indent 2 " .. shquote(target .. " = " .. json) .. " " .. shquote(file)
      .. " > " .. shquote(tmp) .. " && mv " .. shquote(tmp) .. " " .. shquote(file)) then
    return true
  end
  os.remove(tmp)
  return false
end

local function apply_yaml(file, target, json)
  mkdirp(file)
  if not exists(file) then os.execute(": > " .. shquote(file)) end
  return run("yq -i " .. shquote(target .. " = " .. json) .. " " .. shquote(file))
end

local function apply_xml(file, target, raw)
  if not exists(file) then
    io.stderr:write("emulation-settings: skipping missing xml: " .. file .. "\n")
    return nil
  end
  -- Only update nodes Cemu itself created; a missing one is left for Cemu.
  local q = io.popen("xmlstarlet sel -t -v " .. shquote("count(" .. target .. ")")
      .. " " .. shquote(file) .. " 2>/dev/null")
  local n = q and q:read("*a") or ""
  if q then q:close() end
  if tonumber(n) and tonumber(n) > 0 then
    return run("xmlstarlet ed --inplace -u " .. shquote(target) .. " -v " .. shquote(raw)
        .. " " .. shquote(file))
  end
  return nil
end

local spec = arg[1]
if not spec then
  io.stderr:write("usage: emulation-settings.lua <spec-file>\n")
  os.exit(2)
end

local function apply_one(c)
  local tool, file, target = c[1], expand(c[2] or ""), c[3] or ""
  local raw, json = c[4] or "", c[5] or "null"
  if tool == "ini" then return apply_ini(file, target, raw)
  elseif tool == "inilist" then return apply_inilist(file, target, raw)
  elseif tool == "json" then return apply_json(file, target, json)
  elseif tool == "yaml" then return apply_yaml(file, target, json)
  elseif tool == "xml" then return apply_xml(file, target, raw)
  end
  io.stderr:write("emulation-settings: unknown tool: " .. tostring(tool) .. "\n")
  return false
end

local failed = 0
local function apply(c)
  local r = apply_one(c)
  if r == false then failed = failed + 1 end
  return r
end

-- id <TAB> value files in the state dir.
local state = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/couch-gaming"
local function read_tsv(name)
  local t = {}
  local h = io.open(state .. "/" .. name, "r")
  if h then
    for line in h:lines() do
      local k, v = line:match("^([^\t]+)\t(.*)$")
      if k then t[k] = v end
    end
    h:close()
  end
  return t
end
local overrides, applied = read_tsv("overrides.tsv"), read_tsv("applied.tsv")
local force = os.getenv("COUCH_SETTINGS_FORCE") == "1"

-- Fixed lines are written in order; menu lines are grouped by setting.
local menu, order = {}, {}
local f = assert(io.open(spec, "r"))
for line in f:lines() do
  if line ~= "" and line:sub(1, 1) ~= "#" then
    local c = split(line)
    local id, value, isdefault = c[6], c[7], c[8]
    if id and id ~= "" then
      local m = menu[id]
      if not m then
        m = { byValue = {} }
        menu[id] = m
        order[#order + 1] = id
      end
      m.byValue[value] = m.byValue[value] or {}
      table.insert(m.byValue[value], c)
      if isdefault == "1" then m.default = value end
    else
      apply(c)
    end
  end
end
f:close()

local done = {} -- ids written by this run
for _, id in ipairs(order) do
  local m = menu[id]
  local value = overrides[id]
  if not (value and m.byValue[value]) then value = m.default end
  if value and (force or applied[id] ~= value) then
    local ok = true
    for _, c in ipairs(m.byValue[value]) do ok = apply(c) and ok end
    if ok then done[id] = value end
  end
end

if next(done) then
  os.execute("mkdir -p " .. shquote(state))
  -- Re-read and merge only this run's ids, so an applier that ran for
  -- another emulator in the meantime keeps its entries; a temp name of our
  -- own, so two runs never rename each other's file.
  local now = read_tsv("applied.tsv")
  for k, v in pairs(done) do now[k] = v end
  local q = io.popen("mktemp " .. shquote(state .. "/applied.tsv.XXXXXX"))
  local tmp = q and q:read("*l")
  if q then q:close() end
  if not tmp or tmp == "" then
    io.stderr:write("emulation-settings: cannot create a temp file in " .. state .. "\n")
    os.exit(1)
  end
  local h = assert(io.open(tmp, "w"))
  local ids = {}
  for k in pairs(now) do ids[#ids + 1] = k end
  table.sort(ids)
  for _, k in ipairs(ids) do h:write(k, "\t", now[k], "\n") end
  h:close()
  local ok, err = os.rename(tmp, state .. "/applied.tsv")
  if not ok then
    os.remove(tmp)
    io.stderr:write("emulation-settings: " .. tostring(err) .. "\n")
    os.exit(1)
  end
end

if failed > 0 then
  io.stderr:write("emulation-settings: " .. failed .. " setting(s) could not be written ("
      .. spec .. ")\n")
  if os.getenv("COUCH_SETTINGS_STRICT") == "1" then os.exit(1) end
end
