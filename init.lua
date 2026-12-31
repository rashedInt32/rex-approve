-- rex-approve: answer Claude Code's permission asks from Rex's command
-- palette, in whatever session I'm in, and on my phone.
--
-- hooks/rex-approve is a Claude Code PermissionRequest hook. When a Claude
-- pane asks for permission, it builds the palette rows (lib/spec.jq) and runs
-- the rex_approve action below. The dialog in Claude's pane stays open too:
-- the first answer wins, and the hook closes the other.
--
-- One press answers while the palette is open: ⌘Y allow, ⌘N deny, ⌘D deny
-- with a note, ⌘R review in a float, ⌘G go to Claude's pane. Plain letters
-- can't work: the palette's search field takes them first. The keys live in
-- Rex's built-in palette mode, so they exist in every palette, but they do
-- nothing unless a Claude ask is open.
--
-- The hook decides what may be allowed. These actions only ask and report
-- what I picked, and never allow anything by themselves.
--
-- Load it from init.lua:
--   require("extensions.rex-approve")
-- or, for ⌃ instead of ⌘:
--   require("extensions.rex-approve").setup({ modifier = "ctrl" })

-- The name this file was required by, such as "extensions.rex-approve".
local NAME = ...

local M = {}

-- This extension's folder, to find the review card's program. Rex names a
-- required file relative to its config folder.
local function extension_dir()
  local src = (debug and debug.getinfo and debug.getinfo(1, "S").source) or ""
  local dir = src:gsub("^@", ""):match("^(.*)/init%.lua$")
  if dir and dir:sub(1, 1) ~= "/" then
    local config = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
    dir = config .. "/rex/" .. dir
  end
  return dir or (os.getenv("HOME") .. "/.config/rex/extensions/rex-approve")
end

local DIR = extension_dir()
local CARD = DIR .. "/lib/card.py"              -- the review card before Rex 1.1
local CARD_FLAVOR = "rashedint32.rex-approve.card"   -- and since: a block, lib/card.lua
local SPEC_VERSION = 1                          -- the hook's spec format (lib/spec.jq)
local CARD_BOUNDS = { 0.14, 0.18, 0.72, 0.62 }  -- x, y, width, height, as parts of the tab
-- With the hook's word, the card opens this much low, as a part of the tab's
-- height: about 16 px on a tall window. Then it slides up into place. Rex's
-- config Lua has no timers, so the hook runs scripts/slide-card.lua for that.
local RISE = 0.015
local KEY_WINDOW_S = 2                          -- a key counts only for the close it caused
local NOTE_TIMEOUT_S = 600

local KEYS = { y = "allow", n = "deny", d = "deny_why", r = "review", g = "goto" }

-- The Claude ask whose turn it is, if any: its palette, or its deny note, is
-- open. rex_approve sets it, and rex_approve_key answers it. A key can't tell
-- which palette it was pressed in, so there is never more than one.
local open_ask = nil

-- The hook's temp folder, if a path from the spec is one of its files.
local function hook_dir(path, name)
  return type(path) == "string" and path:match("^(/[^'\n]*/rex%-approve%.%w+)/" .. name .. "$")
end

-- Is the hook behind this ask still waiting? It keeps an alive file in its
-- temp folder and removes the folder when it ends, however it ends. A palette
-- the hook kills (I answered in the pane) never finishes its action, so
-- open_ask can outlive its palette: every use checks first.
local function hook_alive(ask)
  local f = hook_dir(ask.spec.alive, "alive") and io.open(ask.spec.alive, "r")
  if not f then return false end
  f:close()
  return true
end

local function live_ask()
  if open_ask and not hook_alive(open_ask) then open_ask = nil end
  return open_ask
end

local function valid(spec)
  return type(spec) == "table" and spec.version == SPEC_VERSION
    and type(spec.items) == "table" and #spec.items > 0
    and type(spec.title) == "string" and type(spec.timeout) == "number"
    and type(spec.ask) == "string" and type(spec.alive) == "string"
end

-- Could the palette give this answer? The hook decides allow and review.
local function offers(spec, choice)
  if choice == "allow" then return spec.allow == true end
  if choice == "review" then return type(spec.card) == "table" end
  return choice ~= nil
end

-- Rex 1.1 and later run the review card as a block, lib/card.lua, in a process
-- of its own. Older versions have no rex.plugin, and run lib/card.py.
if rex.plugin then
  rex.plugin{ name = "rex-approve", module = (type(NAME) == "string" and NAME or "extensions.rex-approve") .. ".lib.card" }
end

-- What to put in the float, best first. If Rex can't make the block, say
-- because its plugin stopped, the Python card is next.
local function card_blocks(card)
  local python = rex.layout.block{
    flavor  = "com.superlogical.terminal.shell",
    options = { command = { "/usr/bin/env", "python3", "-I", CARD, card.input, card.fifo } },
  }
  if not rex.plugin then return { python } end
  return { rex.layout.block{ flavor = CARD_FLAVOR, options = { input = card.input, fifo = card.fifo } }, python }
end

