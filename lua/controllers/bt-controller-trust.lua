-- Trust every gamepad we have accepted, so BlueZ lets it reconnect on its own.
--
-- Why this exists: a paired-but-untrusted device does not get to reconnect by
-- itself. When it comes back, bluetoothd asks a pairing agent to authorise the
-- HID service; with no agent running -- which is the normal state on a TV box
-- sitting at the Big Picture shell, and on any session where blueman-applet is
-- not up -- there is nobody to answer and the connection is refused. Marking
-- the device Trusted removes that prompt for good.
--
-- Run by bt-controller-trust.service: once when the adapter appears, and again
-- from a udev rule whenever a joystick input device shows up (i.e. right after
-- a first-time pairing), which is exactly when a new pad needs trusting.
-- Idempotent and quiet -- it only prints when it actually changes something.

local BTCTL = os.getenv("BLUETOOTHCTL") or "bluetoothctl"

local function sh(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then return "" end
  local out = p:read("*a") or ""
  p:close()
  return out
end

-- Names of pads that report no class of device at all (BLE-only ones report
-- 0x000000), so the class check below cannot see them.
local NAME_HINTS = {
  "8bitdo", "xbox", "pro controller", "joy%-con", "dualsense", "dualshock",
  "wireless controller", "gamepad", "sn30", "sf30", "ultimate", "8bit",
  -- Wii Remotes advertise as "Nintendo RVL-CNT-01" (or "-TR" for the Motion
  -- Plus model) and report Bluetooth class "uncategorized peripheral", which
  -- the class check above doesn't recognise as a gamepad -- same blind spot
  -- this list exists for.
  "nintendo rvl", "wiimote", "wii remote",
}

-- Bluetooth "class of device": major class 0x05 is Peripheral, and within it
-- the device-type nibble 0x01/0x02 is joystick/gamepad. This is what an
-- 8BitDo pad in X-input mode reports (0x002508).
local function class_is_gamepad(class)
  if not class then return false end
  local n = tonumber(class, 16)
  if not n or n == 0 then return false end
  local major = math.floor(n / 256) % 32
  local kind = math.floor(n / 4) % 16
  return major == 0x05 and (kind == 0x01 or kind == 0x02)
end

local function is_gamepad(info, name)
  if info:match("Icon:%s*input%-gaming") then return true end
  if class_is_gamepad(info:match("Class:%s*0x(%x+)")) then return true end
  local lower = (name or ""):lower()
  for _, hint in ipairs(NAME_HINTS) do
    if lower:find(hint) then return true end
  end
  return false
end

local changed = 0
-- Walk every known device, not just the paired list. A pad that connects
-- without leaving a bond behind (see bluetooth-hid-unbonded.nix -- 8BitDo pads
-- in their non-Xbox modes do exactly this) reports `Paired: no`, so a
-- paired-only pass never reaches it and it stays untrusted, which puts it right
-- back to needing an agent it will never find. Requiring Paired *or* Connected
-- keeps the net tight: a pad we have accepted a connection from is ours, a
-- neighbour's pad merely seen during a scan is neither and is skipped.
local function ours(info)
  return info:match("Paired:%s*yes") ~= nil or info:match("Connected:%s*yes") ~= nil
end

for mac in sh(BTCTL .. " devices"):gmatch("Device%s+(%S+)") do
  if mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
    local info = sh(BTCTL .. " info " .. mac)
    local name = info:match("Name:%s*([^\n]*)")
    if ours(info) and is_gamepad(info, name) and not info:match("Trusted:%s*yes") then
      sh(BTCTL .. " trust " .. mac)
      print(("trusted %s (%s)"):format(mac, name or "?"))
      changed = changed + 1
    end
  end
end

if changed == 0 then os.exit(0) end
