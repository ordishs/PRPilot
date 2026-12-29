const EMPTY = {
  pane: 'github',
  paneState: 'idle',
  paneMessage: null,
  runLabel: null,
  rebase: null,
  agentChoice: null,
  agentKey: 'claudeCode',
  agentTabs: [],
  canHandOver: false,
  sessionID: null,
  canClearAgentBadge: false,
  canClearAuthorBadge: false,
  canClearLimit: false,
}

export function detailOf(item) {
  return { ...EMPTY, ...(item.detail || {}) }
}

/// GitHub first, then one tab per agent that holds a session. A disabled item has no
/// agent to show.
export function detailTabs(item) {
  if (item.isDisabled) return ['github']
  return ['github', ...detailOf(item).agentTabs]
}

/// The tab to show: the one just chosen if it still exists, else the Mac's remembered
/// pane. The agent the Mac is running counts as present even before its session is
/// written down, so a tab just added from "+" does not flicker back to GitHub.
export function activeTab(item, chosen) {
  if (item.isDisabled) return 'github'
  const detail = detailOf(item)
  if (chosen === 'github') return 'github'
  if (chosen && (detail.agentTabs.includes(chosen) || chosen === detail.agentKey)) return chosen
  return detail.pane === 'claude' ? detail.agentKey : 'github'
}

/// Agents the "+" menu offers: every configured agent without a tab, each starting a
/// session through `setAgent`, which resumes the agent's own session when it has one.
export function addableAgents(snapshot, item) {
  if (item.isDisabled) return []
  const { agentTabs } = detailOf(item)
  return snapshot.listing.agents
    .filter((agent) => !agentTabs.includes(agent.key))
    .map((agent) => ({
      key: agent.key,
      label: agent.label,
      command: { type: 'setAgent', id: item.id, agent: agent.key },
    }))
}

export function needsSession(item) {
  return !item.isDisabled && detailOf(item).paneState === 'idle'
}

function label(listing, key) {
  return listing.agents.find((agent) => agent.key === key)?.label ?? key
}

export function agentOptions(snapshot, item) {
  const { listing } = snapshot
  const detail = detailOf(item)
  const confirm = item.agent?.status === 'working'
    ? 'The agent is working. Switching ends its live session.'
    : null
  const command = (agent) => ({ type: 'setAgent', id: item.id, agent })

  return [
    {
      key: 'default',
      label: `Default (${label(listing, listing.defaultAgent)})`,
      checked: detail.agentChoice === null,
      command: command(null),
      confirm,
    },
    ...listing.agents.map((agent) => ({
      key: agent.key,
      label: agent.label,
      checked: detail.agentChoice === agent.key,
      command: command(agent.key),
      confirm,
    })),
  ]
}

