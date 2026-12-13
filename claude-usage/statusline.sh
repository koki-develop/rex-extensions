#!/bin/sh
# Claude Code statusLine command: saves the status JSON Claude Code sends on
# stdin, with the git branch, for the Rex pane ($REX_BLOCK) the session runs
# in. Prints nothing, so Claude Code shows no status line of its own.

input=$(cat)
[ -n "$REX_BLOCK" ] || exit 0

dir="$HOME/.local/state/rex-claude-usage"
mkdir -p "$dir" || exit 0

cwd=$(printf '%s' "$input" | jq -r '.workspace.current_dir // .cwd // empty' 2>/dev/null)
branch=""
if [ -n "$cwd" ]; then
  branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
fi

# Written to a temporary file and moved into place, so a reader never sees a
# file half written.
tmp=$(mktemp "$dir/.tmp.XXXXXX") || exit 0
if printf '%s' "$input" | jq -c --arg branch "$branch" '{git_branch: $branch, status: .}' >"$tmp"; then
  mv "$tmp" "$dir/${REX_BLOCK#block:}.json"
else
  rm -f "$tmp"
fi
