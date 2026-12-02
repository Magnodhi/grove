# grove

A keyboard-driven git-worktree switcher: a Wails v2 desktop app (Go backend,
React + TypeScript frontend) that runs each worktree's tabs (Claude Code, shells)
in xterm panes. README.md is the user manual; read the relevant section before
changing behaviour.

## Commands

```sh
scripts/check.sh                  # everything CI and pre-push run (lint, vuln scan, tests, build)
scripts/check.sh fast             # pre-commit set: gofmt, vet, staged secret scan, tsc
cd frontend && npm test           # frontend unit tests (node --test, no framework)
cd frontend && npm run build      # tsc --noEmit + vite build -> frontend/dist
go test -run TestName ./...       # one Go test (needs frontend/dist, see below)
gofmt -w .                        # format
```

Lint exclusions, each with its reason, are in `.golangci.yml`. Fix a finding
rather than adding an exclusion unless it's grove's job (running commands and
paths from the user's config).

To see a UI change running, use the `see-it` skill: an isolated window, a browser
driver and screenshots. Don't run bare `wails dev`. Without `GROVE_STATE_DIR` it
hands off to the user's own grove window and exits.

## Gotchas

- The Go binary embeds `frontend/dist`: any Go build, vet or test fails until
  `scripts/bootstrap.sh` (or `npm run build`) has run once in this worktree.
- `frontend/wailsjs/` is generated from the bound `App` methods. After adding or
  changing an exported `App` method or its types, run `wails generate module`
  and commit the result. Never hand-edit it.
- Linux builds need `-tags webkit2_41`. On macOS, `CGO_CFLAGS`/`CGO_LDFLAGS` need
  `-mmacosx-version-min=13.0` (`scripts/check.sh` sets them).
- One window per repo, found by a unix socket in the user cache dir.
  `GROVE_STATE_DIR` moves it (tests, see-it). Socket paths are capped at ~104 bytes.
- The Claude Code hooks grove installs (`hooks.go`) go in the user's
  `~/.claude/settings.json`. Treat that file as user data: merge, never overwrite.

## Layout

Backend (package `main`, one file per area, `_test.go` beside each):
`app.go` bindings, menu and `shortcuts` table · `session.go` ptys and tabs ·
`worktree.go` git worktree ops · `sync.go` update-from-base · `status.go`
sidebar status (dirty/ahead/PR) · `linear.go` Linear API · `start.go` start
work across repos · `ipc.go` CLI-to-window socket · `config.go` `.grove.toml` ·
`restore.go` reopen after quit · `hooks.go` Claude hook install · `main.go` CLI.

Frontend (`frontend/src`): `App.tsx` (large: state and dispatch), `Sidebar.tsx`,
`Panes.tsx`, `Linear.tsx`, `UpdateDialog.tsx`, plus pure logic modules
(`removal.ts`, `layout.ts`, `start.ts`, `update.ts`, ...) each with a `.test.ts`.

## Conventions

- **Keyboard first.** Every action, button and confirm gets a key, shown on it
  in `<kbd>`. Menu actions get an entry in the `shortcuts` table in `app.go`,
  which also feeds the help dialog. See `.claude/rules/frontend.md`.
- New UI logic goes in a pure `src/*.ts` module with a test, not inline in
  `App.tsx`. Go logic gets a table test in the matching `_test.go`.
- When keys, behaviour or config change, update README.md in the same change.
- Commits: conventional (`feat:`, `fix:`, `chore:`, `ci:`), imperative subject,
  and a prose body explaining why for anything non-trivial.
- Releases only through `scripts/release.sh` (the `release` skill). Never edit
  the version in `wails.json` or push tags by hand.
