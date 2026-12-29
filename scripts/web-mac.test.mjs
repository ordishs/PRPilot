// Tests for the Mac layout logic of the web client. Run with: node --test scripts/*.test.mjs
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { TrailSwitcher, ageLabel, dateLabel, trailTabLabel } from '../App/Resources/web/trail.mjs'
import { boardCards } from '../App/Resources/web/board.mjs'
import { SETTINGS_TABS, settingKeys, isScoped } from '../App/Resources/web/settings.mjs'
import { itemActions, rebaseActions, removesOpenItem } from '../App/Resources/web/detail.mjs'
import { readStored, writeStored } from '../App/Resources/web/storage.mjs'
import { INPUT_CHUNK, fittingFontSize, inputQueue } from '../App/Resources/web/terminal-logic.mjs'

const trail = ['a', 'b', 'c']

test('one Tab highlights the previous ticket and releasing Control opens it', () => {
  const switcher = new TrailSwitcher()

  assert.equal(switcher.handle('tab', trail), null)
  assert.equal(switcher.highlight, 1)
  assert.equal(switcher.handle('controlReleased', trail), 'b')
  assert.equal(switcher.isOpen, false)
})

test('the switcher wraps both ways', () => {
  const switcher = new TrailSwitcher()

  switcher.handle('shiftTab', trail)
  assert.equal(switcher.highlight, 2)
  switcher.handle('tab', trail)
  assert.equal(switcher.highlight, 0)
  switcher.handle('shiftTab', trail)
  assert.equal(switcher.highlight, 2)
})

test('Escape closes, and landing on the current ticket opens nothing', () => {
  const switcher = new TrailSwitcher()

  switcher.handle('tab', trail)
  assert.equal(switcher.handle('escape', trail), null)
  assert.equal(switcher.isOpen, false)

  switcher.handle('tab', trail)
  switcher.handle('tab', trail)
  switcher.handle('tab', trail)
  assert.equal(switcher.handle('controlReleased', trail), null)
})

test('a trail with one ticket does not open the switcher', () => {
  const switcher = new TrailSwitcher()

  switcher.handle('tab', ['a'])

  assert.equal(switcher.isOpen, false)
})

test('ages read as the Mac writes them', () => {
  const now = new Date('2026-09-10T12:00:00Z')
  const before = (seconds) => new Date(now.getTime() - seconds * 1000).toISOString()

  assert.equal(ageLabel(before(30), now), 'now')
  assert.equal(ageLabel(before(120), now), '2m')
  assert.equal(ageLabel(before(7200), now), '2h')
  assert.equal(ageLabel(before(172800), now), '2d')
})

test('row dates read as the Mac writes them', () => {
  const now = new Date(2026, 8, 10, 12, 0)

  assert.equal(dateLabel(new Date(2026, 8, 10, 9, 5).toISOString(), now), 'Today 09:05')
  assert.equal(dateLabel(new Date(2026, 8, 9, 23, 0).toISOString(), now), 'Yesterday 23:00')
  assert.equal(dateLabel(new Date(2026, 2, 3, 8, 0).toISOString(), now), '3 Mar 08:00')
  assert.equal(dateLabel(new Date(2025, 2, 3, 8, 0).toISOString(), now), '3 Mar 2025')
})

test('a recent row names the tab it opens', () => {
  const agents = [{ key: 'codex', label: 'codex' }]

  assert.equal(trailTabLabel({ detail: { pane: 'github' } }, agents), 'GitHub')
  assert.equal(trailTabLabel({ detail: { pane: 'claude', agentKey: 'codex' } }, agents), 'codex')
})

function card(id, column, lastActivityAt, extra = {}) {
  return {
    id,
    title: id,
    owner: 'o',
    repo: 'r',
    number: 1,
    lastActivityAt,
    detail: { board: { column, badges: [] } },
    ...extra,
  }
}

