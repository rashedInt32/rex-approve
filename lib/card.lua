-- card.lua: rex-approve's review card as a Rex block, for Rex 1.1 and later.
-- It shows one permission ask in full, in a float.
--
-- It follows lib/card.py, which older versions of Rex still use. The palette
-- has one line per row. This card shows the whole request in monospace: the
-- full command, or the diff of an edit. Anything that could hide or disguise
-- text (escape codes, carriage returns, bidi marks, zero-width and non-ASCII
-- characters) is highlighted, so what I read is what runs.
--
-- Keys: y allow · n deny · d deny with a note · g go to the pane · esc later.
--
-- It won't take an answer I didn't mean:
--   * It arms only once my typing has paused for ARM_S. Keys before that were
--     typed for something else, and each one restarts the wait.
--   * y works only once the whole request has been on screen while armed. If
--     the float is too small or resizes, I have to see it again.
--   * A paste never answers.
--   * If the float loses the keyboard, a banner says so.
--
-- It writes one JSON answer to the hook's FIFO and closes. It has no method
-- that answers, and it keeps the request out of self.state, which Rex saves
-- to disk. If anything here fails, nothing is written, and Claude's own
-- dialog still has the question.
--
-- init.lua declares it with rex.plugin. Options: { input = I, fifo = F }, two
-- files in the hook's temp folder.

local FLAVOR = "rashedint32.rex-approve.card"

local ARM_S = 0.6               -- quiet time before keys count
local TICK_S = 0.1              -- how often it looks whether that time is up
local WHY_ROWS = 2              -- most rows Claude's own note may take
local MIN_COLS = 28             -- narrower than this, rows would be cut off
local CONTEXT = 2               -- unchanged lines around a change in a diff
local DIFF_CELLS = 1000000      -- past this, a diff is all old lines, then all new

local M = { FLAVOR = FLAVOR }

-- ---------------------------------------------------------------------------
-- Text -> rows. A row is a list of { text, style name } spans.
-- ---------------------------------------------------------------------------

local NAMES = { [0] = "NUL", [7] = "BEL", [8] = "BS", [9] = "TAB", [13] = "CR",
                [27] = "ESC", [127] = "DEL" }

-- The non-ASCII characters shown as themselves, still highlighted. Everything
-- else shows as its code, such as ⟨U+202E⟩. A list of what is visible, not of
-- what hides: a character nobody thought of shows its code. tests/card_lua.bats
-- checks every character here against Unicode's own categories.
local VISIBLE = {
  { 0xA1, 0xAC }, { 0xAE, 0x2FF }, { 0x391, 0x3A1 }, { 0x3A3, 0x482 }, { 0x48A, 0x52F },
  { 0x2010, 0x2027 }, { 0x2030, 0x205E }, { 0x20A0, 0x20C0 }, { 0x2190, 0x23FF },
  { 0x2500, 0x27BF }, { 0x3001, 0x3029 }, { 0x3041, 0x3096 }, { 0x30A0, 0x30FF },
  { 0x3400, 0x4DBF }, { 0x4E00, 0x9FFF }, { 0xAC00, 0xD7A3 }, { 0xFF01, 0xFF60 },
  { 0x1F300, 0x1F3FA }, { 0x1F400, 0x1F64F }, { 0x1F680, 0x1F6D7 }, { 0x1F900, 0x1F9FF },
}

function M.visible(code)
  for _, r in ipairs(VISIBLE) do
    if code >= r[1] and code <= r[2] then return true end
  end
  return false
end

-- The character at byte i: its code and its last byte. nil for a byte that
-- isn't valid UTF-8, including overlong forms and surrogates.
local function decode(s, i)
  local b = s:byte(i)
  if b < 0x80 then return b, i end
  local n, code, least
  if b >= 0xC2 and b <= 0xDF then n, code, least = 1, b - 0xC0, 0x80
  elseif b >= 0xE0 and b <= 0xEF then n, code, least = 2, b - 0xE0, 0x800
  elseif b >= 0xF0 and b <= 0xF4 then n, code, least = 3, b - 0xF0, 0x10000
  else return nil, i end
  for k = 1, n do
    local c = s:byte(i + k)
    if not c or c < 0x80 or c > 0xBF then return nil, i end
    code = code * 64 + (c - 0x80)
  end
  if code < least or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then return nil, i end
  return code, i + n
