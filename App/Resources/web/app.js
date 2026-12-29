import {
  html,
  render,
  useState,
  useEffect,
  useCallback,
  useMemo,
  useRef,
} from '/vendor/preact-htm.mjs'
import {
  SECTION_ORDER,
  SECTION_TITLES,
  flatten,
  findItem,
  visibleItems,
  sectionCounts,
  pillCounts,
  emptySelection,
  toggled,
  selectionIsEmpty,
} from '/listing.mjs'
import {
  detailOf,
  detailTabs,
  activeTab,
  addableAgents,
  needsSession,
  agentOptions,
  itemActions,
  rebaseActions,
  removesOpenItem,
} from '/detail.mjs'
import { readStored, writeStored } from '/storage.mjs'
import { sendCommand, runCommand, fetchTranscript, fetchThread } from '/api.js'
import { dateLabel } from '/trail.mjs'
import { AgentTerminal } from '/terminal.js'
import { Modal, AddPRSheet, AddIssueSheet, NewTaskSheet, ClonesSheet, pruneWorktrees } from '/dialogs.js'
import { SettingsSheet } from '/settings-view.js'
import { Board, CoordinatorPanel, RecentList, SwitcherOverlay, StatusDot } from '/panels.js'

const TOKEN_KEY = 'prpilot.token'

function loadToken() {
  try {
    const fromUrl = new URLSearchParams(location.search).get('token')
    if (fromUrl) {
      localStorage.setItem(TOKEN_KEY, fromUrl)
      history.replaceState(null, '', location.pathname)
      return fromUrl
    }
    return localStorage.getItem(TOKEN_KEY)
  } catch {
    // Private browsing can throw on any storage access. A pasted token still works
    // for the life of the tab.
    return new URLSearchParams(location.search).get('token')
  }
}

function saveToken(value) {
  try {
    localStorage.setItem(TOKEN_KEY, value)
  } catch {
    // Not fatal — the token stays in memory for this tab.
  }
}

/// Subscribes to the snapshot stream. EventSource reconnects on its own, and the first
/// event after a reconnect is a full snapshot, so there is nothing to reconcile.
function useSnapshot(token) {
  const [snapshot, setSnapshot] = useState(null)
  const [connected, setConnected] = useState(false)
  const [rejected, setRejected] = useState(false)

  useEffect(() => {
    if (!token) return

    // EventSource cannot set an Authorization header, so the token travels in the query
    // string for this one route. The server accepts it that way on /api/events only.
    const source = new EventSource(`/api/events?token=${encodeURIComponent(token)}`)

    source.onopen = () => {
      setConnected(true)
      setRejected(false)
    }
    source.onmessage = (event) => {
      setSnapshot(JSON.parse(event.data))
      setConnected(true)
      setRejected(false)
    }
    source.onerror = () => {
      setConnected(false)
      // A stream that never opened is almost always a bad token. One that opened and
      // dropped is a tunnel blip, and EventSource will retry by itself.
      setRejected((wasRejected) => wasRejected || source.readyState === EventSource.CLOSED)
    }

    return () => source.close()
  }, [token])

  return { snapshot, connected, rejected }
}

const PRIMARY_LABELS = {
  clearAgentLimit: 'Clear limit and resume',
  clearWaiting: 'Mark as answered',
  markAuthorUpdateSeen: 'Mark update seen',
}

const WIDE = window.matchMedia('(min-width: 900px)')

function useWide() {
  const [wide, setWide] = useState(WIDE.matches)
  useEffect(() => {
    const change = () => setWide(WIDE.matches)
    WIDE.addEventListener('change', change)
    return () => WIDE.removeEventListener('change', change)
  }, [])
  return wide
}

/// One real github.com window, reused. github.com refuses to be framed, so this stands in
/// for the Mac's web pane.
let companion = null

function showGitHub(url) {
  companion = window.open(url, 'prpilot-github', 'popup,width=1200,height=900')
}

function followGitHub(url) {
  if (companion && !companion.closed && url) companion.location.replace(url)
}

function clockTime(iso) {
  if (!iso) return ''
  const at = new Date(iso)
  return Number.isNaN(at.getTime())
    ? ''
    : at.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
}

/// The conversation for one item, read from the agent's transcript on disk.
///
/// Polls rather than streaming: the snapshot stream carries the queue, and a transcript is
/// far larger and only wanted while one item is open.
function Conversation({ item, token, onError }) {
  const [transcript, setTranscript] = useState(null)
  const [draft, setDraft] = useState('')
  const [sending, setSending] = useState(false)

  const load = useCallback(async () => {
    try {
      setTranscript(await fetchTranscript(token, item.id))
    } catch (error) {
      onError(String(error.message || error))
    }
  }, [token, item.id, onError])

  useEffect(() => {
    load()
    const timer = setInterval(load, 4000)
    return () => clearInterval(timer)
  }, [load])

  const send = async () => {
    const text = draft.trim()
    if (!text) return
    setSending(true)
    try {
      const result = await sendCommand(token, { type: 'sendPrompt', id: item.id, text })
      if (result.status === 'rejected') {
        onError(result.message || 'The Mac refused that.')
      } else {
        setDraft('')
        // The agent needs a moment to write its turn before it appears.
        setTimeout(load, 1200)
      }
    } catch (error) {
      onError(String(error.message || error))
    } finally {
      setSending(false)
    }
  }

  if (!transcript) {
    return html`<p class="conv-note">Loading the conversation…</p>`
  }

  if (!transcript.available) {
    return html`<p class="conv-note">${transcript.note || 'No conversation yet.'}</p>`
  }

  return html`
    <div class="conv">
      ${transcript.truncated &&
        html`<p class="conv-note">Showing the most recent turns. The rest is on the Mac.</p>`}
      ${transcript.turns.map(
        (turn, index) => html`
          <div key=${`${turn.at}-${index}`} class=${`turn ${turn.role}`}>
            <div class="turn-head">
              ${turn.role === 'user' ? 'You' : transcript.agent} · ${clockTime(turn.at)}
            </div>
            <div class="turn-text">${turn.text}</div>
          </div>
        `
      )}
      <div class="reply">
        <textarea
          rows="2"
          value=${draft}
          placeholder="Reply to ${transcript.agent}…"
          onInput=${(event) => setDraft(event.target.value)}
        ></textarea>
        <button disabled=${sending || draft.trim() === ''} onClick=${send}>
          ${sending ? '…' : 'Send'}
        </button>
      </div>
    </div>
  `
}

