-- rom-list.lua — ROM list and local sidecar art from a plain folder scan.
--
-- No frontend metadata is involved: M.games(dir) walks the platform folder
-- recursively, takes files with ROM extensions (skipping hidden files/dirs
-- and .metadata), and pairs each with conventional sidecar art next to the
-- ROM or in the platform's .metadata/covers/. Steam grid images link to that
-- art directly; the fitted copies are made by bigpicture-steam-art-fit.lua.

local M = {}

local function shellQuote(s)
	return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function exists(path)
	local f = io.open(path, "rb")
	if f then
		f:close()
		return true
	end
	return false
end

-- A whitelist keeps cover thumbnails, saves and transfer leftovers out of
-- the tile list without having to maintain a denylist for every platform.
-- These are the extensions every platform accepts; each platform's own list
-- from modules/emulation/platforms.nix (BIGPICTURE_ROM_EXT, see
-- M.platformExtensions) is added on top, so a format only one platform uses
-- (Wii U .wux/.wua, 3DS .cia/.cci, ...) is found in subfolders too.
local ROM_EXT = {}
for e in
	([=[
rom zip 7z rar cue bin iso chd nes sfc smc gb gbc gba nds n3ds 3ds n64 z64
v64 rvz gc wbfs wad elf xci nsp pbp psx ps2 ppsspp exe adf dsk a26 a52 a78
col int nav ndd fba mame pak txz img ccd mdf mds nrg cdi gdi
pce tg16 gen md smd 32x gg sms ngp ngpc wsc neo
d64 prg tap tzx z80 cas
]=]):gmatch("%S+")
do
	ROM_EXT[e] = true
end

-- In a subfolder these belong to a DOS game (its setup/config helpers), they
-- are not games of their own, even though the DOS platform lists them.
local NEVER_NESTED = { bat = true, com = true, conf = true }

-- "key:.ext,.ext key2:.ext" (BIGPICTURE_ROM_EXT) -> { key = { ext = true } }
function M.platformExtensions(spec)
	local out = {}
	for key, exts in (spec or ""):gmatch("([^%s:]+):(%S+)") do
		out[key] = out[key] or {}
		for e in exts:gmatch("[^,]+") do
			e = e:gsub("^%.", ""):lower()
			if e ~= "" and not NEVER_NESTED[e] then
				out[key][e] = true
			end
		end
	end
	return out
end