test('the board groups cards by column, newest first, and leaves out covered issues', () => {
  const snapshot = {
    workspace: { boardColumns: [{ key: 'done', label: 'Done' }, { key: 'waiting', label: 'Waiting' }] },
    sections: [
      {
        kind: 'myWork',
        items: [
          card('old', 'done', '2026-01-01T00:00:00Z'),
          card('new', 'done', '2026-02-01T00:00:00Z'),
          card('wait', 'waiting', '2026-01-01T00:00:00Z'),
          { id: 'covered', title: 'covered', detail: { board: null } },
        ],
      },
    ],
  }

  const columns = boardCards(snapshot, '')

  assert.deepEqual(columns.map((column) => column.cards.map((c) => c.id)), [['new', 'old'], ['wait']])
  assert.deepEqual(boardCards(snapshot, 'wait').map((c) => c.cards.length), [0, 1])
})

test('every setting the Mac lets a remote caller change has a field on the web', () => {
  const swift = readFileSync(
    new URL('../Core/Sources/AppCore/GatewayBackend+AppModel.swift', import.meta.url),
    'utf8'
  )
  const block = swift.slice(swift.indexOf('remoteSettings: Set<String> = ['))
  const allowed = [...block.slice(0, block.indexOf(']\n')).matchAll(/"(\w+)"/g)].map((m) => m[1])

  assert.ok(allowed.length > 30)
  assert.deepEqual([...settingKeys()].sort(), allowed.sort())
})

test('the settings have the tabs of the Mac, and Remote is read-only', () => {
  assert.deepEqual(
    SETTINGS_TABS.map((tab) => tab.title),
    ['Appearance', 'Discovery', 'Tools', 'Claude', 'Coordinator', 'Remote']
  )
  assert.equal(SETTINGS_TABS.at(-1).sections.length, 0)
})

test('a query is scoped when it names a user, an org or a repo', () => {
  assert.equal(isScoped('review-requested:@me is:open'), true)
  assert.equal(isScoped('org:bsv-blockchain is:pr'), true)
  assert.equal(isScoped('is:open label:bug'), false)
})

const listing = { agents: [], issueStatuses: [], defaultAgent: 'claudeCode', failoverAgent: 'codex' }

function menuItem(detail, extra = {}) {
  return { id: 'o/r#1', kind: 'pr', baseBranch: 'main', localChanges: 0, detail, ...extra }
}

const keys = (entries) => entries.map((entry) => entry.key)

test('git actions appear only when the Mac allows control', () => {
  const item = menuItem({ canRebase: true, canPush: true, worktreePath: '/w' }, { localChanges: 2 })

  const off = keys(itemActions({ listing, access: { allowControl: false } }, item))
  const on = keys(itemActions({ listing, access: { allowControl: true } }, item))

  for (const key of ['rebase', 'push', 'discard']) {
    assert.ok(!off.includes(key), key)
    assert.ok(on.includes(key), key)
  }
})

test('discard asks first and says how much is lost', () => {
  const item = menuItem({ worktreePath: '/w' }, { localChanges: 2 })

  const discard = itemActions({ listing, access: { allowControl: true } }, item).find((e) => e.key === 'discard')

  assert.match(discard.confirm, /2 local changes/)
  assert.equal(discard.command.type, 'discardLocalChanges')
})

test('removing a dirty item from the web forces it only after a second warning', () => {
  const item = menuItem({}, { localChanges: 1 })

  const remove = itemActions({ listing, access: { allowControl: true } }, item).find((e) => e.key === 'remove')

  assert.equal(remove.command.force, true)
  assert.match(remove.confirm, /uncommitted/)
})

test('a paused rebase offers resolve, continue and abort', () => {
  const item = menuItem({ rebase: { state: 'conflicted', files: ['a'] } })

  assert.deepEqual(keys(rebaseActions({ access: { allowControl: true } }, item)), ['resolve', 'continue', 'abort'])
  assert.deepEqual(rebaseActions({ access: { allowControl: false } }, item), [])
})

test('the remove dialog names the item', () => {
  const access = { allowControl: true }
  const confirm = (extra) =>
    itemActions({ listing, access }, menuItem({}, { title: 'Fix the parser', ...extra })).find((e) => e.key === 'remove').confirm

  assert.match(confirm({}), /Fix the parser/)
  assert.match(confirm({ localChanges: 1 }), /Fix the parser/)
})

