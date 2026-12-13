#!/bin/sh
# Removes the status files statusline.sh saved for Rex panes that no longer
# exist, and the temporary files it left when stopped halfway. Runs in a Rex
# pane ($REX_BLOCK), and removes no status file unless the server running
# that pane lists every pane it has.

[ -n "$REX_BLOCK" ] || exit 0
cd "$HOME/.local/state/rex-claude-usage" 2>/dev/null || exit 0

# Older than a minute, so none is still being written.
find . -maxdepth 1 -type f -name '.tmp.*' -mmin +1 -exec rm -f {} +

# Listed before asking Rex for its panes, so each file is compared with a list
# that includes its own pane, which existed before the file did.
set -- ????????-????-????-????-????????????.json
[ -f "$1" ] || exit 0

# A server that isn't running is never started, and a slow one is given up on.
api() { rex api call --autostart=false --timeout 2s "$@"; }

# Every pane of every session, including panes in no tab.
sessions=$(api session.list '{}') || exit 0
session_ids=$(printf '%s' "$sessions" | jq -r '.sessions // [] | .[].session_id') || exit 0
live=""
for session_id in $session_ids; do
  blocks=$(api session.list_blocks "$(jq -cn --arg id "$session_id" '{session_id: $id}')") || exit 0
  ids=$(printf '%s' "$blocks" | jq -r '.blocks // [] | .[].block_id // empty') || exit 0
  live="$live
$ids"
done
is_live() { printf '%s\n' "$live" | grep -Fqx "$1"; }

# The pane this script runs from is listed only by the server that runs it.
is_live "$REX_BLOCK" || exit 0

for file in "$@"; do
  is_live "block:${file%.json}" || rm -f "$file"
done
