-- Actively pull known gamepads back onto the host.
--
-- The other two pieces of this puzzle are host-side *permission* to reconnect:
-- bluetooth-controllers.nix trusts the pad and keeps the adapter page-scannable,
-- bluetooth-hid-unbonded.nix lets an unbonded pad start HID. Both of those only
-- matter once the pad has decided to call in. This script is the other
-- direction: the host periodically pages the pad, so a pad that came up while
-- the host was busy, was asleep, or simply never re-pages after its own few
-- attempts, still ends up connected without anyone pressing anything.
--
-- Kept deliberately unenthusiastic about paging, because paging is not free:
--   * it backs off hard (BASE -> x2 -> CAP) per device, so an unreachable pad
--     costs one short attempt every few minutes rather than one every cycle,
--   * it skips a cycle entirely while a non-gamepad device is connected --
--     i.e. while the Bluetooth headphones are playing -- because inquiry/page
--     traffic on the same radio is exactly what makes A2DP stutter,
--   * a pad that is already connected is never paged at all.
--
-- Run as root by bt-gamepad-autoconnect.service.

local BTCTL = os.getenv("BLUETOOTHCTL") or "bluetoothctl"
local BASE = tonumber(os.getenv("BT_AUTOCONNECT_BASE") or "") or 20
local CAP = tonumber(os.getenv("BT_AUTOCONNECT_CAP") or "") or 300
local TICK = tonumber(os.getenv("BT_AUTOCONNECT_TICK") or "") or 10
local CONNECT_TIMEOUT = tonumber(os.getenv("BT_AUTOCONNECT_TIMEOUT") or "") or 12

local function sh(cmd)
  local p = io.popen(cmd .. " 2>&1")
  if not p then return "" end
  local out = p:read("*a") or ""
  p:close()
  return out
end

local function log(fmt, ...)
  io.write(fmt:format(...), "\n")
  io.flush()
end

-- Same recogniser as bt-controller-trust.lua: icon, then class of device
-- (major 0x05 peripheral / joystick or gamepad), then a name hint for the pads
-- that report no class at all.
local NAME_HINTS = {
  "8bitdo", "xbox", "pro controller", "joy%-con", "dualsense", "dualshock",
  "wireless controller", "gamepad", "sn30", "sf30", "ultimate", "8bit",
  "nintendo rvl", "wiimote", "wii remote",
}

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

local function adapter_powered()
  return sh(BTCTL .. " show"):match("Powered:%s*yes") ~= nil
end

-- One pass over `bluetoothctl devices` + `info`, returning the gamepads we are
-- allowed to chase and whether anything non-gamepad is currently connected.
local function survey()
  local pads, audio_busy = {}, false
  for mac in sh(BTCTL .. " devices"):gmatch("Device%s+(%S+)") do
    if mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
      local info = sh(BTCTL .. " info " .. mac)
      local name = info:match("Name:%s*([^\n]*)") or "?"
      local connected = info:match("Connected:%s*yes") ~= nil
      if is_gamepad(info, name) then
        -- Trusted is the gate: it is what bt-controller-trust.lua sets on a pad
        -- we have accepted, and it keeps this loop from paging a neighbour's
        -- controller that merely turned up in a scan once.
        if info:match("Trusted:%s*yes") and not connected then
          pads[#pads + 1] = { mac = mac, name = name }
        end
      elseif connected then
        audio_busy = true
      end
    end
  end
  return pads, audio_busy
end

local state = {} -- mac -> { next = epoch, wait = seconds }

local function attempt(pad)
  local out = sh(("timeout %d %s connect %s"):format(CONNECT_TIMEOUT, BTCTL, pad.mac))
  return out:match("Connection successful") ~= nil
end

while true do
  if adapter_powered() then
    local pads, audio_busy = survey()
    if not audio_busy then
      local now = os.time()
      for _, pad in ipairs(pads) do
        local st = state[pad.mac]
        if not st then
          st = { next = 0, wait = BASE }
          state[pad.mac] = st
        end
        if now >= st.next then
          if attempt(pad) then
            log("connected %s (%s)", pad.mac, pad.name)
            st.wait = BASE
            st.next = os.time() + BASE
          else
            st.wait = math.min(st.wait * 2, CAP)
            st.next = os.time() + st.wait
          end
        end
      end
    end
  end
  os.execute("sleep " .. TICK)
end
