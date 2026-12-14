-- Claude Code usage pane. Run in a Rex pane with:
--   rex do /path/to/claude-usage/dashboard.lua --all
-- --all keeps it running when its tab moves to another session and the
-- session it started in is destroyed. Every second it shows the model,
-- working directory, and branch of the Claude Code session in the focused
-- pane of this tab, else the one shown last, else any in the tab, with
-- gauges for its context usage and the account's rate limits. It keeps
-- itself HEIGHT rows tall at the bottom of the tab, and closes itself once
-- no pane of the tab runs Claude Code.

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
local state = require("state")
local view = require("view")

if not rex.block_id then error("dashboard.lua runs in a Rex pane", 0) end

local INTERVAL = 1
-- Rex keeps a pane at least 4 rows tall.
local HEIGHT = 4
-- Long enough for Claude Code to restart in place, as it does on --resume.
local IDLE_SECONDS = 5

-- ANSI ---------------------------------------------------------------------

local function sgr(code)
  return function(s)
    return "\27[" .. code .. "m" .. s .. "\27[0m"
  end
end
local bold, dim = sgr("1"), sgr("2")
local red, green, yellow, gray, bold_cyan = sgr("31"), sgr("32"), sgr("33"), sgr("90"), sgr("1;36")

-- Display width ---------------------------------------------------------------

