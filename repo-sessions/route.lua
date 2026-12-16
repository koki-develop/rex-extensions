-- Moves the tabs of a Rex session to the session named after the Git
-- repository each tab's first pane works in, as owner/repo. The first pane is
-- the top left one of the tab's tiled layout, and the directory it works in is
-- that of the program the pane started, usually its shell. A tab whose first
-- pane isn't in a Git repository stays where it is.

local M = {}

local TERMINAL = "com.superlogical.terminal"

function M.log(fmt, ...)
  rex.log("info", os.date("%Y-%m-%dT%H:%M:%S ") .. string.format(fmt, ...))
end
local log = M.log

-- Repositories ---------------------------------------------------------------

local function git(cwd, ...)
  local r = rex.exec({ "git", "-C", cwd, ... }, { timeout = 5 })
  if not (r and r.ok) then return nil end
  return (r.stdout:gsub("%s+$", ""))
end

-- owner/repo in a remote URL such as git@github.com:owner/repo.git or
-- https://github.com/owner/repo.
local function name_from_url(url)
  local owner, repo = url:gsub("/+$", ""):gsub("%.git$", ""):match("([^/:]+)/([^/:]+)$")
  if not owner then return nil end
  return owner .. "/" .. repo
end

-- The name of the repository `cwd` is in: owner/repo from its origin remote,
-- else the directory name of its main working tree. A worktree has the name
-- of the repository it belongs to. Asked anew each time, so that a repository
-- just created, or a remote just added, counts at once.
local function repo_of(cwd)
  local common = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir")
  if not common then return nil end
  local url = git(cwd, "config", "--get", "remote.origin.url")
  return (url and name_from_url(url)) or common:gsub("/%.git/?$", ""):match("([^/]+)/?$")
end

-- Tabs -------------------------------------------------------------------------

-- The top left block of the window's tiled layer.
function M.first_pane(window)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind == "tiled" and layer.layout then
      local node = layer.layout
      while node.split do
        node = node.split.before
      end
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == node.block_id then return b end
      end
    end
  end
  return nil
end

-- The working directory of the program a terminal block started, usually its
-- shell: the outermost process, from the foreground process through its
-- ancestors to the terminal's own child, that reports one. The terminal's
-- child is login for a shell, which reports none. A foreground command that
-- works in another directory, such as make -C, leaves it unchanged. Nil when
-- the chain is unknown: the terminal leaves out the ancestors when the
-- foreground process is the child itself, and also when there are too many
-- or one of them has exited.
local function cwd_of(session_id, block)
  if block.creator_name ~= TERMINAL then return nil end
  local proc = rex.call("block.method", {
    session_id = session_id,
    block_id = block.block_id,
    method = "process",
  })
  if type(proc) ~= "table" or type(proc.child) ~= "table" then return nil end
  local fg, child = proc.foreground, proc.child
  local ancestors = type(proc.ancestors) == "table" and proc.ancestors or {}
  if type(fg) == "table" and fg.pid ~= child.pid and #ancestors == 0 then return nil end
  local chain = {}
  if type(fg) == "table" then table.insert(chain, fg) end
  for _, p in ipairs(ancestors) do
    table.insert(chain, p)
  end
  table.insert(chain, child)
  for i = #chain, 1, -1 do
    local cwd = chain[i].cwd
    if type(cwd) == "string" and cwd ~= "" then return cwd end
  end
  return nil
end

-- Sessions -----------------------------------------------------------------------

-- Attaches to the session, which methods acting on it and its blocks need,
-- and returns its view. Attaching again is harmless. The script never
-- detaches, which would end the session's events.
local function attach(session_id)
  local r, err = rex.call("session.attach", { session_id = session_id })
  return r and r.view, err
end

-- Gives up the blocks of the session that this script came to own, so that
-- each terminal takes its size from the app showing it. A window moved into
-- an attached session is owned by the caller.
local function release(session_id)
  local _, err = rex.call("session.disown_block", { session_id = session_id })
  if err then log("releasing the blocks of %s: %s", session_id, err) end
end

-- After tabs moved out of the session: destroys it if nothing is left in it,
-- not even a block outside every tab, which destroying would end, and
-- otherwise gives up the blocks this script came to own there. A session
-- that is already gone, such as one the app closed once its last tab left,
-- needs neither.
local function settle(session_id, label)
  local list, err = rex.call("session.list_blocks", { session_id = session_id })
  if not list then
    if not err:find("session_not_found", 1, true) then log("listing the blocks of %s: %s", label, err) end
    return
  end
  if #(list.blocks or {}) > 0 then
    release(session_id)
    return
  end
  local _, destroy_err = rex.call("session.destroy", { session_id = session_id })
  if destroy_err and not destroy_err:find("session_not_found", 1, true) then
    log("destroying %s: %s", label, destroy_err)
  end
end

local function session_labeled(label)
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    if s.label == label then return s.session_id end
  end
  return nil
end

-- Shows the window in its new session on the client that shows its first
-- pane, when the window was the session's active one.
local function follow(view, window, first, dest)
  if not first.owner then
    log("not showing %s: its first pane has no owner", window.window_id)
    return
  end
  if window.window_id ~= view.active_window_id then
    log("not showing %s: the active window of %s is %s", window.window_id, view.label, tostring(view.active_window_id))
    return
  end
  local _, err = rex.call("client.perform", {
    client_id = first.owner,
    action = "session.select",
    args = { session_id = dest, window_id = window.window_id },
  })
  if err then
    log("showing %s on %s: %s", window.window_id, first.owner, err)
  else
    log("showed %s on %s", window.window_id, first.owner)
  end
end

-- Moves the window to the session labeled `repo`, creating it if there is
-- none. Returns whether it moved, and the error when it didn't.
local function move(view, window, first, repo, follow_view)
  local dest, created = session_labeled(repo), false
  if not dest then
    local s, err = rex.call("session.create", { label = repo })
    if not s then
      log("creating session %s: %s", repo, err)
      return false, err
    end
    dest, created = s.session_id, true
  end

  local _, err = rex.call("session.transfer_window", {
    session_id = view.session_id,
    window_id = window.window_id,
    to_session_id = dest,
    focus = true,
  })
  if err then
    if created then rex.call("session.destroy", { session_id = dest }) end
    log("moving %s to %s: %s", window.window_id, repo, err)
    return false, err
  end
  log("moved %s from %s to %s", window.window_id, view.label, repo)
  if attach(dest) then release(dest) end
  if follow_view then follow(view, window, first, dest) end
  return true
end

-- Moves each tab of the session whose first pane is in a repository other
-- than the one the session is named after, then destroys the session if that
-- left nothing in it. With `follow_view`, a client showing a moved tab goes
-- on showing it. Returns whether a tab failed to move with a conflict, which
-- a block still starting or moving causes, and may pass.
function M.reconcile(session_id, follow_view)
  local view = attach(session_id)
  if not view then return false end

  local moved, retry = false, false
  for _, window in ipairs(view.windows or {}) do
    local first = M.first_pane(window)
    local cwd = first and cwd_of(session_id, first)
    local repo = cwd and repo_of(cwd)
    if repo and repo ~= view.label then
      local ok, err = move(view, window, first, repo, follow_view)
      moved = moved or ok
      retry = retry or (err ~= nil and err:find("code=conflict", 1, true) ~= nil)
    end
  end

  if moved then
    settle(session_id, view.label)
  else
    release(session_id)
  end
  return retry
end

return M