end

-- One logical line as cells { text, width, odd }, which never split. Returns
-- nil for a line of plain ASCII, which needs none.
local function cells(line)
  if not line:find("[^\32-\126]") then return nil end
  local out, i = {}, 1
  while i <= #line do
    local code, last = decode(line, i)
    local text = line:sub(i, last)
    if code and code >= 32 and code < 127 then
      out[#out + 1] = { text, 1, false }
    elseif code and M.visible(code) then
      out[#out + 1] = { text, math.max(1, rex.text.width(text)), true }
    else
      local name = code and (NAMES[code] or ("U+%04X"):format(code)) or ("0x%02X"):format(line:byte(i))
      out[#out + 1] = { "⟨" .. name .. "⟩", #name + 2, true }
    end
    i = last + 1
  end
  return out
end

-- Where to break n cells into rows of at most width columns, as { from, to }
-- pairs. Later rows lose two columns to a "↪ " marker. Breaks after a space
-- when one sits in the last 40% of the row, so words stay whole.
local function breaks(n, width_of, is_space, width)
  local rows, from, used = {}, 1, 0
  for i = 1, n do
    local w = width_of(i)
    local avail = #rows == 0 and width or width - 2
    if used + w > avail and i > from then
      local cut, sum = i - 1, used
      for k = i - 1, from, -1 do
        if is_space(k) then
          if sum >= avail * 0.6 then cut = k end
          break
        end
        sum = sum - width_of(k)
      end
      rows[#rows + 1] = { from, cut }
      from, used = cut + 1, 0
      for k = from, i - 1 do used = used + width_of(k) end
    end
    used = used + w
  end
  rows[#rows + 1] = { from, n }
  return rows
end

-- One logical line, added to out as rows. Returns whether anything in it had
-- to be highlighted. A space at a soft break shows as ␣, so the rows read
-- back as exactly the text.
local function add_line(out, line, style, width)
  local cs = cells(line)
  local function is_space(i)
    if cs then return cs[i][1] == " " end
    return line:byte(i) == 32
  end
  local n = cs and #cs or #line
  local rows
  if not cs and n <= width then
    rows = { { 1, n } }
  else
    rows = breaks(n, function(i) return cs and cs[i][2] or 1 end, is_space, width)
  end
  for r, span in ipairs(rows) do
    local from, to = span[1], span[2]
    local row = {}
    if r > 1 then row[1] = { "↪ ", "muted" } end
    local marked = r < #rows and to >= from and is_space(to)
    if marked then to = to - 1 end
    if cs then
      for i = from, to do
        local st, prev = cs[i][3] and "warn" or style, row[#row]
        if prev and prev[2] == st and not (r > 1 and #row == 1) then
          prev[1] = prev[1] .. cs[i][1]
        else
          row[#row + 1] = { cs[i][1], st }
        end
      end
    elseif to >= from then
      row[#row + 1] = { line:sub(from, to), style }
    end
    if marked then row[#row + 1] = { "␣", "muted" } end
    out[#out + 1] = row
  end
  return cs ~= nil
end

local function lines_of(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do out[#out + 1] = line end
  return out
end

-- ---------------------------------------------------------------------------
-- What the ask is about, as logical lines { text, style name }.
-- ---------------------------------------------------------------------------

-- The lines of a and b as { sign, line }: " " in both, "-" only in a, "+"
-- only in b. Every line of both is there, whatever the size.
local function diff_ops(a, b)
  local ops, first = {}, 0
  while first < #a and first < #b and a[first + 1] == b[first + 1] do first = first + 1 end
  local ea, eb = #a, #b
  while ea > first and eb > first and a[ea] == b[eb] do ea, eb = ea - 1, eb - 1 end

  for i = 1, first do ops[#ops + 1] = { " ", a[i] } end
  local n, m = ea - first, eb - first
  local i, j = 1, 1
  if n * m <= DIFF_CELLS then
    -- len[x][y]: the longest run of lines that a from x and b from y share.
    local len = { [n + 1] = {} }
    for x = n, 1, -1 do
      local row, below = {}, len[x + 1]
      for y = m, 1, -1 do
        if a[first + x] == b[first + y] then row[y] = (below[y + 1] or 0) + 1
        else row[y] = math.max(below[y] or 0, row[y + 1] or 0) end
      end
      len[x] = row
    end
    while i <= n and j <= m do
      if a[first + i] == b[first + j] then
        ops[#ops + 1] = { " ", a[first + i] }
        i, j = i + 1, j + 1
      elseif (len[i + 1][j] or 0) >= (len[i][j + 1] or 0) then
        ops[#ops + 1] = { "-", a[first + i] }
        i = i + 1
      else
        ops[#ops + 1] = { "+", b[first + j] }
        j = j + 1
      end
    end
  end
  for x = i, n do ops[#ops + 1] = { "-", a[first + x] } end
  for y = j, m do ops[#ops + 1] = { "+", b[first + y] } end
  for x = ea + 1, #a do ops[#ops + 1] = { " ", a[x] } end
  return ops
end
M.diff_ops = diff_ops

local function range(start, count)
  if count == 1 then return tostring(start) end
  return (count == 0 and start - 1 or start) .. "," .. count
end

local SIGN_STYLE = { ["+"] = "lime", ["-"] = "pink", [" "] = "text" }

-- An edit as a unified diff, added to out.
local function add_diff(out, old, new)
  local ops = diff_ops(lines_of(old), lines_of(new))
  local near, changed = {}, false
  for i, op in ipairs(ops) do
    if op[1] ~= " " then
      changed = true
      for k = i - CONTEXT, i + CONTEXT do near[k] = true end
    end
  end
  if not changed then out[#out + 1] = { "(no change)", "muted" } end
  local at_a, at_b, i = 1, 1, 1
  while i <= #ops do
    if not near[i] then
      at_a, at_b, i = at_a + 1, at_b + 1, i + 1
    else
      local stop, in_a, in_b = i, 0, 0
      while stop <= #ops and near[stop] do
        if ops[stop][1] ~= "+" then in_a = in_a + 1 end
        if ops[stop][1] ~= "-" then in_b = in_b + 1 end
        stop = stop + 1
      end
      out[#out + 1] = { ("@@ -%s +%s @@"):format(range(at_a, in_a), range(at_b, in_b)), "violet" }
      for k = i, stop - 1 do out[#out + 1] = { ops[k][1] .. ops[k][2], SIGN_STYLE[ops[k][1]] } end
      at_a, at_b, i = at_a + in_a, at_b + in_b, stop
    end
  end
end

local function all_strings(...)
  for i = 1, select("#", ...) do
    if type((select(i, ...))) ~= "string" then return false end
  end
  return true
end

local function body_pieces(d)
  local tool = d.tool_name
  local ti = type(d.tool_input) == "table" and d.tool_input or {}
  local out = {}
  local function add(text, style)
    for _, line in ipairs(lines_of(text)) do out[#out + 1] = { line, style } end
  end
  if tool == "Bash" and all_strings(ti.command) then
    add(ti.command, "bold")
  elseif tool == "Edit" and all_strings(ti.file_path, ti.old_string, ti.new_string) then
    add(ti.file_path, "cyan")
    if ti.replace_all == true then add("(every match in the file)", "muted") end
    add_diff(out, ti.old_string, ti.new_string)
  elseif tool == "Write" and all_strings(ti.file_path, ti.content) then
    add(ti.file_path, "cyan")
    for _, line in ipairs(lines_of(ti.content)) do out[#out + 1] = { "+" .. line, "lime" } end
  elseif tool == "WebFetch" and all_strings(ti.url, ti.prompt) then
    add(ti.url, "cyan")
    add(ti.prompt, "text")
  elseif next(ti) == nil and type(d.tool_input) == "table" then
    add("(no arguments)", "muted")
  else
    -- Everything else as JSON, laid out by the hook's jq. Lua would lose the
    -- order of the members and the digits of long numbers.
    if type(d.pretty) ~= "string" or d.pretty == "" then error("no text for this request", 0) end
    add(d.pretty, "text")
  end
  return out
end

-- Things about a Bash call that change what it means to allow it.
local function flags(ti)
  local out = {}
  if ti.dangerouslyDisableSandbox == true then out[#out + 1] = "runs outside the sandbox" end
  if ti.run_in_background == true then out[#out + 1] = "runs in the background" end
  return out
end

local function tilde(path)
  local home = os.getenv("HOME") or ""
  if home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

-- ---------------------------------------------------------------------------
-- The screen. c is the card's memory, self.cache in Rex:
--   d        the request
--   top      the first body row on screen
--   armed    keys count
--   seen_end the whole request has been on screen while armed
--   focused  the float has the keyboard, until Rex says otherwise
-- ---------------------------------------------------------------------------

local function str(v) return type(v) == "string" and v or "" end

local function head(c, W)
  local d = c.d
  local ti = type(d.tool_input) == "table" and d.tool_input or {}
  local label = str(d.label) ~= "" and d.label or str(d.tool_name) ~= "" and d.tool_name or "?"
  local named = {}
  add_line(named, label, "title", W - 14)
  local rows = { { { "● ", "violet" }, { "Claude asks: ", "text" } } }
  for _, span in ipairs(named[1]) do rows[1][#rows[1] + 1] = span end
  if not c.focused then
    rows[#rows + 1] = { { " ⚠ This window doesn't have your keyboard. Click it, then answer. ", "warn" } }
  end

  -- Where Claude is. The dots are the card's own, so each part is checked for
  -- odd characters by itself.
  local where, used = {}, 0
  for _, part in ipairs({ str(d.session), str(d.pane), tilde(str(d.cwd)) }) do
    if part ~= "" then
      local r = {}
      add_line(r, part, "muted", W)
      local width = 0
      for _, span in ipairs(r[1]) do width = width + rex.text.width(span[1]) end
      if #where > 0 and #r == 1 and used + 3 + width <= W then
        local row = where[#where]
        row[#row + 1] = { " · ", "muted" }
        for _, span in ipairs(r[1]) do row[#row + 1] = span end
        used = used + 3 + width
      else
        for _, row in ipairs(r) do where[#where + 1] = row end
        used = #r == 1 and width or W
      end
    end
  end
  for _, row in ipairs(where) do rows[#rows + 1] = row end

  if str(ti.description) ~= "" then   -- Claude's own words, so labelled, and kept short
    local why = {}
    for _, line in ipairs(lines_of("Claude says: " .. ti.description)) do add_line(why, line, "said", W - 2) end
    for i = 1, math.min(#why, WHY_ROWS) do rows[#rows + 1] = why[i] end
    if #why > WHY_ROWS then
      local last = rows[#rows]
      last[#last + 1] = { " …", "muted" }
    end
  end
  for _, flag in ipairs(flags(ti)) do rows[#rows + 1] = { { " ⚠ " .. flag .. " ", "warn" } } end
  return rows
end

local function footer(c, W)
  if c.noting then return { {}, {} } end   -- Rex draws the note's prompt there
  local y_off = not c.seen_end
  local keys = { { "y", "allow", "lime", y_off }, { "n", "deny", "pink" },
                 { "d", "deny with a note", "pink", false, "note" },
                 { "g", "go to the pane", "cyan", false, "pane" }, { "esc", "later", "muted" } }
  local width = 0
  for _, k in ipairs(keys) do width = width + #k[1] + #k[2] + 4 end
  local row = {}
  for i, k in ipairs(keys) do
    if i > 1 then row[#row + 1] = { "   ", "text" } end
    row[#row + 1] = { k[1], (k[4] or not c.armed) and "muted" or k[3] .. "_key" }
    row[#row + 1] = { " " .. (width > W and k[5] or k[2]), c.armed and "text" or "muted" }
  end
  local hint = {}
  if c.armed and y_off then hint[1] = { "scroll to the end to allow", c.hint and "pink" or "muted" } end
  return { row, hint }
end

-- The screen as rows, for a float of cols by height. No height means no limit,
-- for tests.
function M.screen(c, cols, height)
  local W = math.max(24, cols - 4)
  if c.cols ~= cols or c.height ~= height then   -- what I saw was a different frame
    c.cols, c.height, c.seen_end = cols, height, false
    c.body, c.odd = {}, false
    for _, piece in ipairs(c.pieces) do
      if add_line(c.body, piece[1], piece[2], W) then c.odd = true end
    end
  end
  local body = c.body
  local top_rows = head(c, W)
  if c.odd then
    top_rows[#top_rows + 1] = { { " ⚠ hidden or non-ASCII characters below are highlighted ", "warn" } }
  end

  -- Fixed rows: a blank top line, the head, two rules, two footer rows.
  local room = height and height - (1 + #top_rows + 2 + 2) or #body
  c.too_small = room < 1 or cols < MIN_COLS
  local rows = { {} }
  if c.too_small then
    c.seen_end = false
    for i = 1, math.min(#top_rows, math.max(0, height - 2)) do rows[#rows + 1] = top_rows[i] end
    rows[#rows + 1] = { { "This window is too small to show the request.", "pink" } }
    return rows
  end
  c.room = room
  c.top = math.max(0, math.min(c.top, #body - room))
  if c.armed and c.top + room >= #body then c.seen_end = true end

  for _, row in ipairs(top_rows) do rows[#rows + 1] = row end
  rows[#rows + 1] = { { ("─"):rep(W), "muted" } }
  for i = c.top + 1, math.min(#body, c.top + room) do rows[#rows + 1] = body[i] end
  local below = #body - (c.top + room)
  if below > 0 then
    local tag = (" ↓ %d more · j/k or space "):format(below)
    rows[#rows + 1] = { { "──" .. tag .. ("─"):rep(math.max(0, W - 2 - rex.text.width(tag))), "muted" } }
  else
    rows[#rows + 1] = { { ("─"):rep(W), "muted" } }
  end
  for _, row in ipairs(footer(c, W)) do rows[#rows + 1] = row end
  return rows
end

function M.new(d)
  return { d = d, pieces = body_pieces(d), top = 0, room = 1, armed = false,
           seen_end = false, focused = true, hint = false }
end

-- ---------------------------------------------------------------------------
-- The block.
-- ---------------------------------------------------------------------------

if not (rex.block_type and rex.tui) then return M end

-- The theme's own named colours, which it chose to read on its background. A
-- block can't ask what that background is, so it can't measure contrast as
-- card.py does. dim follows the text colour, so it works in any theme.
local STYLES = {
  text = rex.tui.style{}, bold = rex.tui.style{ bold = true },
  muted = rex.tui.style{ dim = true }, said = rex.tui.style{ dim = true, italic = true },
  violet = rex.tui.style{ fg = "magenta" }, title = rex.tui.style{ fg = "magenta", bold = true },
  lime = rex.tui.style{ fg = "green" }, pink = rex.tui.style{ fg = "red" },
  cyan = rex.tui.style{ fg = "cyan" }, warn = rex.tui.style{ fg = "black", bg = "yellow" },
  lime_key = rex.tui.style{ fg = "green", bold = true }, pink_key = rex.tui.style{ fg = "red", bold = true },
  cyan_key = rex.tui.style{ fg = "cyan", bold = true }, muted_key = rex.tui.style{ dim = true, bold = true },
}

local Card = rex.block_type{ name = FLAVOR, title = "Claude asks" }

-- The two files, if the options name a real pair in a hook's temp folder.
local function files(options)
  local input, fifo = options and options.input, options and options.fifo
  if type(input) ~= "string" or type(fifo) ~= "string" then return nil end
  local dir = input:match("^(/[^'\n]*/rex%-approve%.%w+)/input%.json$")
  if not dir or dir:find("/../", 1, true) or fifo ~= dir .. "/answer" then return nil end
  return input, fifo
end

function Card:create()
  local c = self.cache
  local input, fifo = files(self.options)
  local f = input and io.open(input, "r")
  if not f then
    c.over = "This request is over."   -- say, a float that a server restart brought back
    return
  end
  local text = f:read("*a")
  f:close()
  local ok, card = pcall(function() return M.new(rex.json.decode(text)) end)
  if not ok then
    c.over = "This card can't show the request. Answer in Claude's pane."
    return
  end
  for k, v in pairs(card) do c[k] = v end
  c.fifo = fifo

  -- Arm once the card has been on screen, and my typing paused, for ARM_S.
  c.ticker = self:every(TICK_S, function()
    if not c.quiet_from or rex.time.monotonic() - c.quiet_from < ARM_S then return end
    c.armed = true
    c.ticker:stop()
    self:redraw()
  end)
end

-- Write the one answer, then close. "r+" never waits for a reader and never
-- makes a file, so a hook that has gone can't hang this or be left a file.
local function answer(self, reply)
  local c = self.cache
  if c.answered then return end
  c.answered = true
  local f = c.fifo and io.open(c.fifo, "r+")
  if f then
    f:write(rex.json.encode(reply) .. "\n")
    f:close()
  end
  self:close()
end

local ACT = {
  y = function(self)
    local c = self.cache
    if c.seen_end and not c.too_small then answer(self, { choice = "allow" }) else c.hint = true end
  end,
  n = function(self) answer(self, { choice = "deny" }) end,
  g = function(self) answer(self, { choice = "goto" }) end,
  d = function(self)
    local c = self.cache
    c.noting = true
    self:redraw()
    local note = self:input{ title = "Tell Claude why" }
    c.noting = false
    if note then
      answer(self, { choice = "deny", message = (note:gsub("^%s+", ""):gsub("%s+$", "")) })
    end
  end,
  later = function(self) answer(self, { choice = "later" }) end,
  down = function(self) self.cache.top = self.cache.top + 1 end,
  up = function(self) self.cache.top = math.max(0, self.cache.top - 1) end,
  -- A page, keeping one row for context.
  page = function(self) self.cache.top = self.cache.top + math.max(1, self.cache.room - 1) end,
  back = function(self) self.cache.top = math.max(0, self.cache.top - math.max(1, self.cache.room - 1)) end,
}

local DOES = {
  y = ACT.y, Y = ACT.y, n = ACT.n, N = ACT.n, d = ACT.d, D = ACT.d, g = ACT.g, G = ACT.g,
  q = ACT.later, escape = ACT.later, ["ctrl+c"] = ACT.later,
  j = ACT.down, down = ACT.down, ["ctrl+n"] = ACT.down, k = ACT.up, up = ACT.up, ["ctrl+p"] = ACT.up,
  space = ACT.page, page_down = ACT.page, b = ACT.back, page_up = ACT.back,
}

local function on_key(self, act)
  local c = self.cache
  if c.over then self:close() return end
  if not c.armed then   -- still typing for something else: wait for a pause
    c.quiet_from = rex.time.monotonic()
    return
  end
  if c.answered or c.noting then return end
  c.hint = false
  if act then act(self) end
  self:redraw()
end

-- A block hears only the keys it names, and any key means I'm still typing.
-- So it names every printable key, and the ones that move or edit.
for b = 33, 126 do
  local key = string.char(b)
  Card.keys[key] = function(self) on_key(self, DOES[key]) end
end
for _, key in ipairs({ "space", "enter", "escape", "tab", "backspace", "delete", "left", "right",
                       "up", "down", "home", "end", "page_up", "page_down", "ctrl+c", "ctrl+n", "ctrl+p" }) do
  Card.keys[key] = function(self) on_key(self, DOES[key]) end
end

Card.on.paste = function(self)   -- typing too, but never an answer
  if not self.cache.over then on_key(self, nil) end
end

Card.on.focus = function(self, ev)
  self.cache.focused = ev.focused ~= false
  self:redraw()
end

function Card:draw(frame)
  local c = self.cache
  if c.over then
    frame:print(3, 2, STYLES.pink(c.over))
    frame:print(3, 3, STYLES.muted("Any key closes this."))
    return
  end
  c.quiet_from = c.quiet_from or rex.time.monotonic()
  for y, row in ipairs(M.screen(c, frame.width, frame.height)) do
    if y > frame.height then break end
    local spans = {}
    for i, span in ipairs(row) do spans[i] = STYLES[span[2]](span[1]) end
    if #spans > 0 then frame:print(3, y, unpack(spans)) end
  end
end

return M