-- One recursive find, NUL-separated so spaces and newlines in names survive.
-- -H: a platform folder that is a symlink (ROMs/SNES -> /mnt/big/SNES) is
-- followed; links inside the tree are not (no loops). The sync's own finds
-- use -H the same way.
-- extraExt: the platform's own extensions (set), on top of ROM_EXT.
local function romFiles(platformDir, extraExt)
	local out = {}
	local h = io.popen("find -H " .. shellQuote(platformDir) .. " -type f -print0 2>/dev/null")
	if not h then
		return out
	end
	local blob = h:read("*a")
	h:close()
	for path in (blob .. "\0"):gmatch("([^%z]+)%z") do
		local rel = path:sub(1, #platformDir) == platformDir and path:sub(#platformDir + 2) or path
		local visible = true
		for part in rel:gmatch("[^/]+") do
			if part:sub(1, 1) == "." then
				visible = false
				break
			end
		end
		if visible then
			local ext = (path:match("%.([%w]+)$") or ""):lower()
			if ROM_EXT[ext] or (extraExt and extraExt[ext]) then
				out[#out + 1] = path
			end
		end
	end
	table.sort(out)
	return out
end

-- Sidecar names and the asset kinds SLOTS below understands. Specific names
-- come before the plain <name>.png so they win for the same kind.
local ART = {
	{ "-boxFront", { "boxFront", "poster" } },
	{ "-box_front", { "box_front", "poster" } },
	{ "-boxart", { "boxFront" } },
	{ "-poster", { "poster" } },
	{ "-hero", { "background" } },
	{ "-background", { "background" } },
	{ "-banner", { "fanart" } },
	{ "-fanart", { "fanart" } },
	{ "-screenshot", { "screenshot" } },
	{ "-titlescreen", { "titlescreen" } },
	{ "-logo", { "logo" } },
	{ "-wheel", { "wheel" } },
	{ "-marquee", { "logo" } },
	{ "", { "boxFront", "poster" } },
}
local ART_EXT = { "png", "jpg", "jpeg" }

local function sidecarArt(platformDir, path, stem)
	local assets, romDir = {}, path:match("^(.*)/") or "."
	local dirs = { romDir, platformDir .. "/.metadata/covers" }
	for _, dir in ipairs(dirs) do
		for _, art in ipairs(ART) do
			for _, ext in ipairs(ART_EXT) do
				local src = dir .. "/" .. stem .. art[1] .. "." .. ext
				if exists(src) then
					for _, kind in ipairs(art[2]) do
						if not assets[kind] then
							assets[kind] = src
						end
					end
					break
				end
			end
		end
	end
	return assets
end

-- How titles looked before the 2026-12 cleanup below. The tile's Steam appid
-- (and with it its art, playtime and collections) is a hash of exe + this
-- name, so it keeps being computed from it; only the shown name changes.
local function legacyTitleFromStem(stem)
	local t = stem:gsub("^%d+%s*[-%.]%s*", ""):gsub("_", " ")
	t = t:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if t ~= "" then
		return t
	end
	return stem:gsub("_", " ")
end

-- A leading track/release number: "01 - Chrono_Trigger", "0003 - Yoshi
-- Touch & Go", "01. X", zero-padded "01-X". Numbers that belong to the title
-- stay: "4-in-1 Fun Pak", "10-Pin Bowling", "3-D Ultra Pinball", "1942",
-- "007 - The World Is Not Enough".
local function stripTrackNumber(stem)
	local num, rest = stem:match("^(%d+)%s+%-%s+(.+)$")
	if not num then
		num, rest = stem:match("^(%d+)%.%s*(%a.*)$")
	end
	if not num then
		num, rest = stem:match("^(0%d+)[-_]%s*(%a.*)$")
	end
	if not num or num == "007" or rest:match("^%l") or rest:match("^in%-") then
		return stem
	end
	return rest
end

-- No-Intro sorts by moving a leading article to the end of the name (or of
-- one " - " part): "Legend of Zelda, The - Link's Awakening" ->
-- "The Legend of Zelda - Link's Awakening", "Addams Family, The (USA)" ->
-- "The Addams Family (USA)".
local ARTICLES = { "The", "An", "A" }
function M.articleFirst(title)
	local parts = {}
	for part in (title .. " - "):gmatch("(.-) %- ") do
		for _, a in ipairs(ARTICLES) do
			local head, tail = part:match("^(.-), " .. a .. "( %(.*)$")
			if not head then
				head, tail = part:match("^(.-), " .. a .. "$"), ""
			end
			if head and head ~= "" then
				part = a .. " " .. head .. tail
				break
			end
		end
		parts[#parts + 1] = part
	end
	return table.concat(parts, " - ")
end

-- No-Intro writes a subtitle after " - ", official titles after ": ":
-- "The Legend of Zelda - Link's Awakening" -> "The Legend of Zelda: Link's
-- Awakening". Only the first " - " changes ("Pokemon - Red Version - X" ->
-- "Pokemon: Red Version - X"), and none when the part before it already has
-- a ":" or is empty.
function M.subtitleColon(title)
	local head, tail = title:match("^(.-) %- (.*)$")
	if not head or head == "" or head:find(":", 1, true) then
		return title
	end
	return head .. ": " .. tail
end

-- The shown name of a cleaned-up title: articles first, then the colon.
function M.displayTitle(title)
	return M.subtitleColon(M.articleFirst(title))
end

-- "01 - Chrono_Trigger" -> "Chrono Trigger"; keep the raw name if nothing
-- readable is left (e.g. "(Disc 1)" alone).
local function titleFromStem(stem)
	local t = stripTrackNumber(stem):gsub("_", " ")
	t = t:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if t == "" then
		t = stem:gsub("_", " ")
	end
	return M.displayTitle(t)
end

-- { { path, title, key, assets }, ... } for the platform folder, or nil when
-- the folder is missing or has no ROMs. `title` is the name to show, `key`
-- the legacy name the tile's appid is hashed from (see legacyTitleFromStem).
-- extraExt: optional set of the platform's own ROM extensions
-- (M.platformExtensions).
function M.games(platformDir, extraExt)
	platformDir = platformDir:gsub("/+$", "")
	local out = {}
	for _, path in ipairs(romFiles(platformDir, extraExt)) do
		local name = path:match("([^/]+)$") or path
		local stem = name:gsub("%.[%w]+$", "")
		out[#out + 1] = {
			path = path,
			title = titleFromStem(stem),
			key = legacyTitleFromStem(stem),
			assets = sidecarArt(platformDir, path, stem),
		}
	end
	if #out == 0 then
		return nil
	end
	return out
end

-- A multi-file disc image is one game: its sheet (.cue, .gdi, .m3u, .ccd,
-- .mds) is what an emulator opens, the files it names are its tracks. Given
-- the candidate paths, returns the set (keys lower-cased full paths) of the
-- files some sheet among them refers to, so they get no tile of their own.
local function sheetLines(path)
	local f = io.open(path, "rb")
	if not f then
		return function() end
	end
	local text = f:read(65536) or "" -- sheets are tiny; never slurp a mislabelled image
	f:close()
	return text:gsub("\r", ""):gmatch("[^\n]+")
end

function M.referenced(paths)
	local refs = {}
	local function add(dir, name)
		name = name:gsub("\\", "/"):gsub("^%s+", ""):gsub("%s+$", "")
		if name ~= "" then
			refs[(name:sub(1, 1) == "/" and name or dir .. "/" .. name):lower()] = true
		end
	end
	for _, path in ipairs(paths) do
		local ext = (path:match("%.([%w]+)$") or ""):lower()
		local dir = path:match("^(.*)/") or "."
		local stem = path:gsub("%.[%w]+$", "")
		if ext == "cue" then
			for line in sheetLines(path) do
				local name = line:match('^%s*FILE%s+"([^"]+)"') or line:match("^%s*FILE%s+(%S+)")
				if name then
					add(dir, name)
				end
			end
		elseif ext == "gdi" then
			for line in sheetLines(path) do
				local name = line:match('^%s*%d+%s+%d+%s+%d+%s+%d+%s+"([^"]+)"')
					or line:match("^%s*%d+%s+%d+%s+%d+%s+%d+%s+(%S+)")
				if name then
					add(dir, name)
				end
			end
		elseif ext == "m3u" then
			for line in sheetLines(path) do
				if not line:match("^%s*#") then
					add(dir, line)
				end
			end
		elseif ext == "ccd" then
			add(dir, stem:match("([^/]+)$") .. ".img")
			add(dir, stem:match("([^/]+)$") .. ".sub")
		elseif ext == "mds" then
			add(dir, stem:match("([^/]+)$") .. ".mdf")
		end
	end
	return refs
end

-- Steam grid slots: file suffix, the Steam-sized version
-- bigpicture-steam-art-fit.lua makes (nil: used as is), and the asset kinds
-- to take it from, best first.
M.SLOTS = {
	{ suffix = "p", fit = "portrait", size = "600x900", kinds = { "boxFront", "box_front", "poster" } },
	{ suffix = "", fit = "wide", size = "920x430", kinds = { "boxFront", "box_front", "poster" } },
	{
		suffix = "_hero",
		fit = "hero",
		size = "1920x620",
		kinds = { "background", "fanart", "screenshot", "titlescreen" },
	},
	{ suffix = "_logo", kinds = { "wheel", "logo" } }, -- transparent, any size works
}

-- Where the fitted copy of `src` for a slot lives:
-- <platform>/.metadata/covers/X.png -> <platform>/.metadata/steam/portrait/X.jpg
-- Sidecar art next to a ROM keeps its path inside the platform folder:
-- <platform>/sub/X.png -> <platform>/.metadata/steam/portrait/sidecar/sub/X.jpg
-- (deriving it from the art's grandparent folder put SNES/Tetris.png and
-- GB/Tetris.png both at ROMs/steam/portrait/Tetris.jpg, one cover for both).
function M.fitted(src, fit, platformDir)
	platformDir = platformDir and platformDir:gsub("/+$", "")
	if platformDir and src:sub(1, #platformDir + 1) == platformDir .. "/" then
		local rel = src:sub(#platformDir + 2)
		local cover = rel:match("^%.metadata/covers/([^/]+)$")
		local base = platformDir .. "/.metadata/steam/" .. fit .. "/"
		if cover then
			return base .. cover:gsub("%.%w+$", "") .. ".jpg"
		end
		return base .. "sidecar/" .. rel:gsub("%.%w+$", "") .. ".jpg"
	end
	local dir, name = src:match("^(.*)/[^/]+/([^/]+)$")
	if not dir then
		return nil
	end
	return dir .. "/steam/" .. fit .. "/" .. name:gsub("%.%w+$", "") .. ".jpg"
end

-- Appends shell commands to `cmds` that put a game's art into Steam's grid
-- folder: the fitted JPG (copied, replacing a raw link from an earlier run)
-- when bigpicture-steam-art-fit.lua has made it, else a link to the raw
-- scraped file. Real files someone put there by hand are never replaced.
function M.linkArt(assets, gridId, gridDir, cmds, quote, platformDir)
	for _, slot in ipairs(M.SLOTS) do
		local base = gridDir .. "/" .. gridId .. slot.suffix
		local png, jpg = quote(base .. ".png"), quote(base .. ".jpg")
		for _, kind in ipairs(slot.kinds) do
			local src = assets[kind]
			local fit = src and slot.fit and M.fitted(src, slot.fit, platformDir)
			if fit then
				cmds[#cmds + 1] = ("if [ -f %s ] && [ ! -e %s ] && { [ ! -e %s ] || [ -L %s ]; }; then cp %s %s.tmp && mv -f %s.tmp %s && rm -f %s; fi"):format(
					quote(fit),
					jpg,
					png,
					png,
					quote(fit),
					jpg,
					jpg,
					jpg,
					png
				)
			end
		end
		for _, kind in ipairs(slot.kinds) do
			local src = assets[kind]
			if src then
				cmds[#cmds + 1] = ("[ -e %s ] || [ -e %s ] || { [ -e %s ] && ln -sfn %s %s; }"):format(
					png,
					jpg,
					quote(src),
					quote(src),
					png
				)
			end
		end
	end
end

return M