-- Open the review card as a float in the session I'm in. Only an action
-- started by a key in the app knows that session, and a float it opens gets
-- the keyboard. The card's program is fixed here; the hook only names the two
-- files it made for this ask, and they must look like its temp files.
local function open_card(ctx, card)
  if type(card) ~= "table" or not ctx.session_id then return nil end
  local dir = hook_dir(card.input, "input%.json")
  if not dir or card.fifo ~= dir .. "/answer" then return nil end
  -- The hook says whether to slide: not with animations off, or reduced motion.
  local low = card.slide == true
  local layer
  for _, block in ipairs(card_blocks(card)) do
    local ok, made = pcall(rex.session.new_layer, {
      session_id = ctx.session_id,
      bounds     = low and { CARD_BOUNDS[1], CARD_BOUNDS[2] + RISE, CARD_BOUNDS[3], CARD_BOUNDS[4] }
                   or CARD_BOUNDS,
      focus      = true,
      layout     = block,
    })
    layer = ok and type(made) == "table" and made or nil
    if layer then break end
  end
  local block_id = layer and layer.block_ids and layer.block_ids[1]
  if not block_id then return nil end
  -- A float that opened low: what the hook needs to slide it up.
  local slide = low and layer.layer_id
    and { session_id = ctx.session_id, layer_id = layer.layer_id, bounds = CARD_BOUNDS } or nil
  return block_id, slide
end

rex.action{
  name  = "rex_approve_key",
  title = "Claude: Answer the Open Ask by Key",
  args  = { key = "string" },
  run   = function(ctx, args)
    -- A key pressed in the palette. (`rex do --origin key` can pass for one;
    -- the hook's threat note covers that.)
    if ctx.origin ~= "key" then return end
    local ask = live_ask()
    if not ask or ask.chosen then return end
    local choice = KEYS[args.key]
    -- ⌘Y on an ask the palette can't allow: show it in full instead.
    if choice == "allow" and not offers(ask.spec, "allow") then choice = "review" end
    if not offers(ask.spec, choice) then return end
    ask.chosen, ask.chosen_at = choice, os.time()

    -- Rex closes the palette after this key and gives the keyboard back to the
    -- pane I was in. Actions queued here run after that, so they can move it.
    if choice == "review" then
      ask.card_block, ask.card_slide = open_card(ctx, ask.spec.card)
      if ask.card_block then
        rex.client.queue("session.select", { session_id = ctx.session_id })
      end
    elseif choice == "goto" then
      ask.shown = true
      rex.session.focus_block{ session_id = ask.session_id, block_id = ask.block_id }
      rex.client.queue("session.select", { session_id = ask.session_id })
    end
  end,
}

rex.action{
  name  = "rex_approve",
  title = "Claude: Answer a Permission Ask",
  args  = { spec = "string" },
  run   = function(ctx, args)
    local spec = rex.json.decode(args.spec)
    if not valid(spec) then return { why = "bad_spec" } end

    -- Another Claude's turn: don't ask Rex, which could show this palette on a
    -- device the other one isn't on, and don't take its keys. A hook killed
    -- outright leaves its alive file, so say whose turn it is. The next try
    -- names that hook in spec.dead if it and its palette are gone.
    local other = live_ask()
    if other and other.spec.alive ~= spec.dead then
      return { why = "busy", holder = other.spec.alive }
    end

    -- ctx is Claude's pane: the hook runs this from there.
    local mine = { spec = spec, session_id = ctx.session_id, block_id = ctx.block_id }
    open_ask = mine
    local choice, why = rex.ui.pick{
      title = spec.title, placeholder = spec.placeholder, items = spec.items, timeout = spec.timeout,
    }

    -- A key closed the palette: its choice stands in for a picked row. Only
    -- for that close, not a later Esc or timeout.
    if choice == nil and why == "cancelled" and mine.chosen
        and os.time() - mine.chosen_at <= KEY_WINDOW_S then
      choice = mine.chosen
    end

    -- card_block: so the hook can always close it. slide: so it can slide it up.
    local result = { card_block = mine.card_block, slide = mine.card_slide }
    if choice == nil then
      result.why = why
    elseif choice == "review" and mine.card_block then
      result.choice = "review_open"
    elseif choice == "deny_why" then
      mine.chosen = choice   -- still my turn, but the palette's keys are done
      local note, nwhy = rex.ui.input{
        title = "Deny, and tell Claude why", placeholder = "What should Claude do instead?",
        confirm = "Deny", timeout = NOTE_TIMEOUT_S,
      }
      if note == nil then
        result.why = nwhy
      else
        result.choice, result.message = "deny", note
      end
    else
      -- allow, deny, goto, review, or a command row (which means "show me
      -- all of it"). shown: ⌘G already showed Claude's pane.
      result.choice, result.shown = choice, mine.shown == true
    end
    -- A palette that ends late never clears a newer one.
    if open_ask == mine then open_ask = nil end
    return result
  end,
}

-- `rex do rex_approve_check`: is it installed where it thinks it is?
rex.action{
  name  = "rex_approve_check",
  title = "Claude: Check rex-approve Install",
  run   = function()
    local f = io.open(CARD, "r")
    if f then f:close() end
    return { dir = DIR, card = CARD, card_found = f ~= nil, ask_open = live_ask() ~= nil }
  end,
}

local bound = nil
local function bind(modifier)
  for key in pairs(KEYS) do
    if bound then rex.unbind("palette/" .. bound .. "+" .. key, "rex_approve_key") end
    rex.bind("palette/" .. modifier .. "+" .. key, "rex_approve_key", { key = key })
  end
  bound = modifier
end

-- setup({ modifier = "ctrl" }) moves the keys to ⌃. Call it from init.lua,
-- right after the require.
function M.setup(opts)
  opts = opts or {}
  if opts.modifier and opts.modifier ~= bound then bind(opts.modifier) end
  return M
end

bind("cmd")
M.dir = DIR
return M