local function codepoints(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:byte(i)
    local len = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
    local cp = len == 1 and c or c % (2 ^ (7 - len))
    for k = 1, len - 1 do
      cp = cp * 64 + (s:byte(i + k) or 0x80) % 64
    end
    table.insert(out, { cp = cp, bytes = s:sub(i, i + len - 1) })
    i = i + len
  end
  return out
end

local function cp_width(cp)
  if
    (cp >= 0x1100 and cp <= 0x115F)
    or (cp >= 0x2E80 and cp <= 0xA4CF)
    or (cp >= 0xAC00 and cp <= 0xD7A3)
    or (cp >= 0xF900 and cp <= 0xFAFF)
    or (cp >= 0xFE30 and cp <= 0xFE4F)
    or (cp >= 0xFF00 and cp <= 0xFF60)
    or (cp >= 0xFFE0 and cp <= 0xFFE6)
    or (cp >= 0x1F300 and cp <= 0x1FAFF)
    or (cp >= 0x20000 and cp <= 0x3FFFD)
  then
    return 2
  end
  return 1
end

local function width(s)
  local w = 0
  for _, c in ipairs(codepoints(s)) do
    w = w + cp_width(c.cp)
  end
  return w
end

-- Cuts plain text to at most `max` cells, ending with … when cut.
local function truncate(s, max)
  if max <= 0 then return "" end
  if width(s) <= max then return s end
  local out, w = {}, 0
  for _, c in ipairs(codepoints(s)) do
    local cw = cp_width(c.cp)
    if w + cw > max - 1 then break end
    table.insert(out, c.bytes)
    w = w + cw
  end
  return table.concat(out) .. "…"
end

-- Formatting ------------------------------------------------------------------

-- A percentage as shown, so its color matches the figure.
local function whole(percent)
  return math.floor(percent + 0.5)
end

local function tone(percent)
  if whole(percent) >= 80 then return red end
  if whole(percent) >= 60 then return yellow end
  return green
end

local function bar(percent, cells)
  local filled = math.floor(math.min(100, math.max(0, percent)) * cells / 100 + 0.5)
  return tone(percent)(string.rep("█", filled)) .. gray(string.rep("░", cells - filled))
end

local function tokens(n)
  local k = math.floor(n / 1000 + 0.5)
  if k >= 1000 then return string.format("%.1fM", n / 1000000) end
  if n >= 1000 then return k .. "k" end
  return tostring(n)
end

-- `at` is seconds since the epoch, as Claude Code reports resets_at.
local function reset_time(at, now)
  if type(at) ~= "number" then return nil end
  if os.date("%Y%m%d", at) == os.date("%Y%m%d", now) then return os.date("%H:%M", at) end
  local weekday = ({ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" })[os.date("*t", at).wday]
  return weekday .. os.date(" %H:%M", at)
end

-- The working directory as ~/..., cut to its last three parts when deeper.
local function short_path(path)
  local home = os.getenv("HOME")
  if home and path:sub(1, #home) == home and (#path == #home or path:sub(#home + 1, #home + 1) == "/") then
    path = "~" .. path:sub(#home + 1)
  end
  local parts = {}
  for part in path:gmatch("[^/]+") do
    table.insert(parts, part)
  end
  if #parts <= 3 then return path end
  return "…/" .. table.concat(parts, "/", #parts - 2)
end

-- Lines -------------------------------------------------------------------------

-- Nerd Font's git branch icon (nf-oct-git_branch, U+F418).
local BRANCH_ICON = "\239\144\152"

-- Model, working directory, and branch. The directory gives way when the line
-- is too long.
local function head_line(e, cols)
  local parts = {}
  if e.model then table.insert(parts, bold_cyan(e.model) .. (e.effort and dim(" (" .. e.effort .. ")") or "")) end
  -- A space before the line and one column to spare, then each part's
  -- width with the space before it.
  local room = cols
    - 2
    - (e.model and width(e.model) + 1 or 0)
    - (e.effort and width(e.effort) + 3 or 0)
    - (e.branch and width(e.branch) + 3 or 0)
  if e.cwd then table.insert(parts, yellow(truncate(short_path(e.cwd), room))) end
  if e.branch then table.insert(parts, green(BRANCH_ICON .. " " .. e.branch)) end
  return " " .. table.concat(parts, " ")
end

-- A label, a bar, a percentage, and a note. Every gauge's bar starts at the
-- same column and has the same length.
local function gauge_line(label, percent, note, bar_cells)
  local gauge
  if percent then
    gauge = bar(percent, bar_cells) .. " " .. tone(percent)(string.format("%3d%%", whole(percent)))
  else
    gauge = gray(string.rep("░", bar_cells)) .. "    –"
  end
  return " " .. label .. string.rep(" ", 4 - width(label)) .. gauge .. "  " .. dim(note)
end

local LIMITS = { { "5h", "five_hour" }, { "7d", "seven_day" } }

-- The head line, then the context and each rate limit as gauges.
local function entry_lines(e, cols, now)
  -- " ctx " + bar + " 100%  " + the longest note, such as "resets Wed 00:00".
  local bar_cells = math.max(10, math.min(40, cols - 30))
  local lines = { head_line(e, cols) }

  local detail = {}
  if e.ctx_percent then table.insert(detail, tokens(e.ctx_tokens) .. "/" .. tokens(e.ctx_size)) end
  if e.cost_usd then table.insert(detail, string.format("$%.2f", e.cost_usd)) end
  table.insert(lines, gauge_line("ctx", e.ctx_percent, table.concat(detail, "  "), bar_cells))

  for _, limit in ipairs(LIMITS) do
    local w = e.rate_limits and e.rate_limits[limit[2]]
    if type(w) == "table" and w.used_percentage then
      local reset = reset_time(w.resets_at, now)
      table.insert(lines, gauge_line(limit[1], w.used_percentage, reset and ("resets " .. reset) or "", bar_cells))
    end
  end
  return lines
end

local function draw(lines, rows)
  -- Never write past the last row, which would scroll the screen.
  while #lines > rows do
    table.remove(lines)
  end
  -- \27[3J drops the scrollback, where a taller frame would otherwise linger.
  io.write("\27[H\27[3J" .. table.concat(lines, "\27[K\n") .. "\27[K\27[J")
  io.flush()
end

-- The tab ------------------------------------------------------------------------

-- The session holding this pane, looked up on each tick, since the pane's tab
-- can move to another session.
local session_id = rex.session_id

-- Follows the pane to the session now holding it. Methods acting on a session
-- need the script attached to it, and the session the pane left is no longer
-- needed, if it still exists.
local function follow_session()
  local r = rex.call("target.resolve", { kinds = { "session" }, queries = { rex.block_id } })
  local found = r and r.results and r.results[1]
  local current = found and found.target and found.target.session_id
  if not current or current == session_id then return end
  if not rex.call("session.attach", { session_id = current }) then return end
  rex.call("session.detach", { session_id = session_id })
  session_id = current
end

local function size_of(block_id)
  return rex.call("block.method", { session_id = session_id, block_id = block_id, method = "size" })
end

-- The other panes of the tab: those running Claude Code, in layout order, and
-- whether another dashboard runs there that wins over this one.
local function scan(v, window)
  local claude, rival = {}, false
  for _, b in ipairs(view.blocks(window)) do
    if b.block_id ~= rex.block_id then
      if state.runs_claude(v.session_id, b) then
        table.insert(claude, b)
      elseif b.block_id < rex.block_id and state.runs_dashboard(v.session_id, b) then
        rival = true
      end
    end
  end
  return claude, rival
end

-- The pane last shown, kept while focus is on a pane without Claude Code.
local shown_block

-- The entry to show: the focused pane's, else the pane last shown, else the
-- first pane with one.
local function current_entry(claude, focused_id)
  -- The entry of pane `id`, or of the first pane with one when `id` is nil.
  local function try(id)
    for _, b in ipairs(claude) do
      if id == nil or b.block_id == id then
        local e = state.entry(b)
        if e then
          shown_block = b.block_id
          return e
        end
      end
    end
    return nil
  end
  return (focused_id and try(focused_id)) or (shown_block and try(shown_block)) or try(nil)
end

-- Pinned height --------------------------------------------------------------
-- Rex evens out a tab's panes whenever one opens or closes, and the window
-- may be resized, so the pane moves its top border back to HEIGHT rows.

local function first_block(node)
  if node.block_id then return node end
  return first_block(node.split.before)
end

-- Rex applies a resize a moment after the call, so skip the next tick.
local settling = false

-- Moves the border by the rows the pane is off. Borders and padding take part
-- of each pane, so the size of a row is measured on the pane above, where
-- they matter least. Only a pane some client shows has a real size, and only
-- the bottom half of the tab's top split is pinned.
local function pin_height(window, size)
  if not size.desired or #size.desired == 0 then return end
  if size.rows == HEIGHT or settling then
    settling = false
    return
  end
  local layout = view.tiled_layout(window)
  local split = layout and layout.split
  if not (split and split.direction == "vertical" and split.after.block_id == rex.block_id) then return end

  local above = first_block(split.before)
  local above_size = size_of(above.block_id)
  local above_share = above.rect and above.rect[4]
  if not (above_size and (above_size.rows or 0) > 0 and above_share and above_share > 0) then return end
  local row = above_share / above_size.rows
  rex.session.resize_pane {
    session_id = session_id,
    before_block_id = above.block_id,
    after_block_id = rex.block_id,
    direction = "vertical",
    ratio = math.min(0.99, math.max(0.05, split.ratio - (HEIGHT - size.rows) * row)),
  }
  settling = true
end

-- Closing --------------------------------------------------------------------
-- The pane closes itself at once when another dashboard runs in the tab, and
-- once no other pane of the tab has run Claude Code for IDLE_SECONDS. Claude
-- Code's SessionStart hook opens it again.

local idle_since

local function close_self()
  rex.call("block.close", { session_id = session_id, block_id = rex.block_id })
end

-- Whether the pane closed itself.
local function close_when_unneeded(claude, rival, now)
  if rival then
    close_self()
    return true
  end
  if #claude > 0 then
    idle_since = nil
    return false
  end
  idle_since = idle_since or now
  if now - idle_since < IDLE_SECONDS then return false end
  close_self()
  return true
end

-- Main loop -------------------------------------------------------------------

local function tick()
  local now = os.time()
  follow_session()
  local size = size_of(rex.block_id) or { columns = 80, rows = 24 }
  local v, err = rex.call("session.view", { session_id = session_id })
  local window = v and view.window_of(v, rex.block_id)
  if not window then
    draw({ " " .. red("Rex: " .. tostring(err or "this pane's tab wasn't found")) }, size.rows)
    return
  end

  local claude, rival = scan(v, window)
  if close_when_unneeded(claude, rival, now) then return end
  local e = current_entry(claude, window.focused_block_id)
  draw(
    e and entry_lines(e, size.columns, now)
      or { " " .. bold("Claude Code") .. "  " .. dim("No Claude Code session in this tab.") },
    size.rows
  )
  pin_height(window, size)
end

-- Hides the cursor, and turns off line wrapping so a line wider than the pane
-- is cut at its edge instead of pushing the frame down.
io.write("\27[?25l\27[?7l\27[2J")
tick()
rex.every(INTERVAL, tick)
