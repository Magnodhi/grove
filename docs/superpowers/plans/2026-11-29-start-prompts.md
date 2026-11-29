# Start Prompts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the fixed plan-mode Claude start in Linear "Start work" with saved prompts (global + per repo), picked by key, each with its own permission mode (default `auto`), plus re-running a prompt on an existing worktree.

**Architecture:** `[[prompt]]` tables join `Config`. The App keeps the global file's prompts beside the window's configs and puts each repo's merged list on `RepoInfo.Prompts`. The frontend filters by ticket kind, adds a built-in fallback, picks a default, expands placeholders and prepends the text to the existing context from `buildPrompt`. `Seed` carries the mode to `seedArgs`.

**Tech Stack:** Go (Wails v2, BurntSushi/toml), React + TypeScript, `node --test`.

**Spec:** `docs/superpowers/specs/2026-11-29-start-prompts-design.md`

## Global Constraints

- Modes allowed: `auto | default | acceptEdits | plan | bypassPermissions`; empty means `auto`. `default` adds no `--permission-mode` flag.
- Placeholders: `{id}`, `{title}`, `{url}`, `{ticket}`; unknown `{...}` left as written.
- `{ticket}` = `Linear issue ENG-512: <title> (<url>)` / `Linear project "<name>" (<url>)`. For a project `{id}` and `{title}` = project name.
- Built-in fallback: name `Work on it`, mode `auto`, text `Work on {ticket}.`, listed only when no configured prompt covers the ticket kind.
- Override by name is case-insensitive; repo prompts listed after global; a same-named repo prompt replaces the global one in its position.
- No plan wording left anywhere in the generated context.
- Keyboard first: every new action has a key shown in `<kbd>` and in the help dialog (CLAUDE.md, `.claude/rules/frontend.md`).
- Ticket text never enters the shell command line: prompts travel in env (`GROVE_SEED_PROMPT`) as today.
- `frontend/wailsjs/` regenerated with `wails generate module` after bound-type changes, never hand-edited.
- README updated in the same change as keys/behaviour/config.
- Conventional commits with a why-body for non-trivial changes.

## Review Focus

1. **Prompts-only global file + repo without `.grove.toml`** → setup flow still offered, no "no [[workspace]] or [[repo]]" error (Task 1 test `TestLoadConfigIgnoresPromptsOnlyGlobal`).
2. **Typing digits in the branch / worktree name inputs** of Start work must not change the pick (Task 5 manual check via see-it; handler guards on `e.target` being an input).
3. **Global file holding repos/workspaces for another window** — saving global prompts from Settings must keep those intact (Task 3 test `TestSaveGlobalPromptsKeepsRest`).
4. **Saved last-used prompt name no longer listed** (renamed/removed, or switched lead) → falls back to label match / first, never to a blank selection (Task 4 test `defaultPrompt ignores a stale last pick`).
5. **Prompt text with braces that aren't placeholders** (e.g. JSON, `{foo}`) passes through untouched (Task 4 test `expand leaves unknown braces`).

---

## File Structure

- `config.go` — `Prompt` type, `Config.Prompt`, `validModes`, `mergePrompts`, `readGlobalPrompts`, prompts-only global treated as absent in `loadConfig`; mode validated in `readConfig`.
- `session.go` — `seedArgs(prompt, mode, addDirs)`.
- `start.go` — `Seed.Mode`; `StartRepo` passes it.
- `app.go` — `App.global []Prompt`, load/reload, `RepoInfo.Prompts`, `Snapshot.GlobalConfig`, global path admitted by `isConfig`, `Settings`/`SaveSettings` tolerate a missing global file, new bound `AskPrompt`.
- `frontend/src/prompts.ts` (new) + `prompts.test.ts` — pure prompt logic.
- `frontend/src/start.ts` / `start.test.ts` — `buildPrompt` loses plan wording, gains an instruction argument.
- `frontend/src/Linear.tsx` — picker in StartWork, `PromptPicker` component, palette ⇧↩.
- `frontend/src/App.tsx` — re-run modal wiring, Settings Prompts section + global target, help rows.
- `README.md` — Linear section, Configuration example, keys table.

---

### Task 1: Prompt config, merge, and prompts-only global file

**Files:**
- Modify: `config.go` (types near `Config`, `loadConfig` at ~182, `readConfig` at ~196)
- Test: `config_test.go`