test('the remove key acts only on the item that the list view shows', () => {
  const list = { wide: true, view: 'list', open: { id: 'a' }, previewID: null, sheet: null, menu: null, typing: false }

  assert.equal(removesOpenItem('Backspace', list), true)
  assert.equal(removesOpenItem('Delete', list), true)
  assert.equal(removesOpenItem('Enter', list), false)

  const elsewhere = [
    { wide: false },
    { view: 'board' },
    { open: null },
    { previewID: 'b' },
    { sheet: 'settings' },
    { menu: { title: 'Add', entries: [] } },
    { typing: true },
  ]
  for (const change of elsewhere) {
    assert.equal(removesOpenItem('Backspace', { ...list, ...change }), false, JSON.stringify(change))
  }
})

function withStorage(descriptor, work) {
  const before = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')
  Object.defineProperty(globalThis, 'localStorage', { configurable: true, ...descriptor })
  try {
    work()
  } finally {
    if (before) Object.defineProperty(globalThis, 'localStorage', before)
    else delete globalThis.localStorage
  }
}

test('stored values round-trip', () => {
  const values = new Map()
  const storage = { getItem: (key) => values.get(key) ?? null, setItem: (key, value) => values.set(key, value) }

  withStorage({ value: storage }, () => {
    assert.equal(readStored('k'), null)
    writeStored('k', 'v')
    assert.equal(readStored('k'), 'v')
  })
})

test('a browser that throws on storage access reads as empty', () => {
  const denied = () => {
    throw new Error('SecurityError')
  }

  withStorage({ get: denied }, () => {
    assert.equal(readStored('k'), null)
    assert.doesNotThrow(() => writeStored('k', 'v'))
  })
})

const settle = () => new Promise((resolve) => setImmediate(resolve))

test('a large paste goes out in chunks, one at a time and in order', async () => {
  const sent = []
  let inFlight = 0
  const type = inputQueue(async (bytes) => {
    inFlight += 1
    assert.equal(inFlight, 1)
    await settle()
    inFlight -= 1
    sent.push(bytes)
  }, assert.fail)
  const paste = Uint8Array.from({ length: INPUT_CHUNK * 3 + 5 }, (_, i) => i % 251)

  type(paste)
  type([1, 2])
  while (sent.flat().length < paste.length + 2) await settle()

  assert.ok(sent.every((bytes) => bytes.length <= INPUT_CHUNK))
  assert.deepEqual(sent.flat(), [...paste, 1, 2])
})

test('a chunk fits the body limit of the Mac', () => {
  assert.ok(Math.ceil(INPUT_CHUNK / 3) * 4 + 1024 < 256 * 1024)
})

test('a refused chunk drops the rest of the paste, and later typing still goes out', async () => {
  const sent = []
  const errors = []
  let refuse = true
  const type = inputQueue(async (bytes) => {
    if (refuse) throw new Error('refused')
    sent.push(bytes)
  }, (message) => errors.push(message))

  type(new Uint8Array(INPUT_CHUNK * 2))
  await settle()
  refuse = false
  type([7])
  await settle()

  assert.deepEqual(errors, ['refused'])
  assert.deepEqual(sent, [[7]])
})

test('the terminal font shrinks until the size of the Mac fits, down to a floor', () => {
  const natural = { cols: 100, rows: 40 }

  assert.equal(fittingFontSize({ cols: 100, rows: 40 }, natural, 12), 12)
  assert.equal(fittingFontSize({ cols: 80, rows: 24 }, natural, 12), 12)
  assert.equal(fittingFontSize({ cols: 150, rows: 40 }, natural, 12), 8)
  assert.equal(fittingFontSize({ cols: 100, rows: 60 }, natural, 12), 8)
  assert.equal(fittingFontSize({ cols: 500, rows: 40 }, natural, 12), 6)
})

test('the copied worktree path is quoted for a shell', () => {
  const item = menuItem({ worktreePath: "/a b/it's" })

  const copy = itemActions({ listing, access: {} }, item).find((e) => e.key === 'copyWorktree')

  assert.equal(copy.copy, "'/a b/it'\\''s'")
})
