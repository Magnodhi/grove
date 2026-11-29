import test from 'node:test'
import assert from 'node:assert/strict'
import type { main } from '../wailsjs/go/models'
import { BUILT_IN, NO_CLAUDE, defaultPrompt, digitPick, expand, keepPick, modeOf, permissionFlag, pickerKey, promptsFor, rememberPick, rerunPick, rerunPrompt, rerunTarget, stepPick, textField } from './prompts.ts'
import type { Ticket } from './start.ts'

const issue: Ticket = {
  kind: 'issue',
  issue: { id: 'ENG-512', title: 'Rename a tab', url: 'https://linear.app/a/issue/ENG-512', labels: ['Bug: In Production'] } as main.LinearIssue,
}
const project: Ticket = { kind: 'project', project: { name: 'Notification controls', url: 'https://linear.app/a/project/nc' } as main.LinearProject }
const p = (name: string, o: Partial<main.Prompt> = {}) => ({ name, mode: '', for: '', labels: [], text: 'x', ...o }) as main.Prompt

test('promptsFor filters by kind', () => {
  const ps = [p('a', { for: 'issue' }), p('b', { for: 'project' }), p('c')]
  assert.deepEqual(promptsFor(issue, ps).map((x) => x.name), ['a', 'c'])
  assert.deepEqual(promptsFor(project, ps).map((x) => x.name), ['b', 'c'])
})

test('promptsFor falls back to the built-in per kind', () => {
  const ps = [p('a', { for: 'issue' })]
  assert.deepEqual(promptsFor(project, ps), [BUILT_IN])
  assert.deepEqual(promptsFor(issue, []), [BUILT_IN])
})

test('defaultPrompt prefers a label match', () => {
  const ps = [p('first'), p('bugfix', { labels: ['bug: in production'] })]
  assert.equal(defaultPrompt(issue, ps, 'first'), 'bugfix')
})

test('defaultPrompt uses the last pick', () => {
  assert.equal(defaultPrompt(issue, [p('a'), p('b')], 'b'), 'b')
})

test('defaultPrompt keeps "don\'t start"', () => {
  assert.equal(defaultPrompt(issue, [p('a')], NO_CLAUDE), '')
})

test('defaultPrompt ignores a stale last pick', () => {
  assert.equal(defaultPrompt(issue, [p('a'), p('b')], 'gone'), 'a')
  assert.equal(defaultPrompt(issue, [p('a')], null), 'a')
})

test('projects ignore labels', () => {
  const ps = [p('first'), p('bugfix', { labels: ['bug: in production'] })]
  assert.equal(defaultPrompt(project, ps, null), 'first')
})

test('expand fills placeholders', () => {
  assert.equal(
    expand('{id} / {title} / {url} / {ticket}', issue),
    'ENG-512 / Rename a tab / https://linear.app/a/issue/ENG-512 / Linear issue ENG-512: Rename a tab (https://linear.app/a/issue/ENG-512)',
  )
  assert.equal(
    expand('{id} {title} {url} {ticket}', project),
    'Notification controls Notification controls https://linear.app/a/project/nc Linear project "Notification controls" (https://linear.app/a/project/nc)',
  )
})

test('expand leaves unknown braces', () => {
  assert.equal(expand('{"a":1} {foo}', issue), '{"a":1} {foo}')
})

test('modeOf defaults to auto', () => {
  assert.equal(modeOf(p('a')), 'auto')
  assert.equal(modeOf(p('a', { mode: 'plan' })), 'plan')
})

test('digitPick maps 1-9 to prompts and 0 to don\'t start', () => {
  const ps = [p('a'), p('b'), p('c')]
  assert.equal(digitPick('1', ps, true), 'a')
  assert.equal(digitPick('3', ps, true), 'c')
  assert.equal(digitPick('4', ps, true), null)
  assert.equal(digitPick('0', ps, true), NO_CLAUDE)
  assert.equal(digitPick('0', ps, false), null)
  assert.equal(digitPick('x', ps, true), null)
})

test('digitPick stops at nine', () => {
  const ps = Array.from({ length: 11 }, (_, i) => p('p' + (i + 1)))
  assert.equal(digitPick('9', ps, true), 'p9')
  assert.equal(digitPick('10', ps, true), null)
})

test('stepPick moves through the rows and stops at the ends', () => {
  const ps = [p('a'), p('b')]
  assert.equal(stepPick('a', ps, true, 1), 'b')
  assert.equal(stepPick('b', ps, true, 1), NO_CLAUDE)
  assert.equal(stepPick(NO_CLAUDE, ps, true, 1), NO_CLAUDE)
  assert.equal(stepPick('a', ps, true, -1), 'a')
  assert.equal(stepPick('b', ps, false, 1), 'b')
  assert.equal(stepPick('gone', ps, true, 1), 'a')
})

test('keepPick holds a still-listed pick', () => {
  const ps = [p('a'), p('b')]
  assert.equal(keepPick('b', ps, 'a'), 'b')
  assert.equal(keepPick(NO_CLAUDE, ps, 'a'), NO_CLAUDE)
  assert.equal(keepPick('gone', ps, 'a'), 'a')
})

test('permissionFlag omits default', () => {
  assert.equal(permissionFlag(p('a', { mode: 'default' })), '')
  assert.equal(permissionFlag(p('a', { mode: 'plan' })), '--permission-mode plan')
  assert.equal(permissionFlag(p('a')), '--permission-mode auto')
})

const none = { meta: false, ctrl: false, alt: false, shift: false }
const list = { tag: 'DIV' }
const ps3 = [p('a'), p('b'), p('c')]

