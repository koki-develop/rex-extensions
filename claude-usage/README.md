# claude-usage

A pane across the bottom of a Rex tab showing the context usage of the Claude Code session in the tab. It opens when Claude Code starts in the tab and closes once Claude Code is gone.

## Setup

Requires `jq`. Replace `/path/to/rex-extensions` with where this repository is cloned.

`~/.claude/settings.json`:

```json
"statusLine": {
  "type": "command",
  "command": "/path/to/rex-extensions/claude-usage/statusline.sh"
},
"hooks": {
  "SessionStart": [
    {
      "hooks": [
        {
          "type": "command",
          "command": "/path/to/rex-extensions/claude-usage/session-start.sh"
        }
      ]
    }
  ]
}
```

`~/.config/rex/init.lua`:

```lua
package.path = "/path/to/rex-extensions/?.lua;" .. package.path

require("claude-usage.rex")
```

Then run `rex config reload`.
