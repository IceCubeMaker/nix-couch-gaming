-- bt-controller-wake.lua — lets a Bluetooth gamepad wake the PC from sleep,
-- like a Steam Deck. Run by bt-controller-wake.service (modules/console/controller-wake.nix).
--
-- WHY. Checked 2026-11-03 on the author's console: the 8BitDo 2.4G dongles can't wake
-- anything (their USB descriptor lacks the remote-wakeup bit, bmAttributes
-- 0x80). The Bluetooth adapter can (0xa0), but two switches were off:
--   1. the kernel's power/wakeup for the adapter's USB device (and the hub
--      above it), "disabled" by default for everything that isn't a keyboard;
--   2. BlueZ's per-device WakeAllowed, without which bluetoothd doesn't arm
--      the controller to wake the host when that pad reconnects.
-- This turns both on. Nothing here names a device: it acts on whatever
-- Bluetooth adapter is present and on paired/connected gamepads, so a machine
-- without Bluetooth just does nothing.
--
-- Idempotent and quiet: prints only what it changes.

local BTCTL = os.getenv("BLUETOOTHCTL") or "bluetoothctl"
local BUSCTL = os.getenv("BUSCTL") or "busctl"

local function sh(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then return "" end
  local out = p:read("a") or ""
  p:close()
  return out
end

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s and s:gsub("%s+$", "")
end

local function write(path, value)
  local f = io.open(path, "w")
  if not f then return false end
  f:write(value)
  f:close()
  return true
end

-- 1. Kernel side: every Bluetooth adapter's device, and each ancestor that has
-- a wakeup switch (USB hub, root hub, PCI controller), set to "enabled".
for hci in sh("ls /sys/class/bluetooth"):gmatch("(hci%d+)") do
  local dev = sh("readlink -f /sys/class/bluetooth/" .. hci .. "/device"):gsub("%s+$", "")
  while dev ~= "" and dev ~= "/sys/devices" and dev ~= "/" do
    local knob = dev .. "/power/wakeup"
    local state = read(knob)
    if state == "disabled" and write(knob, "enabled") then
      print(("wakeup enabled: %s (for %s)"):format(dev, hci))
    end
    dev = dev:match("^(.*)/[^/]+$") or ""
  end
end

-- 2. BlueZ side: WakeAllowed on our gamepads. Same notion of "gamepad" and
-- "ours" as bt-controller-trust.lua: icon or class says gamepad, and it is
-- paired or connected (8BitDo pads in some modes leave no bond).
local function class_is_gamepad(class)
  local n = class and tonumber(class, 16)
  if not n or n == 0 then return false end
  local major = math.floor(n / 256) % 32
  local kind = math.floor(n / 4) % 16
  return major == 0x05 and (kind == 0x01 or kind == 0x02)
end

local paths = sh(BUSCTL .. " tree --list org.bluez")

for mac in sh(BTCTL .. " devices"):gmatch("Device%s+(%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)") do
  local info = sh(BTCTL .. " info " .. mac)
  local gamepad = info:match("Icon:%s*input%-gaming") or class_is_gamepad(info:match("Class:%s*0x(%x+)"))
  local ours = info:match("Paired:%s*yes") or info:match("Connected:%s*yes")
  if gamepad and ours and info:match("WakeAllowed:%s*no") then
    local path = paths:match("(/org/bluez/hci%d+/dev_" .. mac:gsub(":", "_") .. ")\n")
    if path then
      sh(BUSCTL .. " set-property org.bluez " .. path .. " org.bluez.Device1 WakeAllowed b true")
      local name = info:match("Name:%s*([^\n]*)") or "?"
      local now = sh(BTCTL .. " info " .. mac):match("WakeAllowed:%s*yes") and "allowed" or "FAILED"
      print(("wake %s: %s (%s)"):format(now, mac, name))
    end
  end
end