function stamp(iso) {
  if (!iso) return ''
  const at = new Date(iso)
  return Number.isNaN(at.getTime())
    ? ''
    : at.toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })
}

const VERDICT_TONES = { APPROVED: 'green', CHANGES_REQUESTED: 'red' }

/// The issue or PR text, fetched by the Mac. github.com refuses to be framed and the
/// phone holds no GitHub session, so the page cannot be embedded the way the Mac does.
/// Bodies are shown as plain text: the markup stays visible rather than being guessed at.
function GitHubThread({ item, token, onError }) {
  const [thread, setThread] = useState(null)

  const load = useCallback(async () => {
    try {
      setThread(await fetchThread(token, item.id))
    } catch (error) {
      onError(String(error.message || error))
    }
  }, [token, item.id, onError])

  useEffect(() => {
    load()
    const timer = setInterval(load, 30000)
    return () => clearInterval(timer)
  }, [load])

  if (!thread) return html`<p class="conv-note">Loading the GitHub page…</p>`
  if (!thread.available) return html`<p class="conv-note">${thread.note || 'No GitHub page.'}</p>`

  return html`
    <div class="thread">
      <div class="thread-head">
        <span class="badge grey">${thread.state.toLowerCase()}</span>
        ${thread.labels.map((name) => html`<span key=${name} class="badge blue">${name}</span>`)}
        <span class="thread-by">${thread.author} · ${stamp(thread.createdAt)}</span>
      </div>
      <div class="turn-text thread-body">
        ${thread.body.trim() === '' ? 'No description provided.' : thread.body}
      </div>
      ${thread.entries.map(
        (entry, index) => html`
          <div key=${`${entry.at}-${index}`} class="turn">
            <div class="turn-head">
              ${entry.author} · ${stamp(entry.at)}
              ${entry.verdict &&
                html` <span class=${`badge ${VERDICT_TONES[entry.verdict] || 'grey'}`}>
                  ${entry.verdict.replace('_', ' ').toLowerCase()}
                </span>`}
            </div>
            ${entry.body.trim() !== '' && html`<div class="turn-text">${entry.body}</div>`}
          </div>
        `
      )}
    </div>
  `
}

function elapsed(seconds) {
  if (seconds == null) return null
  if (seconds < 90) return `${seconds}s`
  const minutes = Math.round(seconds / 60)
  if (minutes < 90) return `${minutes}m`
  return `${Math.round(minutes / 60)}h`
}

const RESOURCE_GLYPHS = { worktree: '▤', session: '›_', web: '◎' }

function resourceHelp(option, item) {
  if (!item.resources.includes(option.key)) return `No ${option.label.toLowerCase()} for this item`
  if (option.key === 'session') return `${item.agent?.kind ?? 'Agent'} session is live`
  if (option.key === 'worktree' && item.detail?.worktreePath) return `Worktree: ${item.detail.worktreePath}`
  return option.help
}

