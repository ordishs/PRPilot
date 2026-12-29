// The board, the coordinator panel and the recent trail.
import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs'
import { runCommand, sendCommand } from '/api.js'
import { flatten, findItem } from '/listing.mjs'
import { boardCards } from '/board.mjs'
import { readStored, writeStored } from '/storage.mjs'
import { TrailSwitcher, ageLabel, dateLabel, trailTabLabel } from '/trail.mjs'
import { AgentTerminal } from '/terminal.js'

export const STATUS_TONES = {
  working: 'blue',
  'awaiting input': 'orange',
  idle: 'grey',
  limited: 'pink',
  finished: 'green',
  failed: 'red',
}

export function StatusDot({ agent }) {
  const tone = agent && STATUS_TONES[agent.status]
  if (!tone) return html`<span class="status-dot none"></span>`
  return html`<span
    class=${`status-dot ${tone}${agent.status === 'working' ? ' pulse' : ''}`}
    title=${[agent.kind, agent.status, agent.verdict].filter(Boolean).join(' · ')}
  ></span>`
}

const numbered = (item) => (item.number != null ? `#${item.number} · ${item.title}` : item.title)

function loadNumber(key, fallback) {
  const stored = Number(readStored(key))
  return stored > 0 ? stored : fallback
}

function dragWidth(event, start, apply) {
  event.preventDefault()
  const from = event.clientX
  const move = (moved) => apply(start, moved.clientX - from)
  const up = () => {
    window.removeEventListener('pointermove', move)
    window.removeEventListener('pointerup', up)
  }
  window.addEventListener('pointermove', move)
  window.addEventListener('pointerup', up)
}

const COLUMNS_KEY = 'prpilot.boardColumnWidths'

function loadWidths() {
  try {
    return JSON.parse(localStorage.getItem(COLUMNS_KEY) || '{}')
  } catch {
    return {}
  }
}

export function Board({ snapshot, onPreview, onOpen }) {
  const [query, setQuery] = useState('')
  const [widths, setWidths] = useState(loadWidths)

  const resize = (key, width) => {
    const next = { ...widths, [key]: width && Math.min(700, Math.max(150, width)) }
    writeStored(COLUMNS_KEY, JSON.stringify(next))
    setWidths(next)
  }

  return html`
    <div class="board-wrap">
      <input class="board-search" type="search" value=${query} placeholder="Search" onInput=${(event) => setQuery(event.target.value)} />
      <div class="board">
        ${boardCards(snapshot, query).map(
          (column) => html`
            <div key=${column.key} class="column" style=${widths[column.key] ? { flex: `0 0 ${widths[column.key]}px` } : null}>
              <div class="column-head" title=${column.help}>${column.label} <span>${column.cards.length}</span></div>
              <div class="column-cards">
                ${column.cards.map((item) => html`<${Card} key=${item.id} item=${item} onPreview=${onPreview} onOpen=${onOpen} />`)}
              </div>
              <div
                class="resize"
                title="Drag to resize. Double-click to reset."
                onDblClick=${() => resize(column.key, undefined)}
                onPointerDown=${(event) => dragWidth(event, event.currentTarget.parentElement.offsetWidth, (start, delta) => resize(column.key, start + delta))}
              ></div>
            </div>
          `
        )}
      </div>
    </div>
  `
}

const DOUBLE_CLICK_MS = 300

