-- slide-card.lua: slide the review card up into place, for a card a key opened.
--
--   rex do slide-card.lua --args '{"layer_id": L, "bounds": [x, y, w, h]}' --session S --for 2s
--
-- ⌘R opens the card from inside the app (init.lua, open_card), a little below
-- its place. Rex's config Lua has no timers, so the slide can't run there.
-- hooks/rex-approve runs this instead: it moves the float L, in session S, up
-- to the bounds given, in small steps that ease out. Moving a float doesn't
-- resize its terminal, so the card isn't redrawn on the way.
--
-- If this never runs, the card stays about 16 px low. Nothing else changes.

local STEPS, GAP = 8, 0.016   -- as in open-card.lua, which slides its own cards

local a = rex.args
local to = a.bounds
if type(a.layer_id) ~= "string" or type(to) ~= "table" or #to ~= 4 then rex.stop(2) end
for i = 1, 4 do
  if type(to[i]) ~= "number" or to[i] < 0 or to[i] > 1 then rex.stop(2) end
end

-- Where the float is now. Not there, or already in place: nothing to do.
local from
local view = rex.call("session.view", { session_id = rex.session_id })
for _, window in ipairs(type(view) == "table" and view.windows or {}) do
  for _, layer in ipairs(window.layers or {}) do
    if layer.layer_id == a.layer_id and layer.kind == "floating" and type(layer.bounds) == "table" then
      from = layer.bounds[2]
    end
  end
end
if type(from) ~= "number" or from <= to[2] then rex.stop(0) end

for i = 1, STEPS do
  rex.after((i - 1) * GAP, function()
    local left = (1 - i / STEPS) ^ 3   -- ease out
    pcall(rex.call, "session.resize_layer", { session_id = rex.session_id, layer_id = a.layer_id,
      bounds = { to[1], to[2] + (from - to[2]) * left, to[3], to[4] } })
    if i == STEPS then rex.stop(0) end
  end)
end
