# Start prompts: choose how Claude starts on a Linear ticket

## Why

Starting work from a Linear issue or project always seeds the lead Claude in
plan mode with a fixed "Plan the work…" prompt. The user never uses plan mode.
They want a short list of their own prompts ("/brainstorming this ticket,
investigate, and if you're ≥85% confident, implement the fix"), set per repo or
for all of grove, and to pick one at start so Claude gets going immediately.

## Goals

- Saved prompts, each with a name, text and Claude permission mode.
- Two scopes: global (all of grove) and per repo; both visible in the picker.
- One prompt per start, picked by key in **Start work**.
- Placeholders in prompt text: `{id}`, `{title}`, `{url}`, `{ticket}`.
- A prompt can be the default for issues with given Linear labels (e.g. bugs).
- Otherwise the default is the prompt picked last time.
- Re-run a prompt on a ticket whose worktree already exists, from the palette.

## Non-goals

- Several prompts or parallel attempts per start (one per start, confirmed).
- Prompts for anything other than Linear starts (new worktree dialog, etc.).
- Prompt files on disk / markdown prompt libraries (option C, rejected).

## Anti-goals

- Keeping the plan-mode start around. The user always runs Claude in auto
  mode; the fixed plan prompt and `--permission-mode plan` go entirely.
- Templates having to restate context grove already knows (worktree paths,
  branches, issue description, project issue list).
- Anything without a key (CLAUDE.md: keyboard first).

## Approaches considered

- **A. `[[prompt]]` tables in both TOML files (picked).** Global prompts in
  `~/.config/grove/workspaces.toml`, repo prompts in `.grove.toml`; grove always
  reads the global file's prompts, even when a repo has its own config. Edited
  in the existing Settings dialog. Trade-off: bends the rule that the global
  file is only a fallback, but just for prompts.
- **B. Separate `~/.config/grove/prompts.toml`.** Keeps the fallback rule clean,
  but adds a file to learn and a second file for Settings to edit.
- **C. One markdown file per prompt** (like Claude commands). Nice for long
  prompts and sharing, but awkward to edit in Settings and a new format.

User picked A: one file per scope, editable in the app.

## Config

Top-level in either file:

```toml
[[prompt]]
name   = "Brainstorm & fix"   # shown in the picker; key for overriding
mode   = "auto"               # auto | default | acceptEdits | plan | bypassPermissions; default "auto"
for    = "issue"              # issue | project | "" (both, default)
labels = ["Bug"]              # optional: default pick for issues with any of these labels
text   = """
/brainstorming {ticket}. Investigate the cause and if you have 85% or more
confidence you can resolve the problem, go ahead and implement the fix.
"""
```

- `Config` gains `Prompt []Prompt` (`toml:"prompt"`, json `prompt`).
- Prompts in a `.grove.toml` apply to that file's repos.
- **Merge:** the list for a lead repo = global prompts, then the repo file's
  prompts; a repo prompt with the same `name` (case-insensitive) replaces the
  global one in place. When the repo's config *is* the global file, it is just
  that file's list.
- **Built-in fallback, per ticket kind:** today's plan prompts are removed.
  In their place grove has one plain built-in, "Work on it" (`mode = "auto"`,
  text `Work on {ticket}.`), listed only when no configured prompt covers the
  ticket's kind after filtering by `for`. So a fresh install, or a user who
  defines only issue prompts, still gets a working start in auto mode for
  every kind. Built-ins are never written to any file. (Builder's call where
  they live.)
- **Prompts-only global file:** saving global prompts may create
  `~/.config/grove/workspaces.toml` holding only `[[prompt]]` entries. Today
  that file's mere existence makes it the fallback config (`resolveConfigPath`,
  `loadConfig`), and `readConfig` rejects a file with no `[[workspace]]` or
  `[[repo]]`. Config resolution must therefore treat a global file with no
  repos and no workspaces as absent: a repo without `.grove.toml` still gets
  the "set this repo up" flow, and the prompts-only file is never an error.
  Update the resolution tests and README (lines on the global fallback).
- Unknown `mode` is a config error shown like other config errors.

## Prompt text and placeholders

The prompt's `text` replaces only the instruction line of today's
`buildPrompt`; grove still appends the same context sections underneath
(where the worktrees are, "plan across every repo" line removed — see below,
issue description, or project description and issue list).

| Placeholder | Issue | Project |
|---|---|---|
| `{id}` | `ENG-512` | project name |
| `{title}` | issue title | project name |
| `{url}` | issue URL | project URL |
| `{ticket}` | `Linear issue ENG-512: <title> (<url>)` | `Linear project "<name>" (<url>)` |

Unknown `{...}` are left as written (prompts may contain braces).

The plan-specific lines in today's prompt ("Plan the work for…", "Make an
end-to-end plan…", "Plan across every repo before changing anything.", "Cover
the whole stack… order to ship in", the "don't plan them again" issue heading)
are removed. The shared context keeps neutral wording (e.g. "## Issues (done
ones are already shipped: build on them)"). Anyone wanting a plan writes a
prompt saying so.