test('textField is text inputs and textareas, not checkboxes or radios', () => {
  assert.equal(textField({ tag: 'INPUT', type: 'text' }), true)
  assert.equal(textField({ tag: 'INPUT' }), true)
  assert.equal(textField({ tag: 'TEXTAREA' }), true)
  assert.equal(textField({ tag: 'INPUT', type: 'checkbox' }), false)
  assert.equal(textField({ tag: 'INPUT', type: 'radio' }), false)
  assert.equal(textField({ tag: 'BUTTON', type: 'submit' }), false)
  assert.equal(textField(list), false)
})

test('pickerKey: digits pick off a text field', () => {
  assert.deepEqual(pickerKey('2', none, list, ps3, true), { pick: 'b' })
  assert.deepEqual(pickerKey('0', none, list, ps3, true), { pick: NO_CLAUDE })
  assert.deepEqual(pickerKey('2', none, { tag: 'INPUT', type: 'checkbox' }, ps3, true), { pick: 'b' })
  assert.deepEqual(pickerKey('2', none, { tag: 'BUTTON', type: 'button' }, ps3, true), { pick: 'b' })
  assert.equal(pickerKey('0', none, list, ps3, false), null)
  assert.equal(pickerKey('7', none, list, ps3, true), null)
  assert.equal(pickerKey('x', none, list, ps3, true), null)
})

test('pickerKey: a text field keeps its digits and ↩', () => {
  assert.equal(pickerKey('2', none, { tag: 'INPUT', type: 'text' }, ps3, true), null)
  assert.equal(pickerKey('2', none, { tag: 'TEXTAREA' }, ps3, true), null)
  assert.equal(pickerKey('Enter', none, { tag: 'INPUT', type: 'text' }, ps3, true), null)
})

test('pickerKey: ↩ submits except on a button or link', () => {
  assert.deepEqual(pickerKey('Enter', none, list, ps3, true), { submit: true })
  assert.deepEqual(pickerKey('Enter', none, { tag: 'INPUT', type: 'checkbox' }, ps3, true), { submit: true })
  assert.deepEqual(pickerKey('Enter', none, { tag: 'FORM' }, ps3, true), { submit: true })
  assert.equal(pickerKey('Enter', none, { tag: 'BUTTON', type: 'button' }, ps3, true), null)
  assert.equal(pickerKey('Enter', none, { tag: 'A' }, ps3, true), null)
})

test('pickerKey: any modifier leaves the key alone', () => {
  for (const m of ['meta', 'ctrl', 'alt', 'shift'] as const) {
    assert.equal(pickerKey('2', { ...none, [m]: true }, list, ps3, true), null, m)
    assert.equal(pickerKey('Enter', { ...none, [m]: true }, list, ps3, true), null, m)
  }
})

test('rerunPick never picks "don\'t start"', () => {
  const ps = [p('a'), p('b'), p('fix', { labels: ['bug: in production'] })]
  assert.equal(rerunPick(issue, ps, NO_CLAUDE), 'fix') // label match still wins
  assert.equal(rerunPick(project, ps, NO_CLAUDE), 'a') // "don't start" last time: the first prompt
  assert.equal(rerunPick(project, ps, 'b'), 'b')
  assert.equal(rerunPick(project, [], NO_CLAUDE), BUILT_IN.name)
})

test('rerunPrompt gives the one worktree as context', () => {
  const ws = { repo: 'grove', dir: '/w/grove/eng-512', branch: 'stu/eng-512' } as main.WorkspaceInfo
  const got = rerunPrompt(issue, ws, p('a', { text: 'Review {id}.' }))
  assert.equal(got.split('\n\n')[0], 'Review ENG-512.')
  assert.ok(got.includes("You're in the grove worktree on branch stu/eng-512."))
})

test('rerunTarget', () => {
  const repo = { name: 'grove', path: '/r/grove' } as main.RepoInfo
  const ws = (dir: string, repoPath: string, kinds: string[]) => ({ dir, repoPath, panes: kinds.map((kind) => ({ kind })) }) as main.WorkspaceInfo
  const snap = {
    repos: [repo],
    workspaces: [ws('/w/a', '/r/grove', ['claude', 'shell']), ws('/w/b', '', ['shell']), { dir: '/w/c', repoPath: '/r/grove' } as main.WorkspaceInfo],
  } as main.Snapshot
  assert.deepEqual(rerunTarget(snap, '/w/a'), { ws: snap.workspaces[0], repo, running: true })
  assert.deepEqual(rerunTarget(snap, '/w/b'), { ws: snap.workspaces[1], repo: undefined, running: false }) // manual [[workspace]]
  assert.equal(rerunTarget(snap, '/w/c')?.running, false) // closed: no panes
  assert.equal(rerunTarget(snap, '/w/gone'), null)
  assert.equal(rerunTarget({} as main.Snapshot, '/w/a'), null)
})

test('rememberPick skips a pick that is the label default', () => {
  const ps = [p('first'), p('bugfix', { labels: ['bug: in production'] })]
  assert.equal(rememberPick(issue, ps, 'bugfix'), false)
})

test('rememberPick saves another pick on a label-match issue, including "don\'t start"', () => {
  const ps = [p('first'), p('bugfix', { labels: ['bug: in production'] })]
  assert.equal(rememberPick(issue, ps, 'first'), true)
  assert.equal(rememberPick(issue, ps, NO_CLAUDE), true)
})

test('rememberPick saves any pick with no label match, and for projects', () => {
  assert.equal(rememberPick(issue, [p('a'), p('b')], 'a'), true)
  const ps = [p('first'), p('bugfix', { labels: ['bug: in production'] })]
  assert.equal(rememberPick(project, ps, 'bugfix'), true)
})

test('keepPick falls back when the pick leaves an edited list', () => {
  assert.equal(keepPick('b', [p('a')], 'a'), 'a')
  assert.equal(keepPick('a', [p('a')], 'x'), 'a')
})
