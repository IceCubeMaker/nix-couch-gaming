-- modules/console/steam-input-watchdog.nix: restart Big Picture when Steam Input
-- stops handing out virtual gamepads. Steam can survive its own game-stream
-- asserts (desktopstreamthread.cpp) with the client up but zero uinput pads:
-- every pad press then goes nowhere until someone restarts it.
--
-- A virtual pad only exists while a real pad Steam can read is connected.
-- With every pad off (8BitDo receivers idle, Bluetooth holding only
-- headphones) Steam correctly creates none, and restarting it cannot conjure
-- one -- counting that as "dead" restarted Big Picture every cooldown,
-- forever (2026-12-11). So a missing virtual pad only counts when a real pad
-- is present, or one was handed out for this very Steam process and vanished.
-- Restarts that never produce a virtual pad are also capped
-- (WATCHDOG_MAX_FUTILE_RESTARTS) until the connected pad set changes, so a
-- persistently broken Steam Input cannot loop either.
local padsFile = os.getenv("WATCHDOG_DEVICES_FILE") or "/proc/bus/input/devices"
local padMark = "Microsoft X-Box 360 pad"
-- Joystick-handler devices Steam must never be expected to source a virtual
-- pad from, by vendor:product -- the same matches the udev rules use:
--   146b:0d06  Bigben PS4 receiver: deliberately hidden (72-zz-hide-bigben-pad.rules,
--              MODE=0000) so it cannot steal player 1 from the real pad.
--   1b1c:2b07  Corsair K65 PLUS receiver: a keyboard whose spurious joystick
--              interface is dropped from SDL by clearing ID_INPUT_JOYSTICK.
--   1209:0003  libvirtualhid Mouse (Absolute): a virtual absolute pointer that
--              the kernel also gives a js handler. It is always there, so it
--              made every sleeping real pad look like a broken Steam Input and
--              restarted Big Picture three times each time (2026-12-20).
-- Valve's own 28de devices are Steam-created virtual pads, not real ones, and
-- mice that also carry a js handler (absolute pointers) are never pads.
local spuriousPads = { ["146b:0d06"] = true, ["1b1c:2b07"] = true, ["1209:0003"] = true }
local checkSeconds = tonumber(os.getenv("WATCHDOG_CHECK_SECONDS") or "10") or 10
local deadLimit = tonumber(os.getenv("WATCHDOG_DEAD_CHECKS") or "6") or 6
local cooldown = tonumber(os.getenv("WATCHDOG_COOLDOWN_SECONDS") or "300") or 300
local maxFutile = tonumber(os.getenv("WATCHDOG_MAX_FUTILE_RESTARTS") or "3") or 3

local function sleep(s)
	os.execute((os.getenv("SLEEP") or "sleep") .. " " .. s)
end

-- Returns the virtual pad count and a signature of the real pads Steam could
-- source one from (joystick-handler devices minus the spurious ones above);
-- the signature is "" when no such pad is connected. -1 when unreadable.
local function scanDevices()
	local f = io.open(padsFile)
	if not f then
		return -1, ""
	end
	local virtual, sig = 0, ""
	local vendorProduct, name, handlers = "", "", ""
	local function flush()
		if name == "" then
			return
		end
		if name:find(padMark, 1, true) then
			virtual = virtual + 1
		elseif
			vendorProduct:sub(1, 4) ~= "28de"
			and not spuriousPads[vendorProduct]
			and (" " .. handlers .. " "):find("%sjs%d+%s")
			and not (" " .. handlers .. " "):find("%smouse%d+%s")
		then
			sig = sig .. vendorProduct .. ":" .. name .. ";"
		end
	end
	for line in f:lines() do
		if line:sub(1, 2) == "I:" then
			flush()
			vendorProduct = (line:match("Vendor=([0-9a-fA-F]+)") or ""):lower()
				.. ":"
				.. (line:match("Product=([0-9a-fA-F]+)") or ""):lower()
			name, handlers = "", ""
		elseif line:sub(1, 2) == "N:" then
			name = line:match('Name="(.*)"') or ""
		elseif line:sub(1, 2) == "H:" then
			handlers = line:match("^H:%s*Handlers=(.*)$") or ""
		end
	end
	flush()
	f:close()
	return virtual, sig
