#!/bin/sh
# Runs router.lua against the Rex server that started this script, which
# rex.lua does each time the server loads its configuration. The server's
# PATH may not hold rex, so this uses the server's own executable. The router
# ends with the server. Its output goes to
# ~/.local/state/rex-repo-sessions/router.log.

# Other programs load the configuration too, such as rex config check, and
# start this script with another parent, or with none once they have exited.
parent=$(ps -o command= -p "$PPID") || exit 0
case "$parent" in
  *" server run"*) ;;
  *) exit 0 ;;
esac

rex_bin=$(ps -o comm= -p "$PPID") || exit 1
log_dir="$HOME/.local/state/rex-repo-sessions"
mkdir -p "$log_dir" || exit 1
exec "$rex_bin" --autostart=false "do" "$(dirname "$0")/router.lua" --all >>"$log_dir/router.log" 2>&1
