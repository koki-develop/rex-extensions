# repo-sessions

Keeps each Rex tab in a session named after the Git repository its first pane works in, such as `koki-develop/rex-extensions`.

- The first pane is the top left pane of the tab. Its directory is that of the program the pane started, usually its shell, so a command that works in another directory, such as `make -C`, doesn't move the tab.
- The name is `owner/repo` from the repository's `origin` remote, else the directory name of the repository. A worktree goes with the repository it belongs to.
- A tab moves when its first pane changes directory into another repository, when a tab opens, and when panes are moved or swapped. A tab whose first pane isn't in a Git repository stays where it is.
- A session is created when no session has the name, and destroyed when moving a tab leaves nothing in it, including blocks outside every tab.
- When the moved tab was the one shown in Rex.app, Rex.app goes on showing it in its new session. This needs Remote Control on, in Rex.app's Settings > General.

The Rex server starts the router each time it loads its configuration, and the router stops with the server. After a configuration reload, the router started by the reload takes over. The router's log is `~/.local/state/rex-repo-sessions/router.log`.

## Setup

Requires `git`. Replace `/path/to/rex-extensions` with where this repository is cloned.

`~/.config/rex/init.lua`:

```lua
package.path = "/path/to/rex-extensions/?.lua;" .. package.path

require("repo-sessions.rex")
```

Then run `rex config reload`.