**Interfaces:**
- Produces:
  - `type Prompt struct { Name string \`toml:"name" json:"name"\`; Mode string \`toml:"mode,omitempty" json:"mode"\`; For string \`toml:"for,omitempty" json:"for"\`; Labels []string \`toml:"labels,omitempty" json:"labels"\`; Text string \`toml:"text" json:"text"\` }`
  - `Config.Prompt []Prompt \`toml:"prompt,omitempty" json:"prompt"\`` (after `Workspace`)
  - `func checkPrompts(ps []Prompt, path string) error` — errors on mode not in `validModes` or `For` not in `"" | "issue" | "project"`, naming the prompt and file.
  - `func mergePrompts(global, repo []Prompt) []Prompt`
  - `func readGlobalPrompts() ([]Prompt, error)` — reads `configPath()`; missing file → `nil, nil`; returns only `Prompt` (validated).

- [ ] **Step 1: Write failing tests** in `config_test.go`:
  - `TestMergePrompts` table: global only `[A,B]` → `[A,B]`; repo only `[C]` → `[C]`; global `[A,B]` + repo `[b',C]` (name `"b"`) → `[A,b',C]`; both nil → nil.
  - `TestReadConfigRejectsBadMode`: file with `[[repo]]` and `[[prompt]] name="x" mode="yolo" text="t"` → error containing `"yolo"`.
  - `TestReadGlobalPrompts`: `t.Setenv("HOME", tmp)`; no file → `nil, nil`; file `~/.config/grove/workspaces.toml` with only two `[[prompt]]` → both returned.
  - `TestLoadConfigIgnoresPromptsOnlyGlobal`: HOME=tmp with prompts-only global; `t.Chdir` into a fresh `git init` repo without `.grove.toml`; `loadConfig()` → `Missing == true`, `Path` = `<repo>/.grove.toml`, no error.
- [ ] **Step 2: Run** `go test -run 'Prompt|LoadConfigIgnores' ./...` — expect FAIL (undefined).
- [ ] **Step 3: Implement.** `readConfig` calls `checkPrompts`. `loadConfig`: when the resolved path is the global one (`!isLocal`) and the file decodes with no repos and no workspaces, treat it as absent (fall through to the Missing / error branch). `mergePrompts` compares names with `strings.EqualFold`.
- [ ] **Step 4: Run** the same command — PASS; then `go test ./...` — PASS.
- [ ] **Step 5: Commit** `feat: [[prompt]] config with global and repo merge`.

### Task 2: Seed mode and AskPrompt

