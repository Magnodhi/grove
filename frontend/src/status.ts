// A sidebar row's status beside its branch: uncommitted files, commits ahead
// and behind, and the branch's PR. Mirrors Go's RowStatus (status.go).
export type Row = {
  dirty: number
  ahead: number
  behind: number
  base: string // what behind counts against
  pr?: { number: number; state: string; url: string } | null
}

export type Part = { text: string; title: string; cls: string; url?: string }

const n = (k: number, one: string, many: string) => `${k} ${k === 1 ? one : many}`

// statusParts is what the row shows, in order; zeros are left out.
export function statusParts(s: Row | undefined): Part[] {
  if (!s) return []
  const parts: Part[] = []
  if (s.dirty) parts.push({ text: `~${s.dirty}`, title: n(s.dirty, 'uncommitted file', 'uncommitted files'), cls: 'rs-dirty' })
  if (s.ahead) parts.push({ text: `↑${s.ahead}`, title: n(s.ahead, 'commit not pushed', 'commits not pushed'), cls: 'rs-ahead' })
  if (s.behind)
    parts.push({
      text: `↓${s.behind}`,
      title: `${n(s.behind, 'commit', 'commits')} on ${s.base} you don't have`,
      cls: 'rs-behind',
    })
  if (s.pr) {
    const { number, state, url } = s.pr
    parts.push({
      text: state === 'merged' ? 'merged' : `#${number} ${state}`,
      title: `PR #${number}: ${state}, click to open`,
      cls: `rs-pr rs-${state}`,
      url,
    })
  }
  return parts
}

export const isMerged = (s: Row | undefined) => s?.pr?.state === 'merged'
