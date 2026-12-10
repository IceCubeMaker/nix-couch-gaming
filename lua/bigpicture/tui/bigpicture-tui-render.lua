-- bigpicture-tui-render.lua — drawing for the Big Picture TUI.
--
-- One scrolling list per section, same shape as pokemon-tui-render.lua: the
-- entry module owns state and keys, this owns what the screen looks like. The
-- section set is whatever bigpicture-tui-data.lua was told to load, so a
-- disabled part simply has no tab.
--
-- Visual style: a colored "spine" per game row (its own box-art color from
-- tile-colors.json when cached, a per-kind/per-console accent otherwise) so
-- the list reads like a shelf of games rather than a plain text menu, pill-
-- shaped section tabs, a bordered detail card with a matching banner, and
-- console-style "[key] action" footer hints.

local M = {}

local C = {
  header = 236, bar = 234, accent = 39, dim = 245, good = 42, bad = 196,
  title = 231, warn = 214, new = 220, key = 24,
}

-- Per-kind accents for the shelf spine when no box-art color is cached yet.
local KIND_COLOR = {
  steam = 68, gog = 135, itch = 208, desktop = 51,
}
-- Per-console accents for ROMs — a little retro-console color association,
-- falls back to a plain green for anything not listed.
local SYSTEM_COLOR = {
  nes = 196, famicom = 196, snes = 135, sfc = 135,
  n64 = 33, gc = 63, wii = 45, wiiu = 25, switch = 196,
  gb = 71, gbc = 172, gba = 34, nds = 39, n3ds = 214,
  genesis = 208, megadrive = 208, saturn = 27, psx = 27, ps1 = 27, ps2 = 39,
}

local SECTIONS = {
  games = "Games", music = "Music", news = "News", youtube = "YouTube",
  social = "Friends", pokemon = "Pokemon", mii = "Mii",
  netplay = "Netplay", captures = "Captures",
}

local function put(term, row, col, s, width, fg)
  if fg then term.fg(fg) end
  term.text(row, col, s, width)
  term.reset()
end

local function hex_to_rgb(hex)
  if type(hex) ~= "string" then return nil end
  local h = hex:match("^#?(%x%x%x%x%x%x)$")
  if not h then return nil end
  return tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16)
end

local function kind_color(g)
  if g.kind == "rom" then
    return SYSTEM_COLOR[(g.system or ""):lower()] or 82
  end
  return KIND_COLOR[g.kind] or C.title
end

local function clamp_sel(st, key, n, height)
  if n < 1 then st.sel[key] = 1; st.top[key] = 1; return 1, 1 end
  local sel = math.max(1, math.min(st.sel[key] or 1, n))
  st.sel[key] = sel
  local top = st.top[key] or 1
  if sel < top then top = sel end
  if sel >= top + height then top = sel - height + 1 end
  top = math.max(1, math.min(top, math.max(1, n - height + 1)))
  st.top[key] = top
  return sel, top
end

-- Two blank cells tinted with the row's own color (real box-art color when
-- cached and the terminal advertises 24-bit support, else the kind/console
-- accent) — a little "spine" so a scrolling list of plain text reads more
-- like a shelf of games.
local function draw_swatch(term, row, col, hex, fallback256)
  local r, g, b = hex_to_rgb(hex)
  if r and term.truecolor() then
    term.bg24(r, g, b)
    term.text(row, col, "  ", 2)
    term.reset()
    return
  end
  if fallback256 then
    term.bg(fallback256)
    term.text(row, col, "  ", 2)
    term.reset()
  end
end

