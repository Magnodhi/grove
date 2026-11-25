import { test } from 'node:test'
import assert from 'node:assert/strict'
import { isMerged, statusParts, type Row } from './status.ts'

const row = (r: Partial<Row>): Row => ({ dirty: 0, ahead: 0, behind: 0, base: 'origin/main', pr: null, ...r })

test('nothing to show: no parts', () => {
  assert.deepEqual(statusParts(undefined), [])
  assert.deepEqual(statusParts(row({})), [])
})

test('every part, in order, with tooltips spelling it out', () => {
  const parts = statusParts(row({ dirty: 3, ahead: 2, behind: 5, pr: { number: 412, state: 'open', url: 'u' } }))
  assert.deepEqual(parts.map((p) => p.text), ['~3', '↑2', '↓5', '#412 open'])
  assert.deepEqual(parts.map((p) => p.title), [
    '3 uncommitted files',
    '2 commits not pushed',
    "5 commits on origin/main you don't have",
    'PR #412: open, click to open',
  ])
  assert.equal(parts[3].url, 'u')
  assert.equal(parts[0].url, undefined)
})

test('singular tooltips', () => {
  const parts = statusParts(row({ dirty: 1, ahead: 1, behind: 1 }))
  assert.deepEqual(parts.map((p) => p.title), [
    '1 uncommitted file',
    '1 commit not pushed',
    "1 commit on origin/main you don't have",
  ])
})

test('each PR state has its label and class', () => {
  for (const state of ['draft', 'approved', 'changes']) {
    const [p] = statusParts(row({ pr: { number: 7, state, url: 'u' } }))
    assert.equal(p.text, `#7 ${state}`)
    assert.match(p.cls, new RegExp(`\\brs-${state}\\b`))
  }
})

test('merged drops the number and dims the row', () => {
  const merged = row({ pr: { number: 7, state: 'merged', url: 'u' } })
  const [p] = statusParts(merged)
  assert.equal(p.text, 'merged')
  assert.equal(p.title, 'PR #7: merged, click to open')
  assert.equal(isMerged(merged), true)
  assert.equal(isMerged(row({ pr: { number: 7, state: 'open', url: 'u' } })), false)
  assert.equal(isMerged(undefined), false)
})
