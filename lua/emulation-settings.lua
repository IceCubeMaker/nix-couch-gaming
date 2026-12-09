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
-- Files that the emulator needs to bootstrap itself (Ryujinx's Config.json,
-- Cemu's settings.xml) are only edited when they already exist -- a partial
-- file would be worse than none. ini/yaml files are created if missing.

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
  end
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
    return
  end
  mkdirp(file)
  run("crudini --set " .. shquote(file) .. " " .. shquote(section)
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
    return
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
    if get(prefix .. i) == raw then return end
  end
  run("crudini --set " .. shquote(file) .. " " .. shquote(section)
      .. " " .. shquote(prefix .. count) .. " " .. shquote(raw))
  run("crudini --set " .. shquote(file) .. " " .. shquote(section)
      .. " " .. shquote(countkey) .. " " .. tostring(count + 1))
end

local function apply_json(file, target, json)
  if not exists(file) then
    io.stderr:write("emulation-settings: skipping missing json: " .. file .. "\n")
    return
  end
  local tmp = file .. ".emulation-settings.tmp"
  run("jq --indent 2 " .. shquote(target .. " = " .. json) .. " " .. shquote(file)
      .. " > " .. shquote(tmp) .. " && mv " .. shquote(tmp) .. " " .. shquote(file))
end

local function apply_yaml(file, target, json)
  mkdirp(file)
  if not exists(file) then os.execute(": > " .. shquote(file)) end
  run("yq -i " .. shquote(target .. " = " .. json) .. " " .. shquote(file))
end

local function apply_xml(file, target, raw)
  if not exists(file) then
    io.stderr:write("emulation-settings: skipping missing xml: " .. file .. "\n")
    return
  end
  -- Only update nodes Cemu itself created; a missing one is left for Cemu.
  local q = io.popen("xmlstarlet sel -t -v " .. shquote("count(" .. target .. ")")
      .. " " .. shquote(file) .. " 2>/dev/null")
  local n = q and q:read("*a") or ""
  if q then q:close() end
  if tonumber(n) and tonumber(n) > 0 then
    run("xmlstarlet ed --inplace -u " .. shquote(target) .. " -v " .. shquote(raw)
        .. " " .. shquote(file))
  end
end

local spec = arg[1]
if not spec then
  io.stderr:write("usage: emulation-settings.lua <spec-file>\n")
  os.exit(2)
end

local f = assert(io.open(spec, "r"))
for line in f:lines() do
  if line ~= "" and line:sub(1, 1) ~= "#" then
    local c = split(line)
    local tool, file, target = c[1], expand(c[2] or ""), c[3] or ""
    local raw, json = c[4] or "", c[5] or "null"
    if tool == "ini" then
      apply_ini(file, target, raw)
    elseif tool == "inilist" then
      apply_inilist(file, target, raw)
    elseif tool == "json" then
      apply_json(file, target, json)
    elseif tool == "yaml" then
      apply_yaml(file, target, json)
    elseif tool == "xml" then
      apply_xml(file, target, raw)
    end
  end
end
f:close()
