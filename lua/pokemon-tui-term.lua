-- pokemon-tui-term.lua — terminal primitives for the Pokémon TUI.
--
-- No ncurses binding: the TUI drives the terminal directly with ANSI escapes
-- and `stty`. This module owns the raw-mode lifecycle, screen size, cursor
-- placement and key decoding (including arrow keys), so the render and entry
-- modules stay pure-ish and portable.

local M = {}

local active = false

local function out(s)
  io.stdout:write(s)
end

-- Translate a raw byte stream into a named key. Arrow keys arrive as
-- ESC [ A/B/C/D (or ESC O A.. on some terminals).
local function decode_key(first)
  if first == "\27" then
    local second = io.read(1)
    if second == "[" or second == "O" then
      local third = io.read(1)
      -- SGR mouse report: ESC [ < button ; col ; row M (press) or m (release).
      -- Parsed here rather than in each TUI because it is terminal grammar; the
      -- event itself is left in M.mouse for whoever handles the "mouse" key.
      if third == "<" then
        local seq = {}
        local c = io.read(1)
        while c and not c:match("[Mm]") do seq[#seq + 1] = c; c = io.read(1) end
        local b, col, row = table.concat(seq):match("^(%d+);(%d+);(%d+)$")
        if not b then return "mouse-bad" end
        M.mouse = { button = tonumber(b) % 32, wheel = tonumber(b) >= 64,
                    col = tonumber(col), row = tonumber(row), press = c == "M" }
        return "mouse"
      end
      local map = { A = "up", B = "down", C = "right", D = "left", H = "home", F = "end" }
      if map[third] then return map[third] end
      -- CSI with a parameter (ESC [ 5 ~ etc.): consume up to the final '~'
      -- and name the keys a gamepad maps to (PageUp/PageDown/Home/End).
      if third and third:match("%d") then
        local c = io.read(1)
        while c and c ~= "~" do c = io.read(1) end
        local named = { ["5"] = "pageup", ["6"] = "pagedown",
                        ["1"] = "home", ["4"] = "end",
                        ["7"] = "home", ["8"] = "end" }
        return named[third] or ("esc-" .. third)
      end
      return ("esc-" .. (third or ""))
    end
    return "esc"
  elseif first == "\r" or first == "\n" then
    return "enter"
  elseif first == "\9" then
    return "tab"
  elseif first == "\127" or first == "\8" then
    return "backspace"
  elseif first == "\3" then
    return "ctrl-c"
  end
  return first
end

function M.init()
  if active then return end
  out("\27[?1049h")   -- alternate screen buffer
  out("\27[?25l")     -- hide cursor
  out("\27[2J\27[H")  -- clear + home
  os.execute("stty raw -echo 2>/dev/null")
  -- `stty raw` resets min/time, so a timeout set before (or across an editor
  -- shelling out and coming back) has to be re-applied here.
  if M._timed then M.set_read_timeout(M._deci) end
  if M._mouse then M.mouse_mode(true) end
  io.stdout:setvbuf("no")
  active = true
  -- Always restore the terminal, even on an error or a hard exit().
  local function restore()
    if active then
      active = false
      if M._mouse then out("\27[?1006l\27[?1000l") end
      out("\27[?25h\27[?1049l")
      io.stdout:flush()
      os.execute("stty sane 2>/dev/null")
    end
  end
  M._restore = restore
  -- Lua 5.1/5.3: no atexit; wrap exits by overriding os.exit once.
  local real_exit = os.exit
  os.exit = function(code, ...)
    restore()
    return real_exit(code, ...)
  end
end

function M.shutdown()
  if M._restore then M._restore() end
end

function M.size()
  local h = io.popen("stty size 2>/dev/null")
  if not h then return 24, 80 end
  local line = h:read("*l")
  h:close()
  local rows, cols = (line or ""):match("^(%d+)%s+(%d+)$")
  return tonumber(rows) or 24, tonumber(cols) or 80
end

function M.at(row, col)
  out(("\27[%d;%dH"):format(row, col))
end

function M.clear()
  out("\27[2J\27[H")
end

function M.write(s)
  out(s)
end

function M.move(row, col)
  out(("\27[%d;%dH"):format(row, col))
end

function M.fg(idx) out(("\27[38;5;%dm"):format(idx)) end
function M.bg(idx) out(("\27[48;5;%dm"):format(idx)) end
-- 24-bit true-color variants, for tinting UI from real box-art colors
-- (tile-colors.json). Callers should gate use on M.truecolor() and fall back
-- to the 256-color M.fg/M.bg palette for terminals that don't advertise it.
function M.fg24(r, g, b) out(("\27[38;2;%d;%d;%dm"):format(r, g, b)) end
function M.bg24(r, g, b) out(("\27[48;2;%d;%d;%dm"):format(r, g, b)) end
function M.reset() out("\27[0m") end
function M.bold(on) out(on and "\27[1m" or "\27[22m") end
function M.inverse(on) out(on and "\27[7m" or "\27[27m") end

-- Best-effort 24-bit color support check ($COLORTERM=truecolor/24bit — set by
-- kitty, alacritty, foot, wezterm, and gnome-terminal/konsole for years now).
-- Not authoritative, just a reasonable default: an unset/older terminal falls
-- back to the 256-color palette, which every caller already uses elsewhere.
function M.truecolor()
  local ct = (os.getenv("COLORTERM") or ""):lower()
  return ct == "truecolor" or ct == "24bit"
end

-- Timed reads, for a TUI that has to notice something other than a keypress
-- (the config tree watches the checkout for changes). `min 0 time N` makes a
-- read give up after N/10 seconds, and readkey reports that as "timeout"
-- instead of "quit" — only while a timeout is set, so the TUIs that never call
-- this keep seeing a closed stdin as "quit".
-- Mouse reporting, in SGR mode so columns past 223 still work. Inside tmux this
-- is also what makes tmux hand clicks to the pane instead of using them itself.
function M.mouse_mode(on)
  M._mouse = on and true or false
  out(on and "\27[?1000h\27[?1006h" or "\27[?1006l\27[?1000l")
end

function M.set_read_timeout(deci)
  M._timed, M._deci = (deci or 0) > 0, deci
  if M._timed then
    os.execute(("stty raw -echo min 0 time %d 2>/dev/null"):format(deci))
  else
    os.execute("stty raw -echo min 1 time 0 2>/dev/null")
  end
end

function M.readkey()
  local k = io.read(1)
  if not k then return M._timed and "timeout" or "quit" end
  return decode_key(k)
end

-- Draw a string at an absolute position, truncated to `width` display cells
-- (byte length is a fine approximation for the ASCII-heavy TUI chrome).
function M.text(row, col, s, width)
  if width and #s > width then s = s:sub(1, width) end
  M.at(row, col)
  out(s)
end

return M
