---
name: see-it
description: Run grove in a throwaway window and drive it from a browser to check a UI change for real - open dialogs, press keys, fire menu actions, read text and take screenshots. Use after changing anything in frontend/src or a bound App method, when asked to "see it", "show me", "screenshot", "check it works", or before claiming a UI change is done.
---

# See it

`app.sh` runs a dev build of grove with its own state dir (`GROVE_STATE_DIR`), so it
sits beside the user's real grove window without handing off to it or touching
its saved repos and tabs. The window serves the Wails browser dev server on
`http://localhost:34115`: the real frontend wired to the real Go backend.
`drive.mjs` drives that page with Playwright and takes screenshots.

## Loop

```sh
.claude/skills/see-it/app.sh start            # builds frontend + dev binary, waits for :34115
node .claude/skills/see-it/drive.mjs 'wait:.sidebar' 'menu:new' 'type:demo' 'shot:/tmp/grove-see-it/new.png'
.claude/skills/see-it/app.sh stop             # always stop when done
```

Then Read the PNG to look at it. Rebuild with `app.sh start` after every code change:
it serves the built `frontend/dist`, not a live-reloading Vite.

## Steps (all in one `drive.mjs` call)

Each call opens a fresh page, so dialogs and the list cursor last only for that call.
Put the whole interaction in one call, in order.

| step | does |
|---|---|
| `wait:<selector>` / `wait:<ms>` | wait for an element, or sleep |
| `menu:<action>` | what a native menu item or its ⌘ shortcut does |
| `press:<key>` | a key handled in the page: `Enter`, `Escape`, `ArrowDown`, `y`, `Tab` |
| `type:<text>` | type into the focused field |
| `click:<selector>` | CSS or `text=Remove` |
| `text:<selector>` | print an element's text |
| `eval:<js>` | print an expression's value |
| `shot:<path.png>` | screenshot (2x, 1440x900) |

**⌘ shortcuts are native menu accelerators, so they do not fire in a browser.**
Use `menu:<action>` instead: the action strings are the third column of
`shortcuts` in `app.go` (`new`, `checkout`, `linear`, `help`, `settings`, `close`,
`delete`, `update`, ...); `ws:0`..`ws:8` are ⌘1-⌘9. Keys the page handles itself
(dialog Y/N/Enter/Esc, list arrows, the filter) work with `press:`.

## Cautions

- The window shows the repo you started it in (default: this one). Creating,
  removing or updating worktrees there does it for real. For anything
  destructive, start it on a scratch repo: `app.sh start /tmp/some-scratch-repo`.
- Opening a worktree starts its `panes`, and grove's own `.grove.toml` starts
  `claude` there. Avoid opening worktrees unless the change needs a pane.
- `page error: Cannot read properties of null (reading 'nodes')` and one 404
  appear on every load in browser mode. They are noise, not your bug.
- Terminal panes render with xterm in the page, so their text is in the DOM
  (`text:.xterm-rows`).
- If `app.sh start` says it did not come up, read the log it prints. A stale
  window on :34115 is killed by `app.sh stop`.