## Start work dialog

Replaces the "Start Claude in plan mode" checkbox:

```
Start Claude in core with:            (+ "with the other 2 worktrees added")
 1  Brainstorm & fix        default · Bug
 2  Plan only               plan
 3  Just implement          acceptEdits
 0  Don't start Claude
▸ Show the prompt
```

- Lists the merged prompts for the **lead** repo, filtered by `for` against
  the ticket kind; recomputed when the lead changes.
- Keys `1`–`9` pick (shown in `<kbd>`), `0` = don't start Claude. ↩ creates as
  today. Digits must not fire while typing in the branch/name fields.
- More than 9 prompts: the rest are reachable with ↑/↓ while the list has
  focus (builder's call on exact focus handling), but keep the first 9 on keys.
- "Show the prompt" shows the resolved text and the real command, including
  `--permission-mode <mode>` (omitted for `default`).
- The worktree-only "Show the prompt" command line drops the hard-coded
  `claude --permission-mode plan`.
- **Default selection**, first that applies: (1) issue only: first prompt whose
  `labels` match one of the issue's labels (case-insensitive); (2) the prompt
  name picked last time, remembered in `localStorage` (like `REPOS_KEY`), if
  still listed (including "don't start"); (3) the first listed.
- The pick is remembered when Create is pressed.

## Backend

- `Seed` gains `Mode string`. `seedArgs(prompt, mode, addDirs)` adds
  `--permission-mode <mode>` only when mode is set and not `default`.
- A bound method returns the merged prompt list for a repo path, e.g.
  `Prompts(repoPath) ([]Prompt, error)`; or include it on `RepoInfo` in the
  snapshot (builder's call). Regenerate `frontend/wailsjs` either way.
- Global prompts are read from `configPath()` on load/reload even when the
  window's config is a `.grove.toml`; a missing global file means none.
  Parse errors in the global file surface but don't stop the window.

## Settings

- Each file's settings show a **Prompts** section: name, mode (select), for
  (select), labels (comma list, trimmed on save like `linear_labels`), text
  (multi-line textarea), add/remove — keyed like the existing pane rows.
- Global prompts must be editable even when the window only has `.grove.toml`
  files: Settings gains a way to open the global file's prompts (e.g. a
  "Global prompts" section or a second target). `isConfig` must admit the
  global path for this. Saving the global file must preserve everything else in
  it (it may hold repos/workspaces for other windows), as `writeConfig`
  round-tripping does today.
- If the global file doesn't exist, saving global prompts creates it with just
  `[[prompt]]` entries.

## Re-run on an existing worktree

- In the Linear palette, an issue whose worktree exists: ↩ still goes to it.
  A new key (proposed ⇧↩, shown on the row's hint) opens a small picker
  (same list and keys, lead = that worktree's repo, no "don't start" row) and
  sends the chosen prompt to that worktree's Claude.
- Delivery reuses `sessions.ask`: typed (not sent) into a running Claude so the
  user sees and confirms it; otherwise starts Claude with the prompt and mode.
  Note: mode can't change on an already-running Claude; the typed text is
  delivered regardless and the picker says "mode applies only if Claude isn't
  running" (builder's call on wording).
- Context for a re-run is single-repo (that worktree only) with the issue's
  description, as a single-repo start would be.
- Projects in the palette don't map to one worktree; re-run is issues only.

## Docs and keys

- README "Start work" section and Configuration example updated in the same
  change; `[[prompt]]` documented with placeholders, merge and default rules.
- New keys go in the help dialog (`shortcuts` table / help rows in App.tsx).

## Testing

- Go: table tests for merge (global only, repo only, override by name, global
  file is the repo file), `seedArgs` with/without mode, config parse of `mode`
  validation, and config resolution with a prompts-only global file (treated
  as absent; set-up flow still offered).
- Frontend: `start.ts` tests for placeholder expansion, default selection
  (label match, last used, first), `for` filtering, per-kind built-in
  fallback, and that no plan wording remains in the shared context.

## Calls I made (check these)

- Prompt text replaces only the instruction; grove keeps appending context.
- `for` field to separate issue and project prompts.
- `{ticket}` placeholder in addition to `{id}`/`{title}`/`{url}`.
- Override by name; repo prompts listed after global ones.
- Plan mode start removed. `mode` defaults to `auto`. A plain built-in
  "Work on it" (auto, `Work on {ticket}.`) fills in per ticket kind when no
  configured prompt covers it.
- A global file holding only prompts doesn't count as a global config, so
  repos without `.grove.toml` still get the set-up flow.
- Re-run types into a running Claude rather than sending, and uses ⇧↩.

## Left to the builder

Exact component structure, where built-ins live, snapshot vs method for
prompt lists, focus handling for >9 prompts, styling.
