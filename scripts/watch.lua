-- watch.lua: ends the wait for my answer when Claude's permission ask ends
-- some other way, usually me answering in Claude's pane.
--
-- hooks/rex-approve runs it beside the palette, or beside the review card:
--   rex do watch.lua --args '{"block": B, "pid": P, "msg": M, "also": CARD}' [--all]
-- B is Claude's pane, M the ask's status message ("approve Bash: ..."). P is
-- what's waiting for my answer: the `rex do rex_approve` process, whose
-- death closes the palette in every app, or the reader of the card's FIFO.
-- CARD, optional, is the review card's block: closing it ends the wait too.
-- M is left out for a subagent's ask, which has nothing in the pane to watch.
-- With a card it runs with --all, since the card may be in another session.
--
-- It sleeps until Claude's pane reports a status change (OSC 7501), then
-- reads the pane's status once. No polling.

local block, pid, msg, also = rex.args.block, rex.args.pid, rex.args.msg, rex.args.also
if type(block) ~= "string" or type(pid) ~= "number" then rex.stop(2) end

local function finish()
  rex.exec{ "kill", tostring(pid) }
  rex.stop(0)
end

-- Is the pane still waiting on this ask? Several agents can ask in one pane,
-- so it must be the record with this message, not any permission record.
local function still_asking()
  local r = rex.call("block.method", {
    session_id = rex.session_id, block_id = block, method = "program_status" })
  if type(r) ~= "table" then return false end
  for _, rec in ipairs(r.records or {}) do
    if rec.state == "blocked" and rec.kind == "permission" and (rec.msg or "") == msg then
      return true
    end
  end
  return false
end

if msg ~= nil then
  local function on_status(ctx)
    if ctx.block_id == block and not still_asking() then finish() end
  end
  rex.on("terminal.program_status_changed", on_status)
  rex.on("terminal.program_status_removed", on_status)

  -- The ask may have ended before the handlers were in place.
  rex.after(0, function()
    if not still_asking() then finish() end
  end)
end

-- Claude's pane closed, or I closed the review card without answering.
rex.on("block_closed", function(_, ev)
  if ev.block_id == block or (also ~= nil and ev.block_id == also) then finish() end
end)