**Files:**
- Modify: `session.go:195-208` (`seedArgs`), `start.go:93-133` (`Seed`, `StartRepo`), `sync.go:550` (AskClaude's call site is unaffected; leave), `app.go` (new bound method)
- Test: `session_test.go` (`TestSeedArgs`, `TestSeedKeepsTicketTextOutOfTheCommand`), `start_test.go` (`TestStartRepo`)

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `func seedArgs(prompt, mode string, addDirs []string) (args string, env []string)` — `mode == "" ` → `auto`; `mode == "default"` → no flag.
  - `Seed{ Prompt string; Mode string \`json:"mode"\`; AddDirs []string }`
  - `func (a *App) AskPrompt(dir, prompt, mode string) (string, error)` — finds the workspace, `args, env := seedArgs(prompt, mode, nil)`, returns `a.sess.ask(ws, args, env, prompt)` (pane id). Error `no workspace at <dir>` when missing.

- [ ] **Step 1: Update tests.** `TestSeedArgs`: `seedArgs("p", "", nil)` → `--permission-mode auto "$GROVE_SEED_PROMPT"`; `seedArgs("p", "default", nil)` → `"$GROVE_SEED_PROMPT"`; `seedArgs("it's", "acceptEdits", ["/a","/b c"])` → `--permission-mode acceptEdits --add-dir "$GROVE_SEED_DIR_1" --add-dir "$GROVE_SEED_DIR_2" "$GROVE_SEED_PROMPT"` with env as today. Fix other `seedArgs` callers in tests to pass a mode. `TestStartRepo`: lead seed `Seed{Prompt:"go", Mode:"auto", AddDirs:...}` and expected args from `seedArgs("go","auto",...)`. Add `TestAskPrompt` in `start_test.go`: workspace not open → its Claude pane's args equal `seedArgs("p","auto",nil)`; unknown dir → error.
- [ ] **Step 2: Run** `go test -run 'Seed|StartRepo|AskPrompt' ./...` — FAIL.
- [ ] **Step 3: Implement**; update `seedArgs`' doc comment (no plan mode).
- [ ] **Step 4: Run** — PASS. Then `wails generate module`.
- [ ] **Step 5: Commit** `feat: seed Claude with a chosen permission mode` (include `frontend/wailsjs`).

### Task 3: App exposes prompts; Settings can edit the global file

**Files:**
- Modify: `app.go` (`App` struct, `newApp` ~127, `reloadConfig` ~242, `isConfig` ~271, `State` ~440, `Settings`/`SaveSettings` ~491-529, `RepoInfo`, `Snapshot`)
- Test: `app_test.go`

**Interfaces:**
- Consumes: `readGlobalPrompts`, `mergePrompts`, `checkPrompts` (Task 1).
- Produces:
  - `App.global []Prompt` (guarded by `a.mu`), loaded in `newApp` and `reloadConfig`; a global read error goes to `a.cfgErr`-style surfacing but doesn't block (keep previous list).
  - `RepoInfo.Prompts []Prompt \`json:"prompts"\`` = `mergePrompts(a.global, <prompts of that repo's config file>)`; when the repo's config is `configPath()` itself, just that file's prompts.
  - `Snapshot.GlobalConfig string \`json:"globalConfig"\`` = `configPath()`.
  - `isConfig(configPath())` → true.
  - `Settings(configPath())` on a missing file → empty `Config`, version `fileVersion(nil)`.
  - `SaveSettings(configPath(), cfg, v)` on a missing file → creates the dir and file (`os.MkdirAll`), then reloads.
  - `trimList` applied to each `cfg.Prompt[i].Labels`; `checkPrompts` run before writing (error returned, nothing written).

- [ ] **Step 1: Write failing tests:**
  - `TestRepoInfoPrompts`: HOME=tmp with global `[[prompt]]` A and B; repo `.grove.toml` with `[[prompt]] name="b"` and C; `State().Repos[0].Prompts` names = `[A, b, C]`.
  - `TestSaveGlobalPromptsCreatesFile`: HOME=tmp, no global file; `Settings(configPath())` ok; `SaveSettings` with one prompt → file exists, `readGlobalPrompts` returns it; `State().Repos[0].Prompts` includes it.
  - `TestSaveGlobalPromptsKeepsRest`: global file with a `[[workspace]]` + `terminal = "x"`; Settings → add prompt → SaveSettings → re-read file still has the workspace and terminal.
  - `TestSaveSettingsRejectsBadMode`: mode `"yolo"` → error, file unchanged.
- [ ] **Step 2: Run** `go test -run 'RepoInfoPrompts|GlobalPrompts|BadMode' ./...` — FAIL.
- [ ] **Step 3: Implement.** Use the existing `newTestApp` / HOME pattern at `app_test.go:41`.
- [ ] **Step 4: Run** — PASS; `go test ./... && go vet ./...` — PASS. `wails generate module`.
- [ ] **Step 5: Commit** `feat: expose merged prompts per repo and edit global prompts` (include `frontend/wailsjs`).

### Task 4: Pure prompt logic and plan-free context

**Files:**
- Create: `frontend/src/prompts.ts`, `frontend/src/prompts.test.ts`
- Modify: `frontend/src/start.ts` (`buildPrompt`), `frontend/src/start.test.ts`

**Interfaces:**
- Consumes: `main.Prompt` (`name, mode, for, labels, text`), `Ticket` from `start.ts`.
- Produces (in `prompts.ts`):
  - `export const PROMPT_KEY = 'grove.startPrompt'`
  - `export const NO_CLAUDE = ''` — the picker's "don't start Claude" value.
  - `export const BUILT_IN: main.Prompt` — `{ name: 'Work on it', mode: 'auto', for: '', labels: [], text: 'Work on {ticket}.' }`
  - `export function promptsFor(t: Ticket, ps: main.Prompt[]): main.Prompt[]` — filter by `for` (`''` matches both); empty → `[BUILT_IN]`.
  - `export function defaultPrompt(t: Ticket, ps: main.Prompt[], last: string | null): string` — returns a prompt name or `NO_CLAUDE`; order: issue label match (case-insensitive) → `last` if it's `NO_CLAUDE` or a listed name → first name.
  - `export function expand(text: string, t: Ticket): string`
  - `export function modeOf(p: main.Prompt): string` — `p.mode || 'auto'`.
- `start.ts`: `buildPrompt(t: Ticket, targets: Target[], instruction: string): string` — `instruction` (already expanded) comes first, replacing the "Plan the work…" / "Make an end-to-end plan…" heading; the ticket line stays in the context as `Linear issue ENG-412: <title>\n<url>` / `Linear project "<name>"\n<url>` so a prompt saying "this ticket" without placeholders still works; drop "Plan across every repo…" and "Cover the whole stack…" lines; issues heading becomes `## Issues (done ones are already shipped: build on them)`.

- [ ] **Step 1: Write failing tests** in `prompts.test.ts`:
  - `promptsFor filters by kind`; `promptsFor falls back to the built-in per kind` (only issue prompts configured → project gets `[BUILT_IN]`).
  - `defaultPrompt prefers a label match` (issue labels `['Bug: In Production']`, prompt labels `['bug: in production']`); `defaultPrompt uses the last pick`; `defaultPrompt keeps "don't start"` (`last = ''` → `''`); `defaultPrompt ignores a stale last pick` (`last='gone'` → first name); projects ignore labels.
  - `expand fills placeholders` for issue and project with the exact strings from Global Constraints; `expand leaves unknown braces` (`'{"a":1} {foo}'` unchanged).
  - `modeOf defaults to auto`.
  Update `start.test.ts` expected strings: pass `'Do it.'` as instruction, assert it leads, assert the ticket line (`Linear issue ENG-412: Let people snooze` + URL) follows it, assert no `/\bplan/i` in output for issue and project.
- [ ] **Step 2: Run** `cd frontend && npm test` — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `cd frontend && npm test` — PASS (Linear.tsx won't type-check until Task 5; that's fine before `npm run build`).
- [ ] **Step 5: Commit** `feat: prompt selection and placeholders, plan wording out of the context`.

### Task 5: Picker in Start work

**Files:**
- Modify: `frontend/src/Linear.tsx` (`StartWork` ~384-600), `frontend/src/style.css`

**Interfaces:**
- Consumes: `promptsFor`, `defaultPrompt`, `expand`, `modeOf`, `PROMPT_KEY`, `NO_CLAUDE` (Task 4); `RepoInfo.prompts` (Task 3); `Seed.mode` (Task 2); `buildPrompt(t, targets, instruction)`.
- Produces: `export function PromptList(props: { prompts: main.Prompt[]; pick: string; onPick: (name: string) => void; allowNone: boolean })` — renders rows `<kbd>1</kbd> name  mode · labels` and, if `allowNone`, `<kbd>0</kbd> Don't start Claude`; reused by Task 6.

- [ ] **Step 1: Implement in `StartWork`:** replace `seed` state with `pick` (name), initialised from `defaultPrompt(ticket, promptsFor(ticket, repoOf(lead).prompts ?? []), localStorage.getItem(PROMPT_KEY))`; recompute the list when `lead` changes, keeping `pick` if still listed else the new default. The form's `onKeyDown` handles `1`–`9`/`0` when `e.target` is not an `INPUT`/`TEXTAREA` and no modifier is held. Header line: `Start Claude in {lead} with:` (+ existing "with the other N worktrees added"). Seed = `{ prompt: buildPrompt(ticket, targets, expand(p.text, ticket)), mode: modeOf(p), addDirs }`, or the zero seed for `NO_CLAUDE`. `create()` stores `pick` under `PROMPT_KEY` (wrapped in try/catch like other storage). "Show the prompt" command line: `claude` + (`--permission-mode <mode>` unless `default`) + `--add-dir …`. Prompts beyond nine: no digit; ↑/↓ on the focused list moves the pick.
- [ ] **Step 2: Build** `cd frontend && npm run build` — PASS.
- [ ] **Step 3: See it** (`see-it` skill) with a temp `.grove.toml` holding three prompts: press `2` → second picked; type `2` into the worktree-name field → name changes, pick doesn't; `0` → "Don't start Claude"; "Show the prompt" shows `--permission-mode auto` and no plan text. Screenshot.
- [ ] **Step 4: Commit** `feat: pick a saved prompt when starting work from Linear`.

### Task 6: Re-run a prompt on an existing worktree

**Files:**
- Modify: `frontend/src/Linear.tsx` (`SearchPalette` `onKey` ~232, row hint, new `PromptPicker` dialog), `frontend/src/App.tsx` (modal kinds, palette props ~928, ask helper ~310)

**Interfaces:**
- Consumes: `PromptList` (Task 5); `AskPrompt(dir, prompt, mode)` (Task 2); `buildPrompt`, `expand`, `promptsFor`, `defaultPrompt`, `modeOf`.
- Produces:
  - `SearchPalette` prop `onRerun: (ticket: Ticket, dir: string) => void`; ⇧↩ on an issue hit with `worktree` fetches `GetLinearIssue` then calls it. Hint on such rows: `↩ go to · ⇧↩ run a prompt`.
  - `export function PromptPicker(props: { ticket: Ticket; ws: main.WorkspaceInfo; repo: main.RepoInfo | undefined; running: boolean; onRun: (prompt: string, mode: string) => void; onCancel: () => void })` — `PromptList` with `allowNone=false`, ↩ runs, esc cancels; when `running`, note "Claude is running: the prompt is typed for you to send; its mode doesn't apply".
  - App modal `{ kind: 'linear-rerun'; ticket: Ticket; dir: string }`; on run: same busy-confirm as `askClaude`, then `api.AskPrompt(dir, prompt, mode)`, `openWs(dir)`, activate the returned pane.
  - Prompt for re-run: `buildPrompt(ticket, [{ repo: ws.repo, path: ws.dir, branch: ws.branch }], expand(p.text, ticket))`.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: Build** `cd frontend && npm run build` — PASS.
- [ ] **Step 3: See it:** palette on an issue with a worktree → ⇧↩ → picker → ↩ → Claude tab shows typed prompt (or starts with it). Screenshot.
- [ ] **Step 4: Commit** `feat: re-run a saved prompt on an issue's existing worktree`.

### Task 7: Settings: Prompts section and global prompts

**Files:**
- Modify: `frontend/src/App.tsx` (`SettingsForm` ~1229-1470), `frontend/src/style.css`

**Interfaces:**
- Consumes: `Snapshot.globalConfig`, `Config.prompt`, `Settings`/`SaveSettings` accepting the global path (Task 3).

- [ ] **Step 1: Implement.** The "Config file" select always appears when prompts exist anywhere and lists `snap.globalConfig` as `All of grove (prompts)` (unless it is already one of `configs`). When the global file is selected and is not one of the window's configs, show only the Prompts section. Prompts section (per file, under its own `<h3>Prompts</h3>`): per prompt — name input, mode `<select>` (the five modes, `auto` first), for `<select>` (`both`/`issue`/`project`), labels input (comma list, like `linear_labels`), text `<textarea>`; remove button; "Add prompt" button. Add/remove buttons follow the pane-row key conventions already in Settings.
- [ ] **Step 2: Build** `cd frontend && npm run build` — PASS; `make test` — PASS.
- [ ] **Step 3: See it:** add a global prompt, save, reopen Start work → it's listed; add a repo prompt with the same name → it replaces the global one. Screenshot.
- [ ] **Step 4: Commit** `feat: edit start prompts in Settings, globally and per repo`.

### Task 8: Docs and keys

**Files:**
- Modify: `README.md` (keys table ~137, Linear section ~221-252, Configuration example ~256+, global-fallback lines ~95 and ~257), `frontend/src/App.tsx` help rows (~211-221)

- [ ] **Step 1: Update README:** Start work paragraph describes the prompt picker (`1`–`9`, `0`, default rules), no plan mode; palette paragraph adds ⇧↩; Configuration example gains a commented `[[prompt]]` block with every field and the placeholder table; note that a global file holding only prompts is not used as a fallback config.
- [ ] **Step 2: Help rows:** `Start work: pick a prompt / don't start Claude` → `1–9 0`; `Linear search: go to / run a prompt / open in Linear` → `↩ ⇧↩ ⌘↩`.
- [ ] **Step 3: Run** `make test` — PASS.
- [ ] **Step 4: Review** with the `grove-review` agent; fix what it finds.
- [ ] **Step 5: Commit** `docs: start prompts in README and help`.