end

local function steamPid()
	local f = io.open((os.getenv("HOME") or "") .. "/.steam/steam.pid")
	if not f then
		return nil
	end
	local pid = (f:read("l") or ""):gsub("%s", "")
	f:close()
	if pid == "" then
		return nil
	end
	local c = io.open("/proc/" .. pid .. "/comm")
	if not c then
		return nil
	end
	local name = (c:read("l") or "")
	c:close()
	if name ~= "steam" then
		return nil
	end
	return pid
end

-- A game Steam launched runs under its reaper ("SteamLaunch AppId=N"). Steam
-- drops the virtual pad for a game with Steam Input off (Cassette Beasts),
-- which read as a dead Steam Input and restarted Big Picture -- killing the
-- game -- a minute after it started (2026-12-21). Never restart mid-game.
local function gameRunning()
	local pgrep = os.getenv("PGREP") or "pgrep"
	return os.execute(pgrep .. " -f 'SteamLaunch AppId=' >/dev/null 2>&1") == true
end

local function restart()
	local systemctl = os.getenv("SYSTEMCTL") or "systemctl"
	local pkill = os.getenv("PKILL") or "pkill"
	local unit = os.getenv("STEAM_UNIT") or "steam-bigpicture-autostart.service"
	local marker = os.getenv("WATCHDOG_MARKER") or "/tmp/steam-input-watchdog-restarting"
	print(os.date("%H:%M:%S steam-input-watchdog: no virtual gamepad, restarting " .. unit) .. "\n")
	-- Steam respawns itself outside the unit after a crash, so the unit's main pid
	-- no longer matches the live client and a plain restart reattaches to the dead
	-- input server. Stop, clear the leftovers, then start.
	-- The marker makes the unit's stop-post and pre-start shortcut syncs skip
	-- (console.nix): with a huge ROM library the full sync takes minutes and the
	-- "restart" left Big Picture down that long. Shortcut catch-up falls to the
	-- hourly bigpicture-steam-shortcuts.timer.
	os.execute("touch " .. marker)
	os.execute(systemctl .. " --user stop " .. unit)
	os.execute(pkill .. " -x steam; " .. pkill .. " -x steamwebhelper; true")
	sleep(5)
	os.execute(systemctl .. " --user start " .. unit)
	os.execute("rm -f " .. marker)
end

local dead, last, futile, armedPid, sigAtLastRestart, gaveUp = 0, 0, 0, nil, nil, false
while true do
	sleep(checkSeconds)
	local pid = steamPid()
	local n, sig = scanDevices()
	if n < 0 or not pid then
		dead, armedPid = 0, nil
	elseif gameRunning() then
		-- its pad may be gone on purpose; count afresh once the game ends
		dead, armedPid = 0, nil
	elseif n > 0 then
		dead, futile, armedPid, gaveUp = 0, 0, pid, false
	else
		-- No virtual pad. That is only a fault when Steam has something to
		-- source one from, or handed one out for this process before.
		if sig == "" and armedPid ~= pid then
			dead, futile, gaveUp = 0, 0, false
		else
			dead = dead + 1
		end
		if dead >= deadLimit and os.time() - last >= cooldown then
			if futile >= maxFutile and sig == sigAtLastRestart then
				if not gaveUp then
					gaveUp = true
					print(
						os.date(
							"%H:%M:%S steam-input-watchdog: "
								.. maxFutile
								.. " restarts produced no virtual gamepad; "
								.. "giving up until the connected pads change\n"
						)
					)
				end
				dead = 0
			else
				last = os.time()
				dead, gaveUp = 0, false
				futile = futile + 1
				sigAtLastRestart = sig
				restart()
				armedPid = nil
				sleep(60) -- let the client come back before counting again
			end
		end
	end
end
