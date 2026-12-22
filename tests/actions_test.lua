-- Tests for the extension's Lua actions (init.lua): rex_approve, the
-- palette, and rex_approve_key, the ⌘ keys. Runs the real file against a fake Rex.
--
--   lua tests/actions_test.lua CASE     exits 0 if CASE passes
--
-- tests/actions.bats runs every case. In the fake, rex.ui.pick and
-- rex.ui.input yield the running action's coroutine, so a test can press
-- keys while the palette is "open" and then end the palette how it likes.

-- An absolute path, as Rex gives: init.lua reads a relative chunk name as
-- relative to Rex's config folder.
local here = arg[0]:match("^(.*)/[^/]*$") or "."
if here:sub(1, 1) ~= "/" then here = os.getenv("PWD") .. "/" .. here end
local MODULE = here .. "/../init.lua"

local clock = 1000
os.time = function() return clock end   -- luacheck: ignore

local ASK = "approve Bash: git push origin main"

-- The hook's temp folder, with its alive file: the hook is still waiting.
local HOOK_DIR = (os.getenv("TMPDIR") or "/tmp/"):gsub("/?$", "/")
  .. "rex-approve.Test" .. tostring(os.time()) .. tostring(math.random(100000))
os.execute("mkdir -p '" .. HOOK_DIR .. "'")
local ALIVE = HOOK_DIR .. "/alive"
local function hook_lives(yes)
  if yes then io.open(ALIVE, "w"):close() else os.remove(ALIVE) end
end

