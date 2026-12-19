-- open-card.lua: open the review card where I am, for a review row picked with
-- the mouse or Enter.
--
--   rex do open-card.lua --args '{"card": C, "input": I, "fifo": F}' --all --for 5s
--
-- That pick ran outside the app, so nothing knows which session I'm looking
-- at. This asks the Mac app for a New Floating Pane: the app opens it where I
-- am and gives it the keyboard. Then it types the card's command into that
-- pane's shell, and prints {"session_id", "block_id"}. A float made through the
-- API instead would not get the keyboard (Rex for Mac 1.0.1). The cost: the
-- shell shows for about 0.2 s before the card draws. ⌘R needs none of this: it
-- runs inside the app (init.lua, open_card).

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

-- Single quotes for the shell. A quote inside a path is closed and escaped.
local function quote(v)
  return "'" .. (tostring(v):gsub("'", "'\\''")) .. "'"
end

-- Is this the floating pane the app just opened for me? Another pane can be
-- created anywhere at the same moment, and typing a command into it would be
-- wrong. Mine is a shell in a floating layer.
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

local done = false
rex.on("block_created", function(ctx, ev)
  if done or not is_my_float(ctx.session_id, ev.block_id) then return end
  done = true
  -- The leading space keeps it out of my shell history.
  local line = " exec /usr/bin/env python3 -I " .. quote(args.card) .. " " .. quote(args.input)
    .. " " .. quote(args.fifo) .. "\r"
  rex.call("block.method", { session_id = ctx.session_id, block_id = ev.block_id,
    method = "write", args = { data = line } })
  -- Selecting the session again makes the app give its focused pane, the
  -- float, the keyboard. ⌘R does the same from inside the app.
  rex.call("client.perform", { client_id = mac, action = "session.select",
    args = { session_id = ctx.session_id } })
  print(rex.json.encode({ session_id = ctx.session_id, block_id = ev.block_id }))
  rex.stop(0)
end)

rex.after(0, function()
  local r, err = rex.call("client.perform", { client_id = mac, action = "pane.new_floating" })
  if r == nil and err ~= nil then fail(tostring(err)) end
end)