export function itemActions(snapshot, item) {
  const { listing } = snapshot
  const detail = detailOf(item)
  const id = item.id
  const actions = []

  actions.push({ key: 'label', label: item.label ? 'Edit Label…' : 'Add Label…', prompt: { type: 'setLabel', id, label: item.label || '' } })
  if (item.label) {
    actions.push({ key: 'clearLabel', label: 'Clear Label', command: { type: 'setLabel', id, label: null } })
  }
  if (detail.canClearAgentBadge) {
    actions.push({ key: 'clearAgentBadge', label: 'Clear Agent Badge', command: { type: 'clearWaiting', id } })
  }
  if (item.kind === 'issue') {
    actions.push({
      key: 'setStatus',
      label: 'Set Status',
      choices: [
        ...listing.issueStatuses.map((status) => ({
          label: status.label,
          command: { type: 'setIssueStatus', id, status: status.key },
        })),
        { label: 'Clear (Auto)', command: { type: 'setIssueStatus', id, status: null } },
      ],
    })
  }
  const control = snapshot.access?.allowControl === true
  if (control && detail.canRebase) {
    actions.push({ key: 'rebase', label: `Rebase on ${item.baseBranch}`, command: { type: 'rebase', id } })
  }
  if (control && detail.canPush) {
    actions.push({ key: 'push', label: 'Push', command: { type: 'push', id } })
  }
  if (detail.sessionID) {
    actions.push({ key: 'copySession', label: 'Copy Session ID', copy: detail.sessionID })
  }
  if (detail.worktreePath) {
    actions.push({ key: 'copyWorktree', label: 'Copy Worktree Path', copy: shellQuote(detail.worktreePath) })
  }
  if (control && item.localChanges > 0) {
    const changes = `${item.localChanges} local change${item.localChanges === 1 ? '' : 's'}`
    actions.push({
      key: 'discard',
      label: 'Discard Local Changes & Refresh…',
      danger: true,
      confirm: `Discard local changes? This throws away ${changes} in the review worktree and fast-forwards it to the PR head. The changes cannot be recovered.`,
      command: { type: 'discardLocalChanges', id },
    })
  }
  if (detail.sessionID) {
    actions.push({
      key: 'clearSession',
      label: 'Clear Claude Session',
      confirm: 'Clear the session? The current conversation cannot be resumed.',
      command: { type: 'clearSession', id },
    })
  }
  if (!item.isDisabled) {
    actions.push({
      key: 'freshSession',
      label: 'Fresh Session…',
      confirm: 'Start a fresh session? This ends the current conversation and it cannot be resumed.',
      command: { type: 'startSession', id, forceFresh: true },
    })
  }
  if (detail.canClearAuthorBadge) {
    actions.push({ key: 'clearAuthorBadge', label: 'Clear Author Badge', command: { type: 'markAuthorUpdateSeen', id } })
  }
  if (detail.canClearReviewerBadge) {
    actions.push({ key: 'clearReviewerBadge', label: 'Clear Reviewer Badge', command: { type: 'markReviewerUpdateSeen', id } })
  }
  if (detail.canClearLimit) {
    actions.push({ key: 'clearLimit', label: 'Clear Limit Badge', command: { type: 'clearAgentLimit', id } })
  }
  if (detail.canHandOver) {
    actions.push({
      key: 'handOver',
      label: `Hand over to ${label(listing, listing.failoverAgent)}…`,
      command: { type: 'handOver', id },
    })
  }
  actions.push({ key: 'refresh', label: 'Refresh from GitHub', command: { type: 'refreshItem', id } })
  actions.push({
    key: 'toggleDisabled',
    label: item.isDisabled ? 'Enable' : 'Disable',
    command: { type: 'setDisabled', id, disabled: !item.isDisabled },
  })
  const losesWork = control && item.localChanges > 0
  actions.push({
    key: 'remove',
    label: 'Remove from List',
    danger: true,
    confirm: losesWork
      ? `Remove "${item.title}"? Its worktree holds uncommitted changes. They are deleted from the Mac and cannot be recovered.`
      : `Remove "${item.title}"? Its worktree is deleted from the Mac.`,
    command: losesWork ? { type: 'removeItem', id, force: true } : { type: 'removeItem', id },
  })

  return actions
}

/// Delete and Backspace remove the open item only while the list view shows it, with
/// nothing drawn over it.
export function removesOpenItem(key, { wide, view, open, previewID, sheet, menu, typing }) {
  if (key !== 'Delete' && key !== 'Backspace') return false
  return Boolean(wide && view === 'list' && open && !previewID && !sheet && !menu && !typing)
}

/// The buttons of the Mac's rebase banner. `resolve` only switches to the agent tab.
export function rebaseActions(snapshot, item) {
  const { rebase } = detailOf(item)
  if (!rebase || snapshot.access?.allowControl !== true) return []
  const id = item.id

  if (rebase.state === 'failed') {
    return [{ key: 'dismiss', label: 'Dismiss', command: { type: 'abortRebase', id } }]
  }
  return [
    { key: 'resolve', label: 'Resolve in Claude' },
    { key: 'continue', label: 'Continue', command: { type: 'continueRebase', id } },
    { key: 'abort', label: 'Abort', command: { type: 'abortRebase', id } },
  ]
}

/// ShellQuoting.quote on the Mac, so a pasted `cd` works with a space in the path.
function shellQuote(value) {
  if (/^[A-Za-z0-9._\-/:=@+,]+$/.test(value)) return value
  return `'${value.replaceAll("'", "'\\''")}'`
}
