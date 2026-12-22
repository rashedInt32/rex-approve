-- open-card.lua: open the review card where I am, for a review row picked with
-- the mouse or Enter.
--
--   rex do open-card.lua --args '{"card": C, "input": I, "fifo": F, "session": S}' --session S --for 5s
--   rex do open-card.lua --args '{"card": C, "input": I, "fifo": F}' --all --for 5s
--
-- That pick ran outside the app, so nothing here knows which session I'm
-- looking at. It prints one line of JSON:
--
--   {"session_id", "block_id"}   With S, the session the Mac app shows, which
--           the hook read from the app's preferences: the card is open there.
--           The hook runs this against S, since a script can only open a float
--           in its own session. A float made through the API doesn't get the
--           keyboard by itself (Rex for Mac 1.0.1). So this hands the float to
--           the app, and once the app has taken it, tells the app to select
--           the session again. That makes the app give its focused pane, the
--           float, the keyboard. With "slide": true the float opens a little
--           low and slides up into place.
--   {"session_id", "found"}      Without S: it asks the Mac app for a New
--           Floating Pane, which the app opens where I am. That names my
--           session. found is that pane, for the hook to close before it runs
--           this again with S. The cost: the pane's shell shows for a moment.
--
-- ⌘R needs none of this: it runs inside the app (init.lua, open_card).

local args = rex.args

local function fail(why)
  print(rex.json.encode({ error = why }))
  rex.stop(1)
end

if type(args.card) ~= "string" or type(args.input) ~= "string" or type(args.fifo) ~= "string" then
  fail("bad arguments")
end

local mac
for _, app in ipairs((rex.call("client.list", { kinds = { "app" } }) or {}).clients or {}) do
  if app.info and app.info.platform == "macos" then mac = app.client_id break end
end
if mac == nil then fail("no Rex app on a Mac") end

-- Is this the floating pane the app just opened for me? Another pane can be
-- created anywhere at the same moment, and closing that one would be wrong.
-- Mine is a shell in a floating layer.
local function is_my_float(session_id, block_id)
  local view = rex.call("session.view", { session_id = session_id })
  for _, window in ipairs(type(view) == "table" and view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      for _, block in ipairs(layer.blocks or {}) do
        if block.block_id == block_id then
          return layer.kind == "floating" and block.flavor == "com.superlogical.terminal.shell"
        end
      end
    end
  end
  return false
end

local CARD_BOUNDS = { 0.14, 0.18, 0.72, 0.62 }   -- x, y, width, height, as in init.lua
local SLIDE = { rise = 0.015, steps = 8, gap = 0.016 }   -- the slide up, as in init.lua
local TAKEN_S = 0.5                             -- longest wait for the app to take the float

local function bounds_at(lift)   -- the card's place, lift (0 to 1) of the way down the slide
  return { CARD_BOUNDS[1], CARD_BOUNDS[2] + SLIDE.rise * lift, CARD_BOUNDS[3], CARD_BOUNDS[4] }
end

local done = false

-- A float of the card's own, in the session the app shows.
local function open_direct(session_id)
  local slides = args.slide == true   -- the hook's word: not with animations off
  -- The block, lib/card.lua, since Rex 1.1. Before that, or if Rex can't make
  -- it, the Python card.
  local ok, layer
  for _, block in ipairs({
    { flavor = "rashedint32.rex-approve.card", options = { input = args.input, fifo = args.fifo } },
    { flavor = "com.superlogical.terminal.shell",
      options = { command = { "/usr/bin/env", "python3", "-I", args.card, args.input, args.fifo } } },
  }) do
    ok, layer = pcall(rex.session.new_layer, {
      session_id = session_id,
      bounds     = bounds_at(slides and 1 or 0),
      focus      = true,
      layout     = rex.layout.block(block),
    })
    if ok and type(layer) == "table" then break end
  end
  local block_id = ok and type(layer) == "table" and layer.block_ids and layer.block_ids[1]
  if not block_id then return false end

  -- This script made the float, so it owns it, and a float is sized by its
  -- owner. Hand it to the app now, or it keeps a stand-in size until this
  -- script ends.
  pcall(rex.call, "session.disown_block", { session_id = session_id, block_ids = { block_id } })

  local function finish()
    print(rex.json.encode({ session_id = session_id, block_id = block_id }))
    rex.stop(0)
  end

  -- The card opened a little low. Slide it up into place, easing out. Moving
  -- a float doesn't resize its terminal, so the card isn't redrawn on the way.
  local function slide_up()
    for i = 1, SLIDE.steps do
      rex.after((i - 1) * SLIDE.gap, function()
        pcall(rex.call, "session.resize_layer", { session_id = session_id, layer_id = layer.layer_id,
          bounds = bounds_at((1 - i / SLIDE.steps) ^ 3) })
        if i == SLIDE.steps then finish() end
      end)
    end
  end

  local function give_keyboard()
    if done then return end
    done = true
    rex.call("client.perform", { client_id = mac, action = "session.select",
      args = { session_id = session_id } })
    if slides and layer.layer_id then slide_up() else finish() end
  end
  -- The app owns the float once it has drawn it. Selecting sooner does nothing.
  rex.on("block_owner_changed", function(_, ev)
    if ev.block_id == block_id and ev.owner == mac then give_keyboard() end
  end)
  rex.after(TAKEN_S, give_keyboard)
  return true
end

if type(args.session) == "string" and args.session:match("^session:[%x%-]+$")
    and open_direct(args.session) then
  return
end

-- No session to open it in, or it wouldn't open there: ask the app where I am.
rex.on("block_created", function(ctx, ev)
  if done or not is_my_float(ctx.session_id, ev.block_id) then return end
  done = true
  print(rex.json.encode({ session_id = ctx.session_id, found = ev.block_id }))
  rex.stop(0)
end)

rex.after(0, function()
  local r, err = rex.call("client.perform", { client_id = mac, action = "pane.new_floating" })
  if r == nil and err ~= nil then fail(tostring(err)) end
end)
