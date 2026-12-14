-- Rex configuration module: starts the router each time the server loads its
-- configuration. Load it from init.lua with the repository root on
-- package.path:
--   require("repo-sessions.rex")
-- A router started by an earlier load gives way to the new one.

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$") or "."

local h, err = rex.exec.start({ "/bin/sh", here .. "/start.sh" }, { detach = true })
if not h then
  -- rex.log does nothing in a configuration file.
  local f = io.open(os.getenv("HOME") .. "/.local/state/rex-repo-sessions/router.log", "a")
  if f then
    f:write(os.date("%Y-%m-%dT%H:%M:%S ") .. "starting the router: " .. tostring(err) .. "\n")
    f:close()
  end
end
