-- Keeps every tab of a Rex server in the session named after the Git
-- repository its first pane works in. start.sh runs it with:
--   rex do /path/to/repo-sessions/router.lua --all
-- It runs until the server stops, or until a newer router starts, such as one
-- a configuration reload starts.

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
local route = require("route")

-- One router at a time ---------------------------------------------------------
-- Each router labels its client. A router stops once a client with the label
-- connected after its own, and a new router waits for older ones to stop
-- before it routes, so that two never create the same session.

local LABEL = "repo-sessions"
-- How long a new router waits for older ones to stop.
local HANDOVER_SECONDS = 5

local whoami = rex.call("server.whoami", {})
local pid = whoami and whoami.principal and whoami.principal.pid
if not pid then error("repo-sessions: this process wasn't identified", 0) end

-- The routers' clients, oldest first, as client.list lists clients in the
-- order they connected.
local function routers()
  local list = rex.call("client.list", {})
  local out = {}
  for _, c in ipairs(list and list.clients or {}) do
    if c.info and c.info.label == LABEL then table.insert(out, c) end
  end
  return out
end

local function is_self(client)
  return client.principal ~= nil and client.principal.pid == pid
end

local function superseded()
  local all = routers()
  return #all > 0 and not is_self(all[#all])
end

local function others_running()
  for _, c in ipairs(routers()) do
    if not is_self(c) then return true end
  end
  return false
end

local _, label_err = rex.call("client.set_label", { label = LABEL })
if label_err then error("repo-sessions: " .. label_err, 0) end

local deadline = os.time() + HANDOVER_SECONDS
while others_running() do
  if superseded() then rex.stop(0) end
  if os.time() >= deadline then
    route.log("an older router is still running after %d seconds", HANDOVER_SECONDS)
    break
  end
  rex.sleep(0.2)
end

rex.on("client_changed", function(_, ev)
  if ev.client and ev.client.info and ev.client.info.label == LABEL and superseded() then
    rex.log("info", "a newer router started")
    rex.stop(0)
  end
end)

-- Routing ------------------------------------------------------------------------

-- Lets a burst of events, such as a cd and the prompt that follows, settle
-- before looking at the session.
local SETTLE_SECONDS = 1
-- A tab can't move while one of its blocks is still starting. Other
-- conflicts, such as a session holding its most windows, don't pass, so the
-- checks stop after RETRY_ATTEMPTS until the next event.
local RETRY_SECONDS = 2
local RETRY_ATTEMPTS = 5

-- The session's pending check, one at a time per session.
local pending = {}

-- Checks the session after `delay`. `attempt` counts the checks in a row that
-- ended in a conflict, and an event starts the count again.
local function schedule(session_id, follow_view, delay, attempt)
  local p = pending[session_id]
  if p then
    p.timer:cancel()
    follow_view = follow_view or p.follow_view
  end
  local entry = { follow_view = follow_view }
  entry.timer = rex.after(delay, function()
    pending[session_id] = nil
    if not route.reconcile(session_id, follow_view) then return end
    if attempt < RETRY_ATTEMPTS then
      schedule(session_id, follow_view, RETRY_SECONDS, attempt + 1)
    else
      route.log("gave up moving tabs of %s after %d conflicts", session_id, attempt)
    end
  end)
  pending[session_id] = entry
end

-- A pane changed directory or ran a command, or the layout changed: a tab
-- opened, closed, or moved, or panes were swapped.
local function on_change(ctx, ev)
  local session_id = ev.session_id or ctx.session_id
  if session_id then schedule(session_id, true, SETTLE_SECONDS, 1) end
end

rex.on("terminal.process_changed", on_change)
rex.on("terminal.pwd_changed", on_change)
rex.on("session_view_changed", on_change)

local list = rex.call("session.list", {})
for _, s in ipairs(list and list.sessions or {}) do
  if route.reconcile(s.session_id, false) then schedule(s.session_id, false, RETRY_SECONDS, 2) end
end
