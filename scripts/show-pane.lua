-- show-pane.lua: show Claude's pane, the one this runs from. Focuses it, then
-- asks every Rex app to show its session.
--
--   rex do show-pane.lua
--
-- The Mac app may ignore session.select sent this way (Rex for Mac 1.0.1,
-- feedback 1583000971947155526). ⌘G runs inside the app and always works.

rex.session.focus_block{ session_id = rex.session_id, block_id = rex.block_id }
local apps = rex.call("client.list", { kinds = { "app" } }) or {}
for _, app in ipairs(apps.clients or {}) do
  rex.call("client.perform", { client_id = app.client_id, action = "session.select",
    args = { session_id = rex.session_id } })
end