function Card({ item, onPreview, onOpen }) {
  const { board, wantsAttention } = item.detail
  const timer = useRef(null)
  useEffect(() => () => clearTimeout(timer.current), [])

  // The preview covers the card, so it waits until a second click can no longer come.
  const click = (event) => {
    clearTimeout(timer.current)
    if (event.detail > 1) return
    timer.current = setTimeout(() => onPreview(item.id), event.detail === 0 ? 0 : DOUBLE_CLICK_MS)
  }

  return html`
    <button
      class=${`card-tile${wantsAttention ? ' attention' : ''}${item.isDisabled ? ' dim' : ''}`}
      onClick=${click}
      onDblClick=${() => onOpen(item.id)}
    >
      <div class="tile-head"><span class="tile-title">${numbered(item)}</span><${StatusDot} agent=${item.agent} /></div>
      <div class="row-meta">${item.repo ? `${item.owner}/${item.repo}` : 'task'} · ${item.author ?? ''}</div>
      ${board.closingIssue != null && html`<div class="row-meta">closes #${board.closingIssue}</div>`}
      ${item.label && html`<div class="row-meta">🔖 ${item.label}</div>`}
      <div class="row-badges">
        ${board.badges.map((badge) => html`<span key=${badge.text} class=${`badge ${badge.tone}`} title=${badge.help}>${badge.text}</span>`)}
      </div>
      <div class="row-meta">${dateLabel(item.lastActivityAt)}</div>
    </button>
  `
}

function NextUpRow({ row, item, token, control, onJump, onError, onOutcome }) {
  const [running, setRunning] = useState(false)
  const [outcome, setOutcome] = useState(null)

  const run = async () => {
    setRunning(true)
    setOutcome(null)
    try {
      const result = await sendCommand(token, { type: 'runStep', id: row.id })
      const failed = result.status === 'rejected'
      const next = { failed, text: result.message || (failed ? 'The Mac refused that.' : 'Done.') }
      setOutcome(next)
      onOutcome?.(next)
      if (row.step === 'startFix' || row.step === 'startReview') {
        await runCommand(token, { type: 'setPane', id: row.id, pane: 'claude' }, { onError })
      }
      onJump(row.id)
    } catch (error) {
      setOutcome({ failed: true, text: String(error.message || error) })
    } finally {
      setRunning(false)
    }
  }

  return html`
    <div class="next-row">
      <div class="next-main" onClick=${() => onJump(row.id)}>
        <div class="next-title">${item ? numbered(item) : 'Ticket'}</div>
        <div class="row-meta">${row.reason}</div>
        ${outcome && html`<div class=${outcome.failed ? 'failed' : 'done'}>${outcome.text}</div>`}
      </div>
      <button disabled=${running || !control} title=${control ? '' : 'Remote control is off at the Mac'} onClick=${run}>
        ${running ? '…' : row.stepLabel}
      </button>
    </div>
  `
}

const PANEL_KEY = 'prpilot.coordinatorPanelWidth'

export function CoordinatorPanel({ snapshot, token, onClose, onJump, onError, onOutcome }) {
  const [width, setWidth] = useState(() => loadNumber(PANEL_KEY, 360))
  const [showLog, setShowLog] = useState(false)
  const { workspace } = snapshot
  const control = snapshot.access.allowControl
  const report = { onError }

  const resize = (start, delta) => {
    const next = Math.min(700, Math.max(280, start - delta))
    writeStored(PANEL_KEY, String(next))
    setWidth(next)
  }

  return html`
    <aside class="coordinator" style=${{ width: `${width}px` }}>
      <div class="coordinator-resize" onPointerDown=${(event) => dragWidth(event, width, resize)}></div>
      <header>
        <strong>Next up</strong>
        <label title="AUTO starts the next step for you. It never merges a PR and never posts a review or a comment.">
          AUTO
          <input type="checkbox" checked=${workspace.auto} disabled=${!control} onChange=${(event) => runCommand(token, { type: 'setAuto', enabled: event.target.checked }, report)} />
        </label>
        <button title="Close" onClick=${onClose}>✕</button>
      </header>
      <div class="next-up">
        ${workspace.nextUp.length === 0 && html`<p class="hint">Nothing needs you right now.</p>`}
        ${workspace.nextUp.map(
          (row) => html`<${NextUpRow} key=${row.id} row=${row} item=${findItem(snapshot, row.id)} token=${token} control=${control} onJump=${onJump} onError=${onError} onOutcome=${onOutcome} />`
        )}
      </div>
      <div class="auto-log">
        <button class="disclosure" onClick=${() => setShowLog(!showLog)}>${showLog ? '▾' : '▸'} AUTO log (${workspace.autoLog.length})</button>
        ${showLog &&
          html`<div>
            ${workspace.autoLog.length === 0 && html`<p class="hint">AUTO has done nothing yet.</p>`}
            ${[...workspace.autoLog].reverse().map(
              (entry, index) => html`<div key=${index} class="log-entry">
                <div>${entry.title} · ${entry.action}</div>
                <div class="row-meta">${new Date(entry.at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })} · ${entry.result}</div>
              </div>`
            )}
          </div>`}
      </div>
      <div class="coordinator-agent">
        <header>
          <strong>Coordinator</strong>
          ${workspace.coordinatorRunning &&
            html`<button onClick=${() => runCommand(token, { type: 'stopCoordinator' }, report)}>Stop</button>`}
        </header>
        ${workspace.coordinatorRunning && control
          ? html`<${AgentTerminal} key=${workspace.coordinatorGeneration} token=${token} id="coordinator" onError=${onError} />`
          : html`<div class="coordinator-start">
              ${workspace.coordinatorRunning
                ? html`<p class="hint">Running on the Mac. Turn on remote control there to see its terminal.</p>`
                : html`<button disabled=${!control} onClick=${() => runCommand(token, { type: 'startCoordinator' }, report)}>Ask the coordinator</button>`}
              <p class="hint">A read-only agent that knows every ticket. Ask it which PRs need a rebase or are ready to merge. It cannot merge, post or push.</p>
              ${workspace.coordinatorError && html`<p class="failed">${workspace.coordinatorError}</p>`}
            </div>`}
      </div>
    </aside>
  `
}

function TrailRow({ item, recent, agents, current, highlighted, onClick }) {
  return html`
    <button class=${`trail-row${highlighted ? ' highlighted' : ''}`} onClick=${onClick}>
      <span class="check">${current ? '✓' : ''}</span>
      <${StatusDot} agent=${item.agent} />
      <span class="trail-title">${item.number != null ? `#${item.number} ` : ''}${item.title}</span>
      <span class="trail-tab">${trailTabLabel(item, agents)}</span>
      <span class="trail-age">${ageLabel(recent.at)}</span>
    </button>
  `
}

function recentItems(snapshot) {
  const items = new Map(flatten(snapshot).map((item) => [item.id, item]))
  return snapshot.workspace.recents
    .filter((recent) => items.has(recent.id))
    .map((recent) => ({ recent, item: items.get(recent.id) }))
}

export function RecentList({ snapshot, openID, onJump }) {
  const entries = recentItems(snapshot)

  return html`
    <div class="recent-list">
      ${entries.length === 0 && html`<p class="hint">No recent tickets</p>`}
      ${entries.map(
        ({ recent, item }) => html`<${TrailRow} key=${item.id} item=${item} recent=${recent} agents=${snapshot.listing.agents} current=${item.id === openID} onClick=${() => onJump(item.id)} />`
      )}
    </div>
  `
}

/// Ctrl+Tab as on the Mac. Most browsers keep that chord for their own tabs, so Alt+`
/// does the same job everywhere.
export function SwitcherOverlay({ snapshot, onJump }) {
  const switcher = useRef(new TrailSwitcher())
  const held = useRef(null)
  const latest = useRef(null)
  const [, redraw] = useState(0)
  latest.current = { snapshot, onJump }

  useEffect(() => {
    const feed = (key) => {
      const trail = recentItems(latest.current.snapshot).map((entry) => entry.item.id)
      const chosen = switcher.current.handle(key, trail)
      redraw((n) => n + 1)
      if (chosen) latest.current.onJump(chosen)
    }
    const down = (event) => {
      const chord = (event.ctrlKey && event.key === 'Tab') || (event.altKey && event.code === 'Backquote')
      if (chord) {
        event.preventDefault()
        event.stopPropagation()
        held.current = event.ctrlKey && event.key === 'Tab' ? 'Control' : 'Alt'
        feed(event.shiftKey ? 'shiftTab' : 'tab')
      } else if (event.key === 'Escape' && switcher.current.isOpen) {
        event.preventDefault()
        feed('escape')
      }
    }
    const up = (event) => {
      if (event.key === held.current && switcher.current.isOpen) feed('controlReleased')
    }
    const blur = () => switcher.current.isOpen && feed('escape')

    window.addEventListener('keydown', down, true)
    window.addEventListener('keyup', up, true)
    window.addEventListener('blur', blur)
    return () => {
      window.removeEventListener('keydown', down, true)
      window.removeEventListener('keyup', up, true)
      window.removeEventListener('blur', blur)
    }
  }, [])

  const state = switcher.current
  if (!state.isOpen) return null

  const entries = new Map(recentItems(snapshot).map((entry) => [entry.item.id, entry]))

  return html`
    <div class="switcher">
      <div class="hint">Recent</div>
      ${state.ids.map((id, index) => {
        const entry = entries.get(id)
        return entry && html`<${TrailRow} key=${id} item=${entry.item} recent=${entry.recent} agents=${snapshot.listing.agents} current=${index === 0} highlighted=${index === state.highlight} />`
      })}
    </div>
  `
}
