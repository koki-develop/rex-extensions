#!/bin/sh
# Claude Code SessionStart hook: opens the usage dashboard in the Rex tab the
# session runs in, unless one is open there, then removes the status files of
# panes that are gone. Prints nothing, because SessionStart hook output
# becomes context for Claude. Failures to open the dashboard go to
# ~/.local/state/rex-claude-usage/session-start.log.

[ -n "$REX_BLOCK" ] || exit 0

log="$HOME/.local/state/rex-claude-usage/session-start.log"
if ! out=$(rex "do" claude_usage_show -b "$REX_BLOCK" 2>&1); then
  mkdir -p "$(dirname "$log")" &&
    printf '%s %s: %s\n' "$(date '+%Y-%m-%dT%H:%M:%S')" "$REX_BLOCK" "$out" >>"$log"
fi

"$(dirname "$0")/cleanup.sh" >/dev/null 2>&1
exit 0
