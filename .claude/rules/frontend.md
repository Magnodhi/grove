---
paths:
  - "frontend/src/**"
---

# Frontend rules

## Keys on everything

- **Confirms**: use the confirm dialog in `App.tsx`. `Y` says yes, and so does `↩`
  unless the action is `danger` (destructive actions need an explicit `Y`).
  `N`/`Esc` says no, and `A`/`B` pick the alternate actions. Label every button
  with its key: `No <kbd>N</kbd>`.
- **Forms** (`dialog form`): `Tab` moves between fields, `↩` submits and `Esc`
  cancels. Show `<kbd>esc</kbd>` / `<kbd>↩</kbd>` on Cancel/Submit.
- **Sidebar rows**: the list cursor (`li.cursor`) is what row keys act on. An
  inline row action reuses the row's menu key: `⌘⌫` for its main or destructive
  action and `⌘W` to dismiss it. Give the row the cursor so the key reaches it.
- Read menu-key labels from the snapshot with `key(snap, '<menu label>')`
  (`util.ts`), never hard-coded, so they always match the `shortcuts` table.
- A new global action means adding a row to `shortcuts` in `app.go` and a `case`
  in `dispatch()` in `App.tsx`. The help dialog and ⌘ accelerator come with it.

## Structure

- Logic that can be pure (state transitions, timers, layout maths, parsing) goes
  in its own `src/<area>.ts` with `src/<area>.test.ts`, written in the style of
  `removal.ts`/`removal.test.ts`. Pass time in as a parameter (`now`) so tests
  don't sleep. Components stay thin.
- Tests use `node:test` + `node:assert/strict`, import with the `.ts` extension,
  and build Wails model objects with small casts (`as main.WorkspaceInfo`).
- Styles live in `style.css` and use the `:root` colour variables (`--accent`,
  `--danger`, `--waiting`, ...). Don't add new colour literals.
- Backend calls go through `../wailsjs/go/main/App`. If the method you need
  isn't there, add it to `App` in Go and regenerate (see CLAUDE.md).

## Check it

`npm run build` (type-check) and `npm test`, then the `see-it` skill to look at it.
