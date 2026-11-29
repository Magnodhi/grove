import type { main } from '../wailsjs/go/models'
import { buildPrompt, type Ticket } from './start.ts'

export const PROMPT_KEY = 'grove.startPrompt' // name of the prompt picked the last time work was started
export const NO_CLAUDE = '' // the picker's "don't start Claude" value

// BUILT_IN is listed only when no configured prompt covers the ticket kind.
export const BUILT_IN = { name: 'Work on it', mode: 'auto', for: '', labels: [], text: 'Work on {ticket}.' } as main.Prompt

const kind = (t: Ticket) => t.kind

export function promptsFor(t: Ticket, ps: main.Prompt[]): main.Prompt[] {
  const own = ps.filter((p) => !p.for || p.for === kind(t))
  return own.length ? own : [BUILT_IN]
}

// labelMatch is the name of the first prompt whose labels match one of an
// issue's labels, if any.
function labelMatch(t: Ticket, list: main.Prompt[]): string | null {
  if (t.kind !== 'issue') return null
  const have = (t.issue.labels ?? []).map((l) => l.toLowerCase())
  return list.find((p) => (p.labels ?? []).some((l) => have.includes(l.toLowerCase())))?.name ?? null
}

// rememberPick: whether a start's pick is saved for next time. A label-driven
// default is not (accepting "Brainstorm & fix" for a bug must not change what
// the next plain issue starts with); anything the user chose otherwise is.
export function rememberPick(t: Ticket, ps: main.Prompt[], pick: string): boolean {
  return pick !== labelMatch(t, promptsFor(t, ps))
}

// defaultPrompt: an issue's label match, else the last pick (a listed name or
// "don't start"), else the first prompt.
export function defaultPrompt(t: Ticket, ps: main.Prompt[], last: string | null): string {
  const list = promptsFor(t, ps)
  const hit = labelMatch(t, list)
  if (hit) return hit
  if (last === NO_CLAUDE || (last !== null && list.some((p) => p.name === last))) return last as string
  return list[0].name
}

// expand fills {id} {title} {url} {ticket}; any other brace text stays as written.
export function expand(text: string, t: Ticket): string {
  const v =
    t.kind === 'issue'
      ? { id: t.issue.id, title: t.issue.title, url: t.issue.url, ticket: `Linear issue ${t.issue.id}: ${t.issue.title} (${t.issue.url})` }
      : { id: t.project.name, title: t.project.name, url: t.project.url, ticket: `Linear project "${t.project.name}" (${t.project.url})` }
  return text.replace(/\{(id|title|url|ticket)\}/g, (_, k: keyof typeof v) => v[k])
}

export function modeOf(p: main.Prompt): string {
  return p.mode || 'auto'
}

// pickNames lists the picker's rows in order: the prompts, then "don't start".
const pickNames = (ps: main.Prompt[], allowNone: boolean) => [...ps.map((p) => p.name), ...(allowNone ? [NO_CLAUDE] : [])]

// digitPick is the row a digit key picks: 1–9 the first nine prompts, 0 "don't
// start" (when allowed); null when the key picks nothing.
export function digitPick(key: string, ps: main.Prompt[], allowNone: boolean): string | null {
  if (key === '0') return allowNone ? NO_CLAUDE : null
  const n = /^[1-9]$/.test(key) ? Number(key) : 0
  return n && n <= ps.length ? ps[n - 1].name : null
}

// stepPick moves the pick by one row (↑/↓), stopping at either end.
export function stepPick(pick: string, ps: main.Prompt[], allowNone: boolean, by: 1 | -1): string {
  const names = pickNames(ps, allowNone)
  const i = names.indexOf(pick)
  if (i < 0) return names[0] ?? pick
  return names[Math.min(names.length - 1, Math.max(0, i + by))]
}

// keepPick holds the pick across a list change (a new lead) while it is still
// listed, else falls back to the list's default.
export function keepPick(pick: string, ps: main.Prompt[], fallback: string): string {
  return pick === NO_CLAUDE || ps.some((p) => p.name === pick) ? pick : fallback
}

// permissionFlag is the claude flag for a prompt's mode; default needs none.
export function permissionFlag(p: main.Prompt): string {
  const m = modeOf(p)
  return m === 'default' ? '' : `--permission-mode ${m}`
}

// KeyTarget is the element a key landed on, as tag name and input type.
export type KeyTarget = { tag: string; type?: string }
export type Mods = { meta: boolean; ctrl: boolean; alt: boolean; shift: boolean }

// textField is an element that takes typed text, where digits and ↩ belong to it.
export const textField = (t: KeyTarget) => t.tag === 'TEXTAREA' || (t.tag === 'INPUT' && !['checkbox', 'radio'].includes(t.type ?? 'text'))

// pickerKey is what a key does in a dialog holding a PromptList: ↩ submits off
// a text field, button or link (those handle ↩ themselves), a digit picks a row,
// and anything with a modifier or in a text field is left alone.
export function pickerKey(key: string, mods: Mods, target: KeyTarget, ps: main.Prompt[], allowNone: boolean): { submit: true } | { pick: string } | null {
  if (mods.meta || mods.ctrl || mods.alt || mods.shift || textField(target)) return null
  if (key === 'Enter') return target.tag === 'BUTTON' || target.tag === 'A' ? null : { submit: true }
  const pick = digitPick(key, ps, allowNone)
  return pick === null ? null : { pick }
}

// rerunPick is the re-run picker's first pick: the start default, but never
// "don't start" (re-running always sends a prompt), so the first prompt then.
export function rerunPick(t: Ticket, ps: main.Prompt[], last: string | null): string {
  const d = defaultPrompt(t, ps, last)
  return d === NO_CLAUDE ? promptsFor(t, ps)[0].name : d
}

// rerunPrompt is what a re-run sends: the prompt's text with the context of
// that one worktree, as a single-repo start would have it.
export function rerunPrompt(t: Ticket, ws: main.WorkspaceInfo, p: main.Prompt): string {
  return buildPrompt(t, [{ repo: ws.repo, path: ws.dir, branch: ws.branch }], expand(p.text, t))
}

// RerunTarget is what the re-run picker needs about the worktree at dir.
export type RerunTarget = { ws: main.WorkspaceInfo; repo: main.RepoInfo | undefined; running: boolean }

// rerunTarget finds the worktree at dir and its repo (none for a manual
// [[workspace]]: built-in prompts only); null once the worktree is gone.
export function rerunTarget(snap: main.Snapshot, dir: string): RerunTarget | null {
  const ws = (snap.workspaces ?? []).find((w) => w.dir === dir)
  if (!ws) return null
  return {
    ws,
    repo: (snap.repos ?? []).find((r) => r.path === ws.repoPath),
    // "has a Claude tab": it may be a restored tab not yet started, which takes the prompt as launch args
    running: (ws.panes ?? []).some((p) => p.kind === 'claude'),
  }
}
