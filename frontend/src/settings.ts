import type { main } from '../wailsjs/go/models'

// The files Settings can edit: the window's own config, its added repos'
// configs, then the global file (~/.config/grove/workspaces.toml), which only
// carries prompts for a window that doesn't otherwise use it.
export const GLOBAL_LABEL = 'All of grove (prompts)'

export type SettingsFile = { path: string; label: string | null } // label null: name it after its repo

export function settingsFiles(config: string, repos: { config: string }[], global: string): SettingsFile[] {
  const own = [...new Set([config, ...repos.map((r) => r.config)])].filter(Boolean)
  const files: SettingsFile[] = own.map((path) => ({ path, label: null }))
  if (global && !own.includes(global)) files.push({ path: global, label: GLOBAL_LABEL })
  return files
}

// promptsOnly: the file is the global one and no repo in this window uses it,
// so Settings shows only its prompts.
export const promptsOnly = (path: string, files: SettingsFile[]) => files.some((f) => f.path === path && f.label === GLOBAL_LABEL)

export const MODES = ['auto', 'default', 'acceptEdits', 'plan', 'bypassPermissions']
// modeOptions: the modes to offer, plus a file's unknown mode so the select
// shows what's there (saving it is refused) rather than quietly showing auto.
export const modeOptions = (mode: string) => (!mode || MODES.includes(mode) ? MODES : [...MODES, mode])

export const FORS: [string, string][] = [
  ['', 'both'],
  ['issue', 'issue'],
  ['project', 'project'],
]

export const blankPrompt = (): main.Prompt => ({ name: '', mode: 'auto', for: '', labels: [], text: '' }) as main.Prompt
