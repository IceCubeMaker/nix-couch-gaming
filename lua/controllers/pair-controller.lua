-- One-shot "pair this gamepad and never think about it again" helper.
--
-- Put the pad in pairing mode (8BitDo: hold Start/the pair button until the
-- LEDs run), then run `pair-controller`. It scans, pairs, TRUSTS and connects
-- in one go. Trusting is the part hand-pairing usually forgets, and it is the
-- part that decides whether the pad ever reconnects on its own -- see
-- bt-controller-trust.lua for why.
--
-- bluetoothctl is driven through a single piped session rather than one
-- invocation per command: scanning and pairing both need the client to stay
-- alive while the adapter works, and a pipe held open by `sleep` does that
-- without needing a terminal.

local BTCTL = os.getenv("BLUETOOTHCTL") or "bluetoothctl"
local SCAN_SECONDS = tonumber(os.getenv("PAIR_SCAN_SECONDS") or "") or 20

local function sh(cmd)
  local p = io.popen(cmd .. " 2>&1")
  if not p then return "" end
  local out = p:read("*a") or ""
  p:close()
  return out
end

-- Feed a list of bluetoothctl commands to one session; `sleep N` entries are
-- executed by the shell, keeping stdin (and so bluetoothctl) alive meanwhile.
local function btctl(lines)
  local parts = {}
  for _, l in ipairs(lines) do
    if l:match("^sleep ") then
      parts[#parts + 1] = l
    else
      parts[#parts + 1] = ("echo %q"):format(l)
    end
  end
  return sh("{ " .. table.concat(parts, "; ") .. "; } | " .. BTCTL)
end

local function is_mac(s)
  return s and s:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") ~= nil
end

-- Anything already paired is skipped: re-pairing a working pad is how you end
-- up with a half-bonded device that connects to neither host.
local function paired_set()
  local set = {}
  for mac in sh(BTCTL .. " devices Paired"):gmatch("Device%s+(%S+)") do set[mac] = true end
  return set
end

local NAME_HINTS = {
  "8bitdo", "xbox", "pro controller", "joy%-con", "dualsense", "dualshock",
  "wireless controller", "gamepad", "sn30", "sf30", "ultimate", "8bit",
  "nintendo rvl", "wiimote", "wii remote",
}

local function looks_like_pad(name)
  local lower = (name or ""):lower()
  for _, hint in ipairs(NAME_HINTS) do
    if lower:find(hint) then return true end
  end
  return false
end

print(("Scanning for %ds -- put the controller in pairing mode now."):format(SCAN_SECONDS))
btctl({ "power on", "agent NoInputNoOutput", "default-agent", "scan on",
        "sleep " .. SCAN_SECONDS, "scan off", "quit" })

local already = paired_set()
local pads, others = {}, {}
for mac, name in sh(BTCTL .. " devices"):gmatch("Device%s+(%S+)%s+([^\n]*)") do
  if is_mac(mac) and not already[mac] then
    local entry = { mac = mac, name = name }
    if looks_like_pad(name) then pads[#pads + 1] = entry else others[#others + 1] = entry end
  end
end

-- Recognised pads first, then everything else -- an 8BitDo in D-input mode can
-- advertise as a bare MAC with no useful name, so the rest stays selectable.
local list = {}
for _, e in ipairs(pads) do list[#list + 1] = e end
for _, e in ipairs(others) do list[#list + 1] = e end

if #list == 0 then
  print("No unpaired devices found. Is the controller in pairing mode (LEDs running)?")
  os.exit(1)
end

local chosen
if #pads == 1 and #others == 0 then
  chosen = pads[1]
else
  for i, e in ipairs(list) do
    print(("%2d) %-17s %s%s"):format(i, e.mac, e.name, looks_like_pad(e.name) and "  <- looks like a controller" or ""))
  end
  io.write("Pair which? [1-" .. #list .. ", or blank to abort] ")
  io.flush()
  local pick = tonumber((io.read("*l") or ""):match("%d+") or "")
  chosen = pick and list[pick]
  if not chosen then print("Aborted."); os.exit(1) end
end

print(("Pairing %s (%s)..."):format(chosen.name, chosen.mac))
btctl({ "power on", "agent NoInputNoOutput", "default-agent",
        "pair " .. chosen.mac, "sleep 12",
        "trust " .. chosen.mac, "sleep 1",
        "connect " .. chosen.mac, "sleep 8", "quit" })

local info = sh(BTCTL .. " info " .. chosen.mac)
local function yes(field) return info:match(field .. ":%s*yes") ~= nil end

if yes("Paired") and yes("Trusted") then
  print(("Done: %s is paired and trusted%s.")
    :format(chosen.name, yes("Connected") and " and connected now" or
      " (not connected yet -- press its home button)"))
  print("It will reconnect on its own from now on: just switch it on.")
  os.exit(0)
end

print("Pairing did not complete. What bluetoothctl reports:")
print(info)
print("If it says 'Authentication Failed', power the pad off, run `bluetoothctl remove "
  .. chosen.mac .. "`, and try again.")
os.exit(1)
