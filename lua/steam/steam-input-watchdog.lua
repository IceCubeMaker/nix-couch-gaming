-- modules/console/steam-input-watchdog.nix: restart Big Picture when Steam Input
-- stops handing out virtual gamepads. Steam can survive its own game-stream
-- asserts (desktopstreamthread.cpp) with the client up but zero uinput pads:
-- every pad press then goes nowhere until someone restarts it.
local padsFile = "/proc/bus/input/devices"
local padMark = "Microsoft X-Box 360 pad"
local checkSeconds = tonumber(os.getenv("WATCHDOG_CHECK_SECONDS") or "10") or 10
local deadLimit = tonumber(os.getenv("WATCHDOG_DEAD_CHECKS") or "6") or 6
local cooldown = tonumber(os.getenv("WATCHDOG_COOLDOWN_SECONDS") or "300") or 300

local function sleep(s)
	os.execute((os.getenv("SLEEP") or "sleep") .. " " .. s)
end

local function padCount()
	local f = io.open(padsFile)
	if not f then
		return -1
	end
	local n = 0
	for line in f:lines() do
		if line:find(padMark, 1, true) then
			n = n + 1
		end
	end
	f:close()
	return n
end

local function steamRunning()
	local f = io.open((os.getenv("HOME") or "") .. "/.steam/steam.pid")
	if not f then
		return false
	end
	local pid = (f:read("l") or ""):gsub("%s", "")
	f:close()
	if pid == "" then
		return false
	end
	local c = io.open("/proc/" .. pid .. "/comm")
	if not c then
		return false
	end
	local name = (c:read("l") or "")
	c:close()
	return name == "steam"
end

local function restart()
	local systemctl = os.getenv("SYSTEMCTL") or "systemctl"
	local pkill = os.getenv("PKILL") or "pkill"
	local unit = os.getenv("STEAM_UNIT") or "steam-bigpicture-autostart.service"
	print(os.date("%H:%M:%S steam-input-watchdog: no virtual gamepad, restarting " .. unit) .. "\n")
	-- Steam respawns itself outside the unit after a crash, so the unit's main pid
	-- no longer matches the live client and a plain restart reattaches to the dead
	-- input server. Stop, clear the leftovers, then start.
	os.execute(systemctl .. " --user stop " .. unit)
	os.execute(pkill .. " -x steam; " .. pkill .. " -x steamwebhelper; true")
	sleep(5)
	os.execute(systemctl .. " --user start " .. unit)
end

local dead, last = 0, 0
while true do
	sleep(checkSeconds)
	local n = padCount()
	if n < 0 or not steamRunning() then
		dead = 0
	elseif n == 0 then
		dead = dead + 1
		if dead >= deadLimit and os.time() - last >= cooldown then
			last = os.time()
			dead = 0
			restart()
			sleep(60) -- let the client come back before counting again
		end
	else
		dead = 0
	end
end
