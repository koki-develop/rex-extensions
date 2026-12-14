-- Rex configuration module: a pane across the bottom of the tab showing the
-- Claude Code session's usage. Load it from init.lua with the repository root
-- on package.path:
--   require("claude-usage.rex")

local state = require("claude-usage.state")
local view = require("claude-usage.view")

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$") or "."
local DASHBOARD = here .. "/dashboard.lua"

-- The window holding the action's block, or the active window when the
-- action has no block.
local function target_window(ctx)
  local v, err = rex.session.view { session_id = ctx.session_id }
  if not v then return nil, err end
  local window = ctx.block_id and view.window_of(v, ctx.block_id)
  if window then return window end
  for _, w in ipairs(v.windows or {}) do
    if w.window_id == v.active_window_id then return w end
  end
  return nil, "no active window"
end

-- Whether the window has a running dashboard. Closes the panes that only
-- carry its label, such as one Rex restored as a shell after a restart.
local function has_dashboard(ctx, window)
  local found = false
  for _, b in ipairs(view.blocks(window)) do
    if b.label == state.LABEL then
      if state.runs_dashboard(ctx.session_id, b) then
        found = true
      else
        rex.call("block.close", { session_id = ctx.session_id, block_id = b.block_id })
      end
    end
  end
  return found
end

-- Splits the whole window, with the dashboard below. Anchoring the top split
-- spans the whole window; a single block has none. The dashboard sets its
-- own height once it runs.
local function open_dashboard(ctx, window)
  local layout = view.tiled_layout(window)
  if not layout then return nil, "the window has no layout" end
  return rex.session.new_split {
    session_id = ctx.session_id,
    anchor_id = layout.split and layout.split.split_id or layout.block_id,
    direction = "vertical",
    side = "after",
    focus = false,
    layout = rex.layout.block {
      flavor = "com.superlogical.terminal.shell",
      label = state.LABEL,
      options = { command = { "rex", "do", DASHBOARD, "--all" } },
    },
  }
end

-- Opens the dashboard in the window of the action's block unless one runs
-- there. Claude Code's SessionStart hook runs it with -b "$REX_BLOCK".
rex.action {
  name = "claude_usage_show",
  title = "Claude: Show Usage Dashboard",
  category = "Claude",
  keywords = "claude code context usage tokens rate limit dashboard",
  run = function(ctx)
    local window, err = target_window(ctx)
    if not window then return nil, err end
    if has_dashboard(ctx, window) then return nil end
    -- Closing a pane changes the layout, so read it again.
    window, err = target_window(ctx)
    if not window then return nil, err end
    return open_dashboard(ctx, window)
  end,
}