/// One sidebar row, laid out as the Mac draws it: number and title, badges, label,
/// owner/repo and author, then resource icons with the age of the last activity.
function Row({ item, selected, resourceFilters, onOpen, onMenu }) {
  const timer = useRef(null)
  const fired = useRef(false)
  const dim = item.isDisabled

  const cancel = () => {
    clearTimeout(timer.current)
    timer.current = null
  }
  const press = () => {
    fired.current = false
    cancel()
    timer.current = setTimeout(() => {
      fired.current = true
      onMenu(item)
      setTimeout(() => {
        fired.current = false
      }, 800)
    }, 500)
  }
  const click = () => {
    if (fired.current) {
      fired.current = false
      return
    }
    onOpen(item.id)
  }
  const where = item.repo ? `${item.owner}/${item.repo}` : 'task'
  const meta = [where, item.author].filter(Boolean).join(' · ')

  return html`
    <button
      class=${`row${dim ? ' dim' : ''}${selected ? ' selected' : ''}${item.detail?.wantsAttention ? ' attention' : ''}`}
      onClick=${click}
      onTouchStart=${press}
      onTouchEnd=${cancel}
      onTouchMove=${cancel}
      onTouchCancel=${cancel}
      onContextMenu=${(event) => {
        event.preventDefault()
        onMenu(item)
      }}
    >
      <div class="row-main">
        <div class="row-title">${item.number != null ? `#${item.number} · ` : ''}${item.title}</div>
        ${item.attentionReason &&
          html`<div class="row-reason">${item.attentionReason}</div>`}
        ${item.badges.length > 0 &&
          html`
            <div class="row-badges">
              ${item.badges.map(
                (badge) => html`
                  <span key=${badge.text} class=${`badge ${badge.tone}`} title=${badge.help}>
                    ${badge.text}
                  </span>
                `
              )}
            </div>
          `}
        ${item.label && html`<div class="row-label">🔖 ${item.label}</div>`}
        <div class="row-meta">${meta}</div>
        <div class="row-foot">
          ${resourceFilters.map(
            (option) => html`
              <span
                key=${option.key}
                class=${item.resources.includes(option.key) ? 'res on' : 'res'}
                title=${resourceHelp(option, item)}
              >${RESOURCE_GLYPHS[option.key] || '•'}</span>
            `
          )}
          <span class="row-age" title=${item.lastActivityAt ? `Last activity: ${new Date(item.lastActivityAt).toLocaleString()}` : ''}>${dateLabel(item.lastActivityAt)}</span>
        </div>
      </div>
      <${StatusDot} agent=${item.agent} />
    </button>
  `
}

function FilterBar({ query, onQuery, sort, sorts, onSort }) {
  return html`
    <div class="filterbar">
      <div class="search">
        <input
          type="search"
          value=${query}
          placeholder="Search"
          autocapitalize="off"
          autocorrect="off"
          spellcheck="false"
          onInput=${(event) => onQuery(event.target.value)}
        />
        ${query &&
          html`<button class="clear" onClick=${() => onQuery('')} aria-label="Clear search">✕</button>`}
      </div>
      ${sorts &&
        html`<select class="sort" value=${sort} onChange=${(event) => onSort(event.target.value)}>
          ${sorts.map(
            (option) => html`<option key=${option.key} value=${option.key}>${option.label}</option>`
          )}
        </select>`}
    </div>
  `
}

function Pill({ label, count, on, help, onToggle }) {
  return html`
    <button class=${on ? 'pill on' : 'pill'} title=${help} aria-pressed=${on} onClick=${onToggle}>
      ${label} <span class="pill-count">${count}</span>
    </button>
  `
}

/// The Mac's filter bar: signal pills, resource pills and Hide parked. One scrolling
/// strip, because thirteen pills do not fit a phone width.
function Pills({ listing, counts, selection, onSelection }) {
  return html`
    <div class="pills">
      ${listing.signalFilters.map(
        (option) => html`
          <${Pill}
            key=${option.key}
            label=${option.label}
            help=${option.help}
            count=${counts.signals[option.key] ?? 0}
            on=${selection.signals.has(option.key)}
            onToggle=${() =>
              onSelection({ ...selection, signals: toggled(selection.signals, option.key) })}
          />
        `
      )}
      ${listing.resourceFilters.map(
        (option) => html`
          <${Pill}
            key=${option.key}
            label=${option.label}
            help=${option.help}
            count=${counts.resources[option.key] ?? 0}
            on=${selection.resources.has(option.key)}
            onToggle=${() =>
              onSelection({ ...selection, resources: toggled(selection.resources, option.key) })}
          />
        `
      )}
      <${Pill}
        label="Hide parked"
        help="Hide PRs you approved that are now waiting on somebody else. One comes back as soon as the author pushes, replies, or asks you for another review."
        count=${counts.parked}
        on=${selection.hideParked}
        onToggle=${() => onSelection({ ...selection, hideParked: !selection.hideParked })}
      />
      ${!selectionIsEmpty(selection) &&
        html`<button class="pill clear-pills" onClick=${() => onSelection(emptySelection())}>
          Clear
        </button>`}
    </div>
  `
}

const COLLAPSED_KEY = 'prpilot.collapsed'

function loadCollapsed() {
  try {
    return new Set(JSON.parse(localStorage.getItem(COLLAPSED_KEY) || '[]'))
  } catch {
    return new Set()
  }
}

function saveCollapsed(set) {
  try {
    localStorage.setItem(COLLAPSED_KEY, JSON.stringify([...set]))
  } catch {
    // Not fatal — the sections stay as the viewer left them for this tab.
  }
}

/// The Mac sidebar: all three sections in one scrolling list, each with a collapsible
/// heading and a count. Search and pills narrow every section, as on the Mac.
function Sidebar({ snapshot, query, selection, sort, counts, openID, onOpen, onMenu, onCollapse }) {
  const [local, setLocal] = useState(loadCollapsed)
  // The Mac layout shares the Mac's collapsed sections. The phone keeps its own.
  const collapsed = onCollapse ? new Set(snapshot.workspace.collapsed) : local
  const narrowed = query.trim() !== '' || !selectionIsEmpty(selection)
  const total = SECTION_ORDER.reduce((sum, kind) => sum + counts[kind], 0)

  const toggleSection = (kind) => {
    if (onCollapse) return onCollapse(kind, !collapsed.has(kind))
    const next = toggled(local, kind)
    saveCollapsed(next)
    setLocal(next)
  }

  return html`
    <div class="list">
      ${snapshot.warnings.length > 0 &&
        html`<div class="warnings">${snapshot.warnings.join(' · ')}</div>`}
      ${narrowed && total === 0 && html`<p class="empty">Nothing here matches.</p>`}
      ${SECTION_ORDER.map((kind) => {
        const items = visibleItems(snapshot, kind, query, selection, sort)
        const open = !collapsed.has(kind)
        return html`
          <section key=${kind} class=${`section ${kind}`}>
            <button
              class="section-head"
              aria-expanded=${open}
              onClick=${() => toggleSection(kind)}
            >
              <span class="chevron">${open ? '▾' : '▸'}</span>
              <span class="section-title">${SECTION_TITLES[kind]}</span>
              <span class="section-count">${counts[kind]}</span>
            </button>
            ${open &&
              (items.length === 0
                ? html`<p class="section-empty">Nothing here yet</p>`
                : items.map(
                    (item) => html`
                      <${Row}
                        key=${item.id}
                        item=${item}
                        selected=${item.id === openID}
                        resourceFilters=${snapshot.listing.resourceFilters}
                        onOpen=${onOpen}
                        onMenu=${onMenu}
                      />
                    `
                  ))}
          </section>
        `
      })}
    </div>
  `
}

function TokenPrompt({ onToken, failed }) {
  const [value, setValue] = useState('')

  return html`
    <div class="prompt">
      <h1>PR Pilot</h1>
      <p>
        Paste the pairing token from Settings → Remote on the Mac, or scan its QR code.
      </p>
      ${failed && html`<p class="failed">That token was refused. Check it and try again.</p>`}
      <input
        value=${value}
        onInput=${(event) => setValue(event.target.value)}
        placeholder="token"
        autocapitalize="off"
        autocorrect="off"
        spellcheck="false"
      />
      <button onClick=${() => value.trim() && onToken(value.trim())}>Connect</button>
    </div>
  `
}

async function runEntry(entry, { token, onError, onNotice }) {
  if (entry.choices) return { choices: entry.choices }

  if (entry.action) {
    entry.action()
    return {}
  }

  if (entry.copy) {
    try {
      await navigator.clipboard.writeText(entry.copy)
      onNotice('Copied.')
    } catch {
      onError('Copy failed. The browser blocked the clipboard.')
    }
    return {}
  }

  if (entry.confirm && !window.confirm(entry.confirm)) return {}

  let command = entry.command
  if (entry.prompt) {
    const text = window.prompt('Label', entry.prompt.label)
    if (text === null) return {}
    command = { ...entry.prompt, label: text.trim() === '' ? null : text.trim() }
  }

  try {
    const result = await sendCommand(token, command)
    if (result.status === 'rejected') {
      onError(result.message || 'The Mac refused that command.')
    } else if (result.message) {
      onNotice(result.message)
    }
  } catch (error) {
    onError(String(error.message || error))
  }
  return {}
}

function ActionMenu({ title, entries, onPick, onClose }) {
  const openedAt = useRef(Date.now())
  const closeFromBackdrop = () => {
    if (Date.now() - openedAt.current > 400) onClose()
  }

  return html`
    <div class="menu-backdrop" onClick=${closeFromBackdrop}>
      <div class="menu" onClick=${(event) => event.stopPropagation()}>
        <div class="menu-title">${title}</div>
        ${entries.map(
          (entry) => html`
            <button
              key=${entry.key || entry.label}
              class=${entry.danger ? 'danger' : ''}
              onClick=${() => onPick(entry)}
            >
              ${entry.checked ? '✓ ' : ''}${entry.label}
            </button>
          `
        )}
        <button class="menu-cancel" onClick=${onClose}>Cancel</button>
      </div>
    </div>
  `
}

function MenuHost({ menu, onMenu, token, onError, onNotice }) {
  if (!menu) return null

  const pick = async (entry) => {
    const outcome = await runEntry(entry, { token, onError, onNotice })
    if (outcome.choices) {
      onMenu({ title: entry.label, entries: outcome.choices })
    } else {
      onMenu(null)
      if (entry.after) entry.after()
    }
  }

  return html`
    <${ActionMenu}
      title=${menu.title}
      entries=${menu.entries}
      onPick=${pick}
      onClose=${() => onMenu(null)}
    />
  `
}

function RebaseBanner({ rebase, actions, onAction }) {
  if (!rebase) return null

  const count = rebase.files.length
  const conflicted = rebase.state === 'conflicted'

  return html`
    <div class=${conflicted ? 'banner warn' : 'banner error'}>
      ${conflicted
        ? `Rebase paused — ${count} conflict${count === 1 ? '' : 's'}.`
        : `Rebase failed: ${rebase.message}.`}
      ${actions.length === 0 && ' Remote control is off, so finish it on the Mac.'}
      <div class="banner-buttons">
        ${actions.map((action) => html`<button key=${action.key} onClick=${() => onAction(action)}>${action.label}</button>`)}
      </div>
    </div>
  `
}

function Question({ item, question, token, report }) {
  const [selected, setSelected] = useState([])

  const answer = (choices) =>
    runCommand(token, { type: 'answerQuestion', id: item.id, question: question.question, choices }, report)
  const pick = (label) => {
    if (!question.multiSelect) return answer([label])
    setSelected((current) =>
      current.includes(label) ? current.filter((l) => l !== label) : [...current, label]
    )
  }

  return html`
    <div class="question">
      <div class="question-head">
        <div>
          <div class="row-meta">The agent asked this before it stopped</div>
          <strong>${question.question}</strong>
        </div>
        <button
          title="Hide these options and answer in the terminal instead"
          onClick=${() => runCommand(token, { type: 'dismissQuestion', id: item.id, question: question.question }, report)}
        >Dismiss</button>
      </div>
      <div class="options">
        ${question.options.map(
          (option) => html`<button key=${option.label} title=${option.detail} class=${selected.includes(option.label) ? 'on' : ''} onClick=${() => pick(option.label)}>${option.label}</button>`
        )}
      </div>
      ${question.multiSelect &&
        html`<button disabled=${selected.length === 0} onClick=${() => answer(selected)}>Send answer</button>`}
    </div>
  `
}

function PrepLog({ entries }) {
  if (entries.length === 0) return null
  return html`<div class="prep-log">
    ${entries.map((entry, index) => html`<div key=${index}>${clockTime(entry.at)}  ${entry.message}</div>`)}
  </div>`
}

/// The agent tab, state for state as ClaudePaneView draws it.
function AgentPane({ item, snapshot, token, onError, report, busy, run }) {
  const detail = detailOf(item)
  const [asText, setAsText] = useState(false)
  const control = snapshot.access.allowControl
  const start = () => run({ type: 'startSession', id: item.id, forceFresh: false }, 'start')
  const retry = html`<button class="start" disabled=${busy !== null} onClick=${start}>Retry</button>`

  if (item.isDisabled) return html`<p class="conv-note">This item is disabled.</p>`

  if (detail.paneState === 'preparing') {
    return html`
      <p class="conv-note">${detail.prepLog.at(-1)?.message || 'Preparing…'}</p>
      <${PrepLog} entries=${detail.prepLog} />
    `
  }
  if (detail.paneState === 'failed') {
    return html`
      <div class="banner error">Couldn't prepare the worktree: ${detail.paneMessage}</div>
      <${PrepLog} entries=${detail.prepLog} />
      ${retry}
    `
  }
  if (detail.paneState === 'unavailable') {
    return html`<div class="banner error">claude not found: ${detail.paneMessage}</div>${retry}`
  }
  if (detail.paneState !== 'live') {
    return html`
      <p class="conv-note">No session yet.</p>
      <button class="start" disabled=${busy !== null} onClick=${start}>
        ${busy === 'start' ? 'Working…' : 'Start'}
      </button>
    `
  }

  const exited = item.agent?.status === 'finished' || item.agent?.status === 'failed'

  return html`
    ${detail.autoLimits && html`<div class="auto-limits">🔒 AUTO limits</div>`}
    ${detail.questions.map(
      (question) => html`<${Question} key=${question.question} item=${item} question=${question} token=${token} report=${report} />`
    )}
    ${exited &&
      html`<div class="banner">
        ${item.agent.kind} exited
        <button onClick=${() => run({ type: 'restartSession', id: item.id }, 'restart')}>Restart</button>
      </div>`}
    ${control &&
      html`<div class="segments view-switch">
        <button class=${asText ? '' : 'on'} onClick=${() => setAsText(false)}>Terminal</button>
        <button class=${asText ? 'on' : ''} onClick=${() => setAsText(true)}>Conversation</button>
      </div>`}
    ${control && !asText
      ? html`<${AgentTerminal} key=${`${item.id}-${detail.agentKey}-${detail.terminalGeneration}`} token=${token} id=${item.id} onError=${onError} />`
      : html`<${Conversation} item=${item} token=${token} onError=${onError} />`}
  `
}

function Detail({ item, snapshot, token, wide, onBack, onError, onNotice }) {
  const [busy, setBusy] = useState(null)
  const [chosen, setChosen] = useState(null)
  const [menu, setMenu] = useState(null)
  const started = useRef(null)

  const detail = detailOf(item)
  const pane = activeTab(item, chosen)
  const agentName = (key) => snapshot.listing.agents.find((agent) => agent.key === key)?.label
  const agentLabel = agentName(detail.agentKey) || item.agent?.kind || 'Agent'
  const onAgentTab = pane !== 'github'
  const switching = onAgentTab && pane !== detail.agentKey

  const run = async (command, key) => {
    setBusy(key)
    try {
      const result = await sendCommand(token, command)
      if (result.status === 'rejected') {
        onError(result.message || 'The Mac refused that command.')
      } else if (result.message) {
        onNotice(result.message)
      }
    } catch (error) {
      onError(String(error.message || error))
    } finally {
      setBusy(null)
    }
  }

  // Only one agent runs an item at a time, so another agent's tab switches the live
  // session to it. Each agent keeps its own conversation to come back to.
  const chooseTab = (key) => {
    setChosen(key)
    if (key === 'github' && wide && item.url) showGitHub(item.url)
    if (key !== 'github' && key !== detail.agentKey) {
      run({ type: 'setAgent', id: item.id, agent: key }, 'switch')
    }
    sendCommand(token, {
      type: 'setPane',
      id: item.id,
      pane: key === 'github' ? 'github' : 'claude',
    }).catch((error) => onError(String(error.message || error)))
  }

  const addMenu = () => {
    const confirm = item.agent?.status === 'working'
      ? 'The agent is working. Switching ends its live session.'
      : null
    setMenu({
      title: 'Add review',
      entries: addableAgents(snapshot, item).map((option) => ({
        ...option,
        confirm,
        after: () => setChosen(option.key),
      })),
    })
  }

  // ⌘1 is the agent and ⌘2 is GitHub, as on the Mac. A browser tab keeps those chords
  // for its own tabs; the installed app window passes them through.
  useEffect(() => {
    const down = (event) => {
      if (!event.metaKey && !event.ctrlKey) return
      if (event.key !== '1' && event.key !== '2') return
      if (event.key === '1' && item.isDisabled) return
      event.preventDefault()
      chooseTab(event.key === '1' ? detail.agentKey : 'github')
    }
    window.addEventListener('keydown', down)
    return () => window.removeEventListener('keydown', down)
  })

  const report = { onError, onNotice }
  const onRebase = (action) => {
    if (action.key === 'resolve') return chooseTab(detail.agentKey)
    runCommand(token, action.command, report)
  }

  useEffect(() => {
    if (!onAgentTab || switching || !needsSession(item)) return
    if (started.current === item.id) return
    started.current = item.id
    sendCommand(token, { type: 'startSession', id: item.id, forceFresh: false }).catch((error) =>
      onError(String(error.message || error))
    )
  }, [pane, item.id, detail.paneState, item.isDisabled, detail.agentKey])

  const primaryCommand = item.primaryCommand
  const primaryLabel = primaryCommand ? PRIMARY_LABELS[primaryCommand.type] || 'Run' : null

  const stats = [elapsed(item.agent?.elapsedSeconds), item.agent?.usedPercent != null ? `${item.agent.usedPercent}%` : null]
    .filter(Boolean)
    .join(' · ')

  const tabLabel = (key) => (key === 'github' ? 'GitHub' : `${agentName(key) || key} Review`)
  const canAdd = addableAgents(snapshot, item).length > 0

  return html`
    <div class="detail-bar">
      <button class="back" onClick=${onBack}>‹ Back</button>
      <span class="detail-bar-title">${item.repo ? `${item.repo} #${item.number}` : 'task'}</span>
      <button
        class="more"
        aria-label="More actions"
        onClick=${() => setMenu({ title: 'Actions', entries: itemActions(snapshot, item) })}
      >•••</button>
    </div>
    <div class="detail">
      <h1 class="detail-title">${item.title}</h1>
      <div class="detail-meta">
        ${[item.repo ? `${item.repo} #${item.number}` : 'task', item.author, item.headBranch]
          .filter(Boolean)
          .join(' · ')}
      </div>

      ${item.attentionReason &&
        html`<div class="banner">${item.attentionReason}</div>`}

      <${RebaseBanner} rebase=${detail.rebase} actions=${rebaseActions(snapshot, item)} onAction=${onRebase} />

      <div class="segments" role="tablist">
        ${detailTabs(item).map(
          (key) => html`
            <button
              key=${key}
              role="tab"
              aria-selected=${pane === key}
              class=${pane === key ? 'on' : ''}
              onClick=${() => chooseTab(key)}
            >
              ${tabLabel(key)}
            </button>
          `
        )}
        ${canAdd &&
          html`<button class="add-tab" aria-label="Add review" onClick=${addMenu}>+</button>`}
      </div>

      ${onAgentTab && !switching && detail.runLabel && html`<div class="run-label">${detail.runLabel}</div>`}

      ${pane === 'github' &&
        html`
          ${item.agent &&
            html`
              <div class="card">
                <div class="card-head">
                  <span class="agent-kind">${item.agent.kind} · ${item.agent.status}</span>
                  ${stats && html`<span class="agent-stat">${stats}</span>`}
                </div>
                ${item.agent.verdict && html`<p class="verdict">${item.agent.verdict}</p>`}
              </div>
            `}

          ${item.badges.length > 0 &&
            html`
              <div class="label">State</div>
              <div class="badges">
                ${item.badges.map(
                  (badge) => html`
                    <span key=${badge.text} class=${`badge ${badge.tone}`}>${badge.text}</span>
                  `
                )}
              </div>
              <div class="badge-help">
                ${item.badges.map((badge) => html`<div key=${badge.text}>${badge.text} — ${badge.help}</div>`)}
              </div>
            `}

          <div class="label">Branch</div>
          <div class="facts">
            base ${item.baseBranch} · ↑${item.ahead} ↓${item.behind}
            ${item.localChanges > 0 ? ` · ${item.localChanges} local` : ''}
            ${item.issueStatus ? ` · ${item.issueStatus}` : ''}
          </div>

          ${item.url &&
            (wide
              ? html`<button class="external" onClick=${() => showGitHub(item.url)}>Open GitHub window ↗</button>`
              : html`<a class="external" href=${item.url} target="_blank" rel="noreferrer">Open on GitHub ↗</a>`)}

          <div class="label">Discussion</div>
          <${GitHubThread} item=${item} token=${token} onError=${onError} />
        `}

      ${onAgentTab &&
        html`
          <div class="agent-head">
            <span class="agent-kind">${agentLabel}${item.agent ? ` · ${item.agent.status}` : ''}</span>
            <button
              class="agent-menu"
              onClick=${() => setMenu({ title: 'Agent', entries: agentOptions(snapshot, item) })}
            >
              Agent ▾
            </button>
          </div>

          ${switching && html`<p class="conv-note">Switching to ${agentName(pane) || pane}…</p>`}
          ${!switching &&
            html`<${AgentPane}
              item=${item}
              snapshot=${snapshot}
              token=${token}
              onError=${onError}
              report=${report}
              busy=${busy}
              run=${run}
            />`}
        `}

      ${primaryCommand &&
        html`
          <div class="sheet-spacer"></div>
          <div class="sheet">
            <button
              class="primary"
              disabled=${busy !== null}
              onClick=${() => run(primaryCommand, 'primary')}
            >
              ${busy === 'primary' ? 'Working…' : primaryLabel}
            </button>
          </div>
        `}

      <${MenuHost}
        menu=${menu}
        onMenu=${setMenu}
        token=${token}
        onError=${onError}
        onNotice=${onNotice}
      />
    </div>
  `
}

const VIEW_KEY = 'prpilot.viewMode'

/// The toolbar of the Mac window. The phone gets the same buttons under its header.
function Toolbar({ snapshot, view, onView, sort, onSort, openID, onJump, coordinatorOpen, onCoordinator, onRefresh, onMenu, onSheet, onPrune }) {
  const [recent, setRecent] = useState(false)
  const { nextUp, auto } = snapshot.workspace
  const control = snapshot.access.allowControl
  const count = nextUp.length

  const addMenu = () => onMenu({
    title: 'Add',
    entries: [
      { label: 'New Task…', action: () => onSheet('task') },
      { label: 'Add PR by URL…', action: () => onSheet('pr') },
      { label: 'Add Issue by URL…', action: () => onSheet('issue') },
    ],
  })
  const repoMenu = () => onMenu({
    title: 'Repositories',
    entries: [
      { label: 'Manage Local Clones…', action: () => onSheet('clones') },
      { label: 'Prune Orphaned Worktrees…', action: onPrune },
    ],
  })

  return html`
    <nav class="toolbar">
      <div class="segments" title="Switch between the list and the kanban board">
        <button class=${view === 'list' ? 'on' : ''} onClick=${() => onView('list')}>List</button>
        <button class=${view === 'board' ? 'on' : ''} onClick=${() => onView('board')}>Board</button>
      </div>
      <div class="popover-anchor">
        <button title="Tickets you opened, newest first" onClick=${() => setRecent(!recent)}>↺ Recent</button>
        ${recent &&
          html`<div class="popover-backdrop" onClick=${() => setRecent(false)}></div>
            <div class="popover">
              <${RecentList} snapshot=${snapshot} openID=${openID} onJump=${(id) => { setRecent(false); onJump(id) }} />
            </div>`}
      </div>
      <button
        class=${`coordinator-pill${count > 0 ? ' busy' : ''}${coordinatorOpen ? ' on' : ''}`}
        title=${count === 0 ? 'Nothing needs you' : `${count} ${count === 1 ? 'ticket needs' : 'tickets need'} you · show Next up`}
        onClick=${onCoordinator}
      >☰ ${count}${auto && html`<span class="auto">AUTO</span>`}</button>
      ${onSort &&
        html`<select class="sort" value=${sort} title="Sort items within each section" onChange=${(event) => onSort(event.target.value)}>
          ${snapshot.listing.sorts.map((option) => html`<option key=${option.key} value=${option.key}>${option.label}</option>`)}
        </select>`}
      <button title="Run discovery again and refresh every open item (⇧⌘R)" onClick=${onRefresh}>⟳ Refresh All</button>
      <button onClick=${addMenu}>+ Add</button>
      <button disabled=${!control} title=${control ? '' : 'Remote control is off at the Mac'} onClick=${repoMenu}>Repositories</button>
      <button title="Settings" onClick=${() => onSheet('settings')}>⚙ Settings</button>
    </nav>
  `
}

function App() {
  const [token, setToken] = useState(loadToken)
  const wide = useWide()
  const [view, setViewState] = useState(() => readStored(VIEW_KEY) || 'list')
  const [coordinatorOpen, setCoordinatorOpen] = useState(false)
  const [previewID, setPreviewID] = useState(null)
  const [sheet, setSheet] = useState(null)
  const [openID, setOpenID] = useState(null)
  const [error, setError] = useState(null)
  const [notice, setNotice] = useState(null)
  const [menu, setMenu] = useState(null)
  const [query, setQuery] = useState('')
  // Sort and Hide parked start from the Mac's settings, then belong to the phone. A tap
  // here never rearranges the Mac sidebar.
  const [sort, setSort] = useState(null)
  const [selection, setSelection] = useState(null)
  const { snapshot, connected, rejected } = useSnapshot(token)

  useEffect(() => {
    if (!snapshot) return
    if (sort === null) setSort(snapshot.listing.sort)
    if (selection === null) setSelection(emptySelection(snapshot.listing.hideParked))
  }, [snapshot, sort, selection])

  const pair = useCallback((value) => {
    saveToken(value)
    setToken(value)
  }, [])

  const open = useMemo(
    () => (snapshot && openID ? findItem(snapshot, openID) : null),
    [snapshot, openID]
  )

  // An item can vanish while its detail screen is open — removed here, or removed at the
  // Mac. Fall back to the list rather than rendering nothing.
  useEffect(() => {
    if (openID && snapshot && !open) setOpenID(null)
  }, [openID, snapshot, open])

  const report = { onError: setError, onNotice: setNotice }
  const send = (command) => runCommand(token, command, report)

  const setView = (next) => {
    writeStored(VIEW_KEY, next)
    setViewState(next)
  }

  // Selecting an item does what it does on the Mac: it joins the recent trail, clears its
  // unseen state and moves the GitHub window.
  const visit = (id) => {
    send({ type: 'markOpened', id })
    if (wide) followGitHub(findItem(snapshot, id)?.url)
  }
  const select = (id) => {
    setOpenID(id)
    visit(id)
  }
  const jump = (id) => {
    setPreviewID(null)
    // On a phone the panel covers the whole window, the opened item included.
    if (!wide) setCoordinatorOpen(false)
    setView('list')
    select(id)
  }

  const appearance = snapshot?.workspace.appearance
  useEffect(() => {
    if (appearance) document.documentElement.dataset.theme = appearance
  }, [appearance])

  useEffect(() => {
    const down = (event) => {
      const chord = (event.metaKey || event.ctrlKey) && event.shiftKey
      if (chord && event.key.toLowerCase() === 'r') {
        event.preventDefault()
        send({ type: 'refreshAll' })
        return
      }
      if (chord && event.key.toLowerCase() === 'l') {
        event.preventDefault()
        setSheet('clones')
        return
      }
      const typing = Boolean(event.target.closest?.('input, textarea, select, .terminal'))
      if (!removesOpenItem(event.key, { wide, view, open, previewID, sheet, menu, typing })) return
      const remove = itemActions(snapshot, open).find((entry) => entry.key === 'remove')
      runEntry(remove, { token, ...report })
    }
    window.addEventListener('keydown', down)
    return () => window.removeEventListener('keydown', down)
  })

  if (!token) {
    return html`<${TokenPrompt} onToken=${pair} failed=${false} />`
  }

  if (rejected && !snapshot) {
    return html`<${TokenPrompt} onToken=${pair} failed=${true} />`
  }

  if (!snapshot || sort === null || selection === null) {
    return html`<div class="prompt"><p>Connecting…</p></div>`
  }

  // The Mac layout shares the Mac's sort and Hide parked. The phone keeps its own.
  const activeSort = wide ? snapshot.listing.sort : sort
  const activeSelection = wide ? { ...selection, hideParked: snapshot.listing.hideParked } : selection
  const changeSelection = (next) => {
    if (wide && next.hideParked !== activeSelection.hideParked) {
      send({ type: 'setHideParked', enabled: next.hideParked })
    }
    setSelection(next)
  }
  const counts = sectionCounts(snapshot, query, activeSelection)
  const preview = previewID ? findItem(snapshot, previewID) : null
  const closeSheet = () => setSheet(null)
  const itemMenu = (item) => setMenu({ title: item.title, entries: itemActions(snapshot, item) })
  const detail = (item, onBack) => html`
    <${Detail}
      key=${item.id}
      wide=${wide}
      onBack=${onBack}
      item=${item}
      snapshot=${snapshot}
      token=${token}
      onError=${setError}
      onNotice=${setNotice}
    />
  `

  return html`
    <div class=${open && view === 'list' ? 'app has-open' : 'app'}>
      <div class="chrome">
        ${!connected && html`<div class="offline">Reconnecting…</div>`}
        ${error && html`<div class="error" onClick=${() => setError(null)}>${error}</div>`}
        ${notice && html`<div class="notice" onClick=${() => setNotice(null)}>${notice}</div>`}
      </div>
      <${Toolbar}
        snapshot=${snapshot}
        view=${view}
        onView=${setView}
        sort=${activeSort}
        onSort=${wide && view === 'list' ? (next) => send({ type: 'setSort', sort: next }) : null}
        openID=${openID}
        onJump=${jump}
        coordinatorOpen=${coordinatorOpen}
        onCoordinator=${() => setCoordinatorOpen(!coordinatorOpen)}
        onRefresh=${() => send({ type: 'refreshAll' })}
        onMenu=${setMenu}
        onSheet=${setSheet}
        onPrune=${() => pruneWorktrees(token, report)}
      />
      <div class="workspace">
      ${view === 'board'
        ? html`<${Board} snapshot=${snapshot} onPreview=${(id) => { setPreviewID(id); visit(id) }} onOpen=${jump} />`
        : html`<div class="layout">
        <aside class="sidebar">
          <div class="side-chrome">
            <header class="bar">
              <span class="brand">PR Pilot</span>
              <span class="count">${flatten(snapshot).length} items</span>
              <!-- Installed to the home screen there is no browser chrome, so no way to
                   reload and pick up a new client. This is it. -->
              <button
                class="reload"
                aria-label="Reload the app"
                onClick=${() => location.reload()}
              >⟳</button>
            </header>
            <${FilterBar}
              query=${query}
              onQuery=${setQuery}
              sort=${sort}
              sorts=${wide ? null : snapshot.listing.sorts}
              onSort=${setSort}
            />
            <${Pills}
              listing=${snapshot.listing}
              counts=${pillCounts(snapshot)}
              selection=${activeSelection}
              onSelection=${changeSelection}
            />
          </div>
          <${Sidebar}
            snapshot=${snapshot}
            query=${query}
            selection=${activeSelection}
            sort=${activeSort}
            counts=${counts}
            openID=${openID}
            onOpen=${select}
            onMenu=${itemMenu}
            onCollapse=${wide ? (section, enabled) => send({ type: 'setSectionCollapsed', section, enabled }) : null}
          />
        </aside>
        <main class="main">
          ${open ? detail(open, () => setOpenID(null)) : html`<p class="main-empty">Select a review</p>`}
        </main>
      </div>`}
      ${coordinatorOpen &&
        html`<${CoordinatorPanel}
          snapshot=${snapshot}
          token=${token}
          onClose=${() => setCoordinatorOpen(false)}
          onJump=${jump}
          onError=${setError}
          onOutcome=${wide ? null : ({ failed, text }) => (failed ? setError(text) : setNotice(text))}
        />`}
      </div>
      ${preview &&
        html`<${Modal} title=${preview.title} wide onClose=${() => setPreviewID(null)}>
          <div class="preview">${detail(preview, () => setPreviewID(null))}</div>
          <div class="modal-buttons">
            <button onClick=${() => jump(preview.id)}>Show in List</button>
            <button onClick=${() => setPreviewID(null)}>Close</button>
          </div>
        <//>`}
      ${sheet === 'pr' && html`<${AddPRSheet} token=${token} onClose=${closeSheet} />`}
      ${sheet === 'issue' && html`<${AddIssueSheet} token=${token} onClose=${closeSheet} />`}
      ${sheet === 'task' && html`<${NewTaskSheet} repos=${snapshot.workspace.repos} token=${token} onClose=${closeSheet} />`}
      ${sheet === 'clones' && html`<${ClonesSheet} repos=${snapshot.workspace.repos} token=${token} onClose=${closeSheet} />`}
      ${sheet === 'settings' &&
        html`<${SettingsSheet} token=${token} access=${snapshot.access} warnings=${snapshot.warnings} onClose=${closeSheet} />`}
      <${SwitcherOverlay} snapshot=${snapshot} onJump=${jump} />
      <${MenuHost}
        menu=${menu}
        onMenu=${setMenu}
        token=${token}
        onError=${setError}
        onNotice=${setNotice}
      />
    </div>
  `
}

render(html`<${App} />`, document.getElementById('root'))
