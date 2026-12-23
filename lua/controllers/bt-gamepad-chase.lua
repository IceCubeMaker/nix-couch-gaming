-- Keep paging paired gamepads until they come back, so switching a pad on is
-- the whole reconnect ritual.
--
-- Replaces bt-gamepad-autoconnect.lua, which chased pads too politely to hit
-- that goal. Two of its rules got in the way:
--
--   * it skipped a whole cycle whenever any non-gamepad device was connected,
--     to keep paging traffic off a playing A2DP link. Correct instinct, wrong
--     dose: with the headphones connected -- which is most of the time this box
--     is in use -- pads were never paged at all.
--   * its per-device backoff doubled 20s -> 300s and stayed there, so a pad
--     switched on after an idle evening waited up to five minutes. "Press home
--     a few times and it eventually takes" is exactly the symptom the loop was
--     supposed to remove.
--
-- So the backoff is gone. A disconnected pad is paged on a fixed interval,
-- forever, and the headphones only stretch that interval rather than stopping
-- it. Paging a pad that is switched off costs one timed-out page attempt --
-- idle radio, no traffic -- which is a fair price for the pad being there by
-- the time you have sat down.
--
-- Run as root by bt-gamepad-chase.service.

local BTCTL = os.getenv("BLUETOOTHCTL") or "bluetoothctl"
-- How long between page attempts for one pad, with nothing else on the radio.
local EVERY = tonumber(os.getenv("BT_CHASE_EVERY") or "") or 15
-- ...and while a non-gamepad device (the headphones) is connected. Stretched,
-- not skipped: an occasional page is survivable, a silent pad is not.
local EVERY_AUDIO = tonumber(os.getenv("BT_CHASE_EVERY_AUDIO") or "") or 60
local TICK = tonumber(os.getenv("BT_CHASE_TICK") or "") or 5
-- A pad that is on and listening answers a page well inside this. Anything
-- longer just holds the radio while an absent pad stays absent.
local CONNECT_TIMEOUT = tonumber(os.getenv("BT_CHASE_TIMEOUT") or "") or 8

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
-- Same list as bt-controller-trust.lua, bt-gamepad-autoconnect.lua and
-- pair-controller.lua (keep them in step): Wii Remotes ("Nintendo
-- RVL-CNT-01") report a class the class check doesn't see as a gamepad, so
-- only their name finds them.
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

-- One pass over `bluetoothctl devices` + `info`, returning the pads worth
-- paging and whether anything non-gamepad is currently connected.
local function survey()
  local pads, audio_busy = {}, false
  for mac in sh(BTCTL .. " devices"):gmatch("Device%s+(%S+)") do
    if mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
      local info = sh(BTCTL .. " info " .. mac)
      local name = info:match("Name:%s*([^\n]*)") or "?"
      local connected = info:match("Connected:%s*yes") ~= nil
      if is_gamepad(info, name) then
        -- Trusted is what bt-controller-trust.lua sets on a pad we have
        -- accepted, and it keeps this loop off a neighbour's controller that
        -- merely turned up in a scan once. Paired is the new half of the gate:
        -- this box carries trusted-but-unpaired leftovers (both Joy-Cons),
        -- and an unpaired device cannot be connected at all -- paging it only
        -- spends the page budget that the pad you actually switched on needs.
        if info:match("Trusted:%s*yes") and info:match("Paired:%s*yes")
          and not connected then
          pads[#pads + 1] = { mac = mac, name = name }
        end
      elseif connected then
        audio_busy = true
      end
    end
  end
  return pads, audio_busy
end

-- mac -> { next = epoch, chasing = bool }. `chasing` is only there to keep the
-- journal readable: at one attempt every 15s a line per failure would be some
-- thousands of lines a day, so each pad logs when it starts being chased and
-- when it lands, and says nothing in between.
local state = {}

local function attempt(pad)
  local out = sh(("timeout %d %s connect %s"):format(CONNECT_TIMEOUT, BTCTL, pad.mac))
  return out:match("Connection successful") ~= nil
end

while true do
  if adapter_powered() then
    local pads, audio_busy = survey()
    local interval = audio_busy and EVERY_AUDIO or EVERY
    local now = os.time()

    local present = {}
    for _, pad in ipairs(pads) do
      present[pad.mac] = true
      local st = state[pad.mac]
      if not st then
        st = { next = 0, chasing = false }
        state[pad.mac] = st
      end
      if now >= st.next then
        if not st.chasing then
          log("chasing %s (%s)", pad.mac, pad.name)
          st.chasing = true
        end
        if attempt(pad) then
          log("connected %s (%s)", pad.mac, pad.name)
          st.chasing = false
        end
        st.next = os.time() + interval
      end
    end

    -- A pad that dropped off the list either connected or was unpaired; either
    -- way the next disconnect should log a fresh "chasing" line.
    for mac, st in pairs(state) do
      if not present[mac] then st.chasing = false end
    end
  end
  os.execute("sleep " .. TICK)
end