-- opts.blocks: a Rex with block plugins, 1.1 and later.
local function world(opts)
  local w = { actions = {}, binds = {}, unbinds = {}, queued = {}, focused = {},
              layers = {}, performed = {}, specs = {}, timers = {}, moves = {} }
  hook_lives(true)
  rex = {   -- luacheck: ignore
    action = function(a) w.actions[a.name] = a end,
    bind = function(key, name, args) w.binds[key] = { name = name, args = args } end,
    unbind = function(key) w.unbinds[#w.unbinds + 1] = key; w.binds[key] = nil end,
    json = { decode = function(s) return w.specs[s] end },
    ui = {
      pick = function(o) return coroutine.yield({ kind = "pick", o = o }) end,
      input = function(o) return coroutine.yield({ kind = "input", o = o }) end,
    },
    session = {
      focus_block = function(t) w.focused[#w.focused + 1] = t end,
      new_layer = function(t)
        w.layers[#w.layers + 1] = t
        return { layer_id = "layer:card", block_ids = { "block:card" } }
      end,
    },
    layout = { block = function(t) return t end },
    client = { queue = function(action, args) w.queued[#w.queued + 1] = { action = action, args = args } end },
    call = function(method, args)
      if method == "client.perform" then
        w.performed[#w.performed + 1] = args
      elseif method == "session.resize_layer" then
        w.moves[#w.moves + 1] = args
      end
    end,
  }
  if opts and opts.blocks then
    rex.plugin = function(p) w.plugin = p end   -- luacheck: ignore
  end
  w.module = assert(loadfile(MODULE))(opts and opts.name)
  return w
end

local CLAUDE = { session_id = "session:claude", block_id = "block:claude", origin = "api" }

local ME = { session_id = "session:mine", client_id = "client:mac", origin = "key" }
local CARD_FILES = { input = HOOK_DIR .. "/input.json", fifo = HOOK_DIR .. "/answer" }

-- A palette spec, as the hook would send it. Returns the string the fake
-- rex.json.decode turns back into it.
local function spec(w, opts)
  opts = opts or {}
  local card = CARD_FILES
  if opts.card == false then card = nil elseif opts.card then card = opts.card end
  w.count = (w.count or 0) + 1
  local key = "spec-" .. w.count
  w.specs[key] = { version = opts.version or 1, ask = ASK, alive = ALIVE, title = "Claude asks: Bash",
                   timeout = 60, items = { { id = "row_0" }, { id = "deny" } },
                   allow = opts.allow ~= false, card = card }
  return key
end

-- Start rex_approve as the hook does. Returns the coroutine, paused in the palette.
local function open(w, key)
  local co = coroutine.create(w.actions.rex_approve.run)
  local _, ask = coroutine.resume(co, CLAUDE, { spec = key })
  assert(ask and ask.kind == "pick", "the palette should be open")
  return co
end

-- End the palette (or input) with these results. Returns what the action returned.
local function close(co, ...)
  local _, r = coroutine.resume(co, ...)
  return r
end

local function press(w, key, ctx)
  w.actions.rex_approve_key.run(ctx or ME, { key = key })
end

local function eq(got, want, what)
  if got ~= want then
    error(string.format("%s: got %s, want %s", what, tostring(got), tostring(want)), 2)
  end
end

local CASES = {}

CASES.a_picked_row_is_returned = function()
  local w = world()
  local r = close(open(w, spec(w)), "allow")
  eq(r.choice, "allow", "choice")
end

CASES.cmd_y_answers_allow = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "y")
  local r = close(co, nil, "cancelled")   -- Rex closes the palette after the key
  eq(r.choice, "allow", "choice")
end

CASES.a_key_from_a_script_is_ignored = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "y", { session_id = "session:mine", origin = "api" })
  local r = close(co, nil, "cancelled")
  eq(r.choice, nil, "choice")
  eq(r.why, "cancelled", "why")
end

CASES.a_later_esc_is_not_the_key = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "y")
  clock = clock + 5          -- the palette stayed up; I pressed Esc later
  local r = close(co, nil, "cancelled")
  clock = 1000
  eq(r.choice, nil, "choice")
end

CASES.a_timeout_is_not_the_key = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "n")
  local r = close(co, nil, "timeout")
  eq(r.choice, nil, "choice")
  eq(r.why, "timeout", "why")
end

CASES.the_first_key_wins = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "n")
  press(w, "y")
  eq(close(co, nil, "cancelled").choice, "deny", "choice")
end

CASES.a_key_with_no_ask_open_does_nothing = function()
  local w = world()
  press(w, "r")
  eq(#w.layers, 0, "floats opened")
  eq(#w.queued, 0, "actions queued")
end

CASES.cmd_r_opens_the_card_where_i_am = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "r")
  eq(#w.layers, 1, "floats opened")
  eq(w.layers[1].session_id, "session:mine", "float session")
  eq(w.layers[1].focus, true, "float focus")
  local cmd = w.layers[1].layout.options.command
  eq(cmd[#cmd - 2]:match("/lib/card%.py$") ~= nil, true, "card program")
  eq(cmd[#cmd - 1], CARD_FILES.input, "card input")
  eq(w.queued[1].action, "session.select", "keyboard handed back to my session")
  local r = close(co, nil, "cancelled")
  eq(r.choice, "review_open", "choice")
  eq(r.card_block, "block:card", "card block")
end

CASES.on_rex_1_1_the_card_is_a_block = function()
  local w = world({ blocks = true, name = "extensions.rex-approve" })
  eq(w.plugin.module, "extensions.rex-approve.lib.card", "plugin module")
  local co = open(w, spec(w))
  press(w, "r")
  eq(#w.layers, 1, "floats opened")
  eq(w.layers[1].layout.flavor, "rashedint32.rex-approve.card", "flavor")
  eq(w.layers[1].layout.options.input, CARD_FILES.input, "card input")
  eq(w.layers[1].layout.options.fifo, CARD_FILES.fifo, "card answer")
  eq(close(co, nil, "cancelled").choice, "review_open", "choice")
end

CASES.if_the_block_cannot_open_the_python_card_does = function()
  for _, broken in ipairs({ function() return nil end, function() error("plugin stopped") end }) do
    local w = world({ blocks = true })
    local real = rex.session.new_layer
    rex.session.new_layer = function(t)   -- luacheck: ignore
      if t.layout.flavor:find("rex-approve", 1, true) then return broken() end
      return real(t)
    end
    local co = open(w, spec(w))
    press(w, "r")
    eq(#w.layers, 1, "floats opened")
    eq(w.layers[1].layout.options.command[2], "python3", "card program")
    eq(close(co, nil, "cancelled").choice, "review_open", "choice")
  end
end

CASES.cmd_r_refuses_files_that_are_not_the_hooks = function()
  local w = world()
  local co = open(w, spec(w, { card = { input = "/etc/passwd", fifo = "/tmp/answer" } }))
  press(w, "r")
  eq(#w.layers, 0, "floats opened")
  eq(close(co, nil, "cancelled").choice, "review", "falls back to the hook's review")
end

CASES.cmd_y_without_allow_reviews_instead = function()
  local w = world()
  local co = open(w, spec(w, { allow = false }))
  press(w, "y")
  eq(#w.layers, 1, "floats opened")
  eq(close(co, nil, "cancelled").choice, "review_open", "choice")
end

CASES.cmd_r_without_a_card_does_nothing = function()
  local w = world()
  local co = open(w, spec(w, { card = false }))
  press(w, "r")
  eq(#w.layers, 0, "floats opened")
  eq(close(co, nil, "cancelled").choice, nil, "choice")
end

CASES.cmd_g_shows_claudes_pane_from_inside_the_app = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "g")
  eq(w.queued[1].action, "session.select", "queued")
  eq(w.queued[1].args.session_id, "session:claude", "session")
  eq(w.focused[1].block_id, "block:claude", "focused")
  local r = close(co, nil, "cancelled")
  eq(r.choice, "goto", "choice")
  eq(r.shown, true, "shown, so the hook doesn't show it again")
end

CASES.a_picked_goto_row_is_left_to_the_hook = function()
  local w = world()
  local r = close(open(w, spec(w)), "goto")
  eq(r.choice, "goto", "choice")
  eq(r.shown, false, "shown")
  eq(#w.focused + #w.queued + #w.performed, 0, "nothing done here")
end

CASES.a_killed_palette_does_not_keep_the_keys = function()
  local w = world()
  open(w, spec(w))      -- the hook kills this palette: its action never ends
  hook_lives(false)     -- and then ends, removing its temp folder
  press(w, "r")
  eq(#w.layers, 0, "floats opened")
  eq(w.actions.rex_approve_check.run({}, {}).ask_open, false, "ask_open")
end

CASES.a_late_palette_does_not_clear_a_newer_one = function()
  local w = world()
  local old = open(w, spec(w))
  local new = open(w, spec(w))
  close(old, nil, "cancelled")    -- the old one ends after the new one opened
  press(w, "y")
  eq(close(new, nil, "cancelled").choice, "allow", "the new palette still has the keys")
end

CASES.a_spec_from_another_version_is_refused = function()
  local w = world()
  local _, r = coroutine.resume(coroutine.create(w.actions.rex_approve.run), CLAUDE,
                                { spec = spec(w, { version = 2 }) })
  eq(r.why, "bad_spec", "why")
end

CASES.a_card_block_is_always_returned = function()
  local w = world()
  local co = open(w, spec(w))
  press(w, "r")
  clock = clock + 5
  local r = close(co, nil, "cancelled")
  clock = 1000
  eq(r.choice, nil, "choice")
  eq(r.card_block, "block:card", "card block, so the hook can close it")
end

CASES.busy_keeps_the_keys_on_the_open_palette = function()
  local w = world()
  local a = open(w, spec(w))
  local b = open(w, spec(w))
  eq(close(b, nil, "busy").why, "busy", "second palette")
  press(w, "y")
  eq(close(a, nil, "cancelled").choice, "allow", "first palette got the key")
end

CASES.deny_with_a_note = function()
  local w = world()
  local co = open(w, spec(w))
  local _, ask = coroutine.resume(co, "deny_why")
  eq(ask and ask.kind, "input", "asks for the note")
  local r = close(co, "use a branch")
  eq(r.choice, "deny", "choice")
  eq(r.message, "use a branch", "message")
end

CASES.deny_with_a_note_then_esc = function()
  local w = world()
  local co = open(w, spec(w))
  coroutine.resume(co, "deny_why")
  local r = close(co, nil, "cancelled")
  eq(r.choice, nil, "choice")
end

CASES.a_bad_spec_is_refused = function()
  local w = world()
  local _, r = coroutine.resume(coroutine.create(w.actions.rex_approve.run), CLAUDE, { spec = "nope" })
  eq(r.why, "bad_spec", "why")
end

CASES.keys_are_bound_with_cmd = function()
  local w = world()
  for _, k in ipairs({ "y", "n", "d", "r", "g" }) do
    eq(w.binds["palette/cmd+" .. k] and w.binds["palette/cmd+" .. k].name, "rex_approve_key", "cmd+" .. k)
  end
end

CASES.setup_moves_the_keys_to_ctrl = function()
  local w = world()
  w.module.setup({ modifier = "ctrl" })
  eq(#w.unbinds, 5, "cmd keys removed")
  eq(w.binds["palette/ctrl+y"].name, "rex_approve_key", "ctrl+y")
  eq(w.binds["palette/cmd+y"], nil, "cmd+y")
end

CASES.it_finds_its_own_folder = function()
  local w = world()
  eq(w.module.dir, here .. "/..", "dir")
  local r = w.actions.rex_approve_check.run({}, {})
  eq(r.card_found, true, "card program found at " .. r.card)
end

CASES.a_spec_without_an_alive_file_is_refused = function()
  local w = world()
  local key = spec(w)
  w.specs[key].alive = nil
  local _, r = coroutine.resume(coroutine.create(w.actions.rex_approve.run), CLAUDE, { spec = key })
  eq(r.why, "bad_spec", "why")
end

-- The card's files, with the hook's word on sliding.
local function card_that_slides(yes)
  return { input = CARD_FILES.input, fifo = CARD_FILES.fifo, slide = yes }
end

CASES.with_the_hooks_word_the_card_opens_low_to_slide = function()
  local w = world()
  local co = open(w, spec(w, { card = card_that_slides(true) }))
  press(w, "r")
  local at = w.layers[1].bounds
  eq(at[2] > 0.18, true, "the float opens below its place")
  eq(at[1] == 0.14 and at[3] == 0.72 and at[4] == 0.62, true, "at the card's size, so nothing resizes")
  -- The config's Lua has no timers: the hook is told what to slide, and where to.
  eq(#w.moves, 0, "moves made here")
  local r = close(co, nil, "cancelled")
  eq(r.choice, "review_open", "choice")
  eq(r.slide.session_id, "session:mine", "the session to slide it in")
  eq(r.slide.layer_id, "layer:card", "the float to slide")
  eq(r.slide.bounds[2], 0.18, "the place it ends in")
end

CASES.without_the_hooks_word_the_card_opens_in_place = function()
  for _, card in ipairs({ card_that_slides(false), CARD_FILES, card_that_slides("true") }) do
    local w = world()
    local co = open(w, spec(w, { card = card }))
    press(w, "r")
    eq(w.layers[1].bounds[2], 0.18, "the float opens in its place")
    local r = close(co, nil, "cancelled")
    eq(r.choice, "review_open", "choice")
    eq(r.slide, nil, "nothing for the hook to slide")
  end
end

CASES.a_card_that_did_not_open_has_nothing_to_slide = function()
  local w = world()
  rex.session.new_layer = function() return nil end   -- luacheck: ignore
  local co = open(w, spec(w, { card = card_that_slides(true) }))
  press(w, "r")
  local r = close(co, nil, "cancelled")
  eq(r.choice, "review", "left to the hook")
  eq(r.slide, nil, "nothing to slide")
end

local name = arg[1]
if not CASES[name] then
  local names = {}
  for k in pairs(CASES) do names[#names + 1] = k end
  table.sort(names)
  print("cases: " .. table.concat(names, " "))
  os.exit(2)
end
local ok, err = pcall(CASES[name])
os.execute("rm -rf '" .. HOOK_DIR .. "'")
print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("  " .. tostring(err))))
os.exit(ok and 0 or 1)