-- Rows may carry a `.tag_fg`/`.tag_len` to color just the leading kind tag
-- differently from the rest of the line (e.g. a blue "STM", a green "SNES").
local function list(term, rows_data, sel, top, height, cols, row)
  for i = top, math.min(#rows_data, top + height - 1) do
    local r = rows_data[i]
    local y = row + (i - top)
    local selected = (i == sel)
    draw_swatch(term, y, 2, r.swatch, r.swatch_fallback)
    local prefix = selected and "\xe2\x96\xb8 " or "  " -- "▸ "
    local text_col = 5
    local avail = math.max(0, cols - text_col - 1)
    if selected then term.inverse(true) end
    if r.tag_fg and r.tag_len then
      local tag = r.text:sub(1, r.tag_len)
      local rest = r.text:sub(r.tag_len + 1)
      -- `avail`, not a tight tag_len+2 cap: term.text() truncates by BYTE
      -- length, and the selected-row "▸ " prefix is 4 bytes for 2 display
      -- columns — a tight cap sized in display columns would cut real
      -- trailing characters off a full-width tag like "SWITCH".
      put(term, y, text_col, prefix .. tag, avail, r.tag_fg)
      if selected then term.inverse(true) end
      put(term, y, text_col + r.tag_len + 2, rest, math.max(0, avail - r.tag_len - 2), r.fg)
    else
      put(term, y, text_col, prefix .. r.text, avail, r.fg)
    end
    if selected then term.inverse(false) end
  end
end

-- ── row builders ─────────────────────────────────────────────────────────────

local function tag_for(g)
  if g.kind == "rom" then return string.upper(g.system or "rom") end
  if g.kind == "steam" then return "STM" end
  if g.kind == "gog" then return "GOG" end
  if g.kind == "itch" then return "ITCH" end
  return "APP"
end

local function fmt_playtime(mins)
  mins = tonumber(mins) or 0
  if mins <= 0 then return "" end
  if mins < 60 then return mins .. "m" end
  local h, m = math.floor(mins / 60), mins % 60
  return m == 0 and (h .. "h") or ("%dh%dm"):format(h, m)
end

local function map(list_in, fn)
  local out = {}
  for _, item in ipairs(list_in or {}) do out[#out + 1] = fn(item) end
  return out
end

local function game_rows(data, filter)
  local games = data.games or {}
  games = data.filter_games and data.filter_games(games, filter) or games
  if #games == 0 then
    return { { text = "  No games match this filter.", fg = C.warn } }, games
  end
  return map(games, function(g)
    local tag = tag_for(g)
    local extra = {}
    if g.is_new then extra[#extra + 1] = "\xe2\x98\x85 NEW" end -- "★ NEW"
    local pt = fmt_playtime(g.playtime)
    if pt ~= "" then extra[#extra + 1] = pt end
    return {
      -- 6 wide: the longest real tag is "SWITCH" (tag_for() upper-cases
      -- g.system for ROMs) — anything shorter is just space-padded by %-6s,
      -- but a *longer* tag would silently split its own text across the two
      -- differently-colored segments below, so this must stay >= the widest
      -- tag_for() can actually return.
      text = ("%-6s %-44s %s"):format(tag, g.name, table.concat(extra, "  ")),
      fg = g.uninstalled and C.dim or C.title,
      tag_fg = g.uninstalled and C.dim or kind_color(g),
      tag_len = 6,
      swatch = g.color,
      swatch_fallback = kind_color(g),
    }
  end), games
end

local function music_rows(data)
  local m = data.music or {}
  if not m.ok then
    return { { text = "  Music is not configured (" .. tostring(m.reason or "?") .. ").", fg = C.warn } }
  end
  local rows = {}
  for _, a in ipairs(m.albums or {}) do
    rows[#rows + 1] = {
      text = ("%-44s %-22s %s"):format(a.name or "?", a.artist or "", a.year or ""),
      fg = C.title,
    }
  end
  if #rows == 0 then rows[1] = { text = "  No albums cached yet.", fg = C.warn } end
  return rows
end

local function news_rows(data)
  local n = data.news or { items = {} }
  local items = n.items or {}
  if #items == 0 then
    return { { text = "  No news cached yet.", fg = C.warn } }
  end
  -- newest first
  local sorted = {}
  for _, it in ipairs(items) do sorted[#sorted + 1] = it end
  table.sort(sorted, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
  return map(sorted, function(it)
    return {
      text = ("%-14s %s"):format(it.sourceName or it.source or "", it.title or "?"),
      fg = C.title,
    }
  end), sorted
end

local function youtube_rows(data)
  local vids = data.youtube or {}
  if #vids == 0 then return { { text = "  No YouTube cache yet.", fg = C.warn } } end
  return map(vids, function(v)
    return {
      text = ("%-44s %s"):format(v.title or v.name or v.id or "?", v.channel or v.author or ""),
      fg = C.title,
    }
  end)
end

local function netplay_rows(data)
  -- Same helper current_list() uses in bigpicture-tui.lua, so the row drawn
  -- at position i is always the same lobby the cursor at position i acts on.
  local lobbies = data.netplay_lobbies and data.netplay_lobbies(data.netplay) or {}
  local rows = {}
  for _, l in ipairs(lobbies) do
    rows[#rows + 1] = {
      text = ("%-38s %-14s %2d players  %s"):format(l.game or l.rom_id, l.detail or "", l.players or 0, l.host or ""),
      fg = C.title,
    }
  end
  if #rows == 0 then rows[1] = { text = "  No open netplay lobbies.", fg = C.dim } end
  return rows
end

local function captures_rows(data)
  local caps = data.captures or {}
  if #caps == 0 then return { { text = "  No captures indexed.", fg = C.warn } } end
  return map(caps, function(c)
    local path = c.path or c.file or ""
    local name = c.title or path:match("([^/]+)$") or "?"
    return { text = ("%-50s %s"):format(name, c.game or c.system or ""), fg = C.title }
  end)
end

local ROW_BUILDERS = {
  games = game_rows, music = music_rows, news = news_rows,
  youtube = youtube_rows, netplay = netplay_rows, captures = captures_rows,
}

-- ── chrome ───────────────────────────────────────────────────────────────────

function M.header(term, st, data, cols)
  term.bg(C.header)
  local title = "  \xe2\x97\x86  Big Picture" -- "  ◆  Big Picture"
  if st.section == "games" and data.games then
    title = title .. ("   %d games"):format(#data.games)
  end
  put(term, 1, 1, title .. string.rep(" ", math.max(0, cols - #title)), cols, C.title)
  term.reset()

  -- Section tabs as pills: the active one filled solid in the accent color,
  -- the rest dim text on a slightly darker strip than the title bar above.
  term.bg(C.bar)
  term.text(2, 1, string.rep(" ", cols), cols)
  term.reset()
  local col = 2
  for i, id in ipairs(data.sections) do
    local seg = (" %d %s "):format(i, SECTIONS[id] or id)
    if col + #seg > cols then break end
    if id == st.section then
      term.bg(C.accent); term.fg(C.header); term.bold(true)
    else
      term.bg(C.bar); term.fg(C.dim)
    end
    term.text(2, col, seg, #seg)
    term.reset()
    col = col + #seg + 1
  end
end

local HINTS = {
  games = { { "j/k", "move" }, { "l", "launch" }, { "i", "install" }, { "Enter", "detail" },
            { "f", "filter" }, { "Tab", "section" }, { "r", "refresh" }, { "q", "quit" } },
  news = { { "j/k", "move" }, { "Enter", "open in browser" }, { "Tab", "section" },
           { "r", "refresh" }, { "q", "quit" } },
  music = { { "j/k", "move" }, { "Tab", "section" }, { "r", "refresh" }, { "q", "quit" } },
  netplay = { { "j/k", "move" }, { "Tab", "section" }, { "r", "refresh" }, { "q", "quit" } },
}
local DEFAULT_HINT = { { "j/k", "move" }, { "Tab", "section" }, { "r", "refresh" }, { "q", "quit" } }

-- "[key] action" console-style button prompts instead of a plain text line.
function M.footer(term, st, data, rows, cols)
  term.text(rows, 1, string.rep(" ", cols), cols)
  local col = 2
  for _, kv in ipairs(HINTS[st.section] or DEFAULT_HINT) do
    local key, action = kv[1], kv[2]
    local seg = "[" .. key .. "] " .. action
    if col + #seg + 2 > cols then break end
    term.bg(C.key); term.fg(C.title); term.bold(true)
    term.text(rows, col, "[" .. key .. "]", #key + 2)
    term.reset()
    term.fg(C.dim)
    term.text(rows, col + #key + 2, " " .. action, #action + 1)
    term.reset()
    col = col + #seg + 2
  end
  if st.message and st.message ~= "" then
    local fg = st.message_bad and C.bad or C.good
    put(term, rows - 1, 2, st.message, cols - 3, fg)
  end
end

-- ── detail card ──────────────────────────────────────────────────────────────

local function field(term, row, col, label, value, w)
  put(term, row, col, label, 14, C.dim)
  put(term, row, col + 14, value or "", w - 16, C.title)
end

local function rel_time(ts)
  if not ts then return "" end
  local days = math.floor((os.time() - ts) / 86400)
  if days <= 0 then return "today" end
  if days == 1 then return "yesterday" end
  if days < 30 then return days .. " days ago" end
  return os.date("%Y-%m-%d", ts)
end

-- Bypasses term.text()'s width check on purpose: it truncates by BYTE
-- length, and every character here is a 3-byte box-drawing glyph for 1
-- display column — passing a display-column width (w) would cut the line to
-- roughly a third of its real length. The strings built below are already
-- exactly w display columns wide, so no truncation is needed or wanted.
local function draw_border(term, top, left, w, h, fg)
  local hline = string.rep("\xe2\x94\x80", w - 2) -- "─"
  term.fg(fg)
  term.at(top, left); term.write("\xe2\x94\x8c" .. hline .. "\xe2\x94\x90") -- "┌…┐"
  for y = top + 1, top + h - 2 do
    term.at(y, left); term.write("\xe2\x94\x82") -- "│"
    term.at(y, left + w - 1); term.write("\xe2\x94\x82")
  end
  term.at(top + h - 1, left); term.write("\xe2\x94\x94" .. hline .. "\xe2\x94\x98") -- "└…┘"
  term.reset()
end

local function detail_games(term, st, data, rows, cols)
  local filter = data.filter or "all"
  local games = data.filter_games and data.filter_games(data.games or {}, filter) or (data.games or {})
  local g = games[st.sel.games or 1]
  if not g then return end
  local w, h = math.min(cols - 4, 84), 20
  local top = math.max(1, math.floor((rows - h) / 2))
  local left = math.max(1, math.floor((cols - w) / 2))

  -- panel fill
  term.bg(C.header)
  local blank = string.rep(" ", w)
  for y = top, top + h - 1 do put(term, y, left, blank, w, C.title) end
  term.reset()

  -- banner: the game's own box-art color (or its kind/console accent), with
  -- the name laid over it — the closest a text UI gets to cover art.
  local r, gg, b = hex_to_rgb(g.color)
  local function banner_bg()
    if r and term.truecolor() then term.bg24(r, gg, b) else term.bg(kind_color(g)) end
  end
  banner_bg()
  term.text(top + 1, left + 1, string.rep(" ", w - 2), w - 2)
  term.reset()
  banner_bg() -- put() ends with term.reset(), so the bg must be set again
  put(term, top + 1, left + 3, g.name or "?", w - 6, C.title)
  term.reset()

  term.bg(C.header)
  draw_border(term, top, left, w, h, C.accent)
  term.reset()

  local kind = g.kind == "rom" and ("ROM \xc2\xb7 " .. string.upper(g.system or "?")) or string.upper(g.kind)
  field(term, top + 3, left + 2, "Kind", kind, w - 4)
  field(term, top + 4, left + 2, "Playtime", fmt_playtime(g.playtime) ~= "" and fmt_playtime(g.playtime) or "-", w - 4)
  field(term, top + 5, left + 2, "Last played", g.last_played and rel_time(g.last_played) or "-", w - 4)
  field(term, top + 6, left + 2, "Location", g.path or (g.appid and ("steam app " .. g.appid)) or "-", w - 4)

  local meta = (data.metadata or {})[g.raw_name or ""]
  if meta then
    field(term, top + 8, left + 2, "Save", meta.summary or "", w - 4)
    local dy = top + 9
    for _, f in ipairs(meta.fields or {}) do
      if dy > top + h - 4 then break end
      field(term, dy, left + 2, f.l or "", f.v or "", w - 4)
      dy = dy + 1
    end
  end

  local launch = data.launcher and data.launcher.command_for and data.launcher.command_for(g)
  field(term, top + h - 3, left + 2, "Launches", launch or "n/a", w - 4)
  put(term, top + h - 2, left + 2, "Enter/Esc close", w - 4, C.dim)
end

function M.detail(term, st, data, rows, cols)
  if st.section == "games" then detail_games(term, st, data, rows, cols) end
end

function M.draw(term, st, data, rows, cols)
  term.clear()
  M.header(term, st, data, cols)
  local height = rows - 4
  local builder = ROW_BUILDERS[st.section]
  local rows_data = builder and builder(data, data.filter) or
    { { text = "  This section has no terminal view yet.", fg = C.warn } }
  local sel, top = clamp_sel(st, st.section, #rows_data, height)
  list(term, rows_data, sel, top, height, cols, 3)
  M.footer(term, st, data, rows, cols)
  if st.detail then M.detail(term, st, data, rows, cols) end
  term.at(rows, cols)
end

return M
