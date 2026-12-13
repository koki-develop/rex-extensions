-- What runs in a Rex pane, and the status statusline.sh saved for a pane
-- running Claude Code.

local M = {}

-- The label of the dashboard's pane.
M.LABEL = "claude-usage"

local DIR = os.getenv("HOME") .. "/.local/state/rex-claude-usage"
local TERMINAL = "com.superlogical.terminal"

-- Whether `program` runs in `block`, a block of `session_id` with `block_id`
-- and `creator_name`: as the terminal's own program, in the foreground, or
-- as a parent of the foreground process.
local function runs(session_id, block, program)
  if block.creator_name ~= TERMINAL then return false end
  local proc = rex.call("block.method", {
    session_id = session_id,
    block_id = block.block_id,
    method = "process",
  })
  if type(proc) ~= "table" then return false end
  if proc.child and proc.child.name == program then return true end
  if proc.foreground and proc.foreground.name == program then return true end
  for _, p in ipairs(proc.ancestors or {}) do
    if p.name == program then return true end
  end
  return false
end

function M.runs_claude(session_id, block)
  return runs(session_id, block, "claude")
end

-- Whether `block` is a running dashboard. A pane Rex restores after a restart
-- keeps its label but runs a shell.
function M.runs_dashboard(session_id, block)
  return block.label == M.LABEL and runs(session_id, block, "rex")
end

local function read_json(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return (rex.json.decode(text))
end

-- The status saved for `block`, a pane running Claude Code, or nil until the
-- session has saved one. `ctx_percent` is nil until its first response.
function M.entry(block)
  local saved = read_json(DIR .. "/" .. block.block_id:gsub("^block:", "") .. ".json")
  if not saved then return nil end

  local s = saved.status or {}
  local ctx = s.context_window or {}
  local tokens, size = ctx.total_input_tokens or 0, ctx.context_window_size or 0
  local measured = tokens > 0 and size > 0
  return {
    model = s.model and s.model.display_name,
    effort = type(s.effort) == "table" and s.effort.level or nil,
    cwd = (s.workspace and s.workspace.current_dir) or s.cwd,
    branch = saved.git_branch ~= "" and saved.git_branch or nil,
    -- Against the model's whole window. Claude Code's used_percentage is
    -- against the auto-compact window.
    ctx_percent = measured and tokens * 100 / size or nil,
    ctx_tokens = tokens,
    ctx_size = size,
    cost_usd = s.cost and s.cost.total_cost_usd,
    rate_limits = s.rate_limits,
  }
end

return M
