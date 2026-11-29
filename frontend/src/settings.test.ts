import test from 'node:test'
import assert from 'node:assert/strict'
import { GLOBAL_LABEL, MODES, blankPrompt, modeOptions, promptsOnly, settingsFiles } from './settings.ts'

const G = '/home/u/.config/grove/workspaces.toml'

test('settingsFiles lists the window configs, then the global file', () => {
  const fs = settingsFiles('/a/.grove.toml', [{ config: '/a/.grove.toml' }, { config: '/b/.grove.toml' }], G)
  assert.deepEqual(fs, [
    { path: '/a/.grove.toml', label: null },
    { path: '/b/.grove.toml', label: null },
    { path: G, label: GLOBAL_LABEL },
  ])
  assert.equal(promptsOnly(G, fs), true)
  assert.equal(promptsOnly('/a/.grove.toml', fs), false)
})

test('settingsFiles: a window that uses the global file lists it once, as its own', () => {
  const fs = settingsFiles(G, [{ config: G }], G)
  assert.deepEqual(fs, [{ path: G, label: null }])
  assert.equal(promptsOnly(G, fs), false)
})

test('settingsFiles: no global path, no global entry', () => {
  assert.deepEqual(settingsFiles('/a/.grove.toml', [], ''), [{ path: '/a/.grove.toml', label: null }])
})

test('blankPrompt defaults to auto, for both', () => {
  assert.deepEqual({ ...blankPrompt() }, { name: '', mode: 'auto', for: '', labels: [], text: '' })
})

test('modeOptions: auto first, and an unknown mode is kept visible', () => {
  assert.equal(MODES[0], 'auto')
  assert.deepEqual(modeOptions(''), MODES)
  assert.deepEqual(modeOptions('plan'), MODES)
  assert.deepEqual(modeOptions('bogus'), [...MODES, 'bogus'])
})
