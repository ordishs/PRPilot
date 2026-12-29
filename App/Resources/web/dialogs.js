// The sheets of the Mac: add, new task and local clones.
import { html, useState } from '/vendor/preact-htm.mjs'
import { sendCommand, fetchSettings, runCommand } from '/api.js'

export function Modal({ title, onClose, wide, children }) {
  return html`
    <div class="modal-backdrop" onMouseDown=${(event) => event.target === event.currentTarget && onClose()}>
      <div class=${wide ? 'modal wide' : 'modal'} role="dialog" aria-label=${title}>
        <div class="modal-title">${title}</div>
        ${children}
      </div>
    </div>
  `
}

/// Runs a command from a sheet and keeps the sheet open, with the reason, when refused.
function useSubmit(token, onClose) {
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState(null)

  const submit = async (command) => {
    setBusy(true)
    setFailure(null)
    try {
      const result = await sendCommand(token, command)
      if (result.status === 'rejected') setFailure(result.message || 'The Mac refused that command.')
      else onClose()
    } catch (error) {
      setFailure(String(error.message || error))
    } finally {
      setBusy(false)
    }
  }
  return { busy, failure, submit }
}

function URLSheet({ title, placeholder, command, token, onClose }) {
  const [url, setUrl] = useState('')
  const { busy, failure, submit } = useSubmit(token, onClose)

  return html`
    <${Modal} title=${title} onClose=${onClose}>
      <form onSubmit=${(event) => { event.preventDefault(); if (url) submit(command(url)) }}>
        <input autofocus value=${url} placeholder=${placeholder} onInput=${(event) => setUrl(event.target.value)} />
        ${failure && html`<p class="failed">${failure}</p>`}
        <div class="modal-buttons">
          <button type="button" onClick=${onClose}>Cancel</button>
          <button class="primary" disabled=${busy || !url}>${busy ? 'Adding…' : 'Add'}</button>
        </div>
      </form>
    <//>
  `
}

export const AddPRSheet = (props) => html`
  <${URLSheet}
    ...${props}
    title="Add a pull request"
    placeholder="https://github.com/owner/repo/pull/123"
    command=${(url) => ({ type: 'addPR', url })}
  />
`

export const AddIssueSheet = (props) => html`
  <${URLSheet}
    ...${props}
    title="Add an issue"
    placeholder="https://github.com/owner/repo/issues/123"
    command=${(url) => ({ type: 'addIssue', url })}
  />
`

export function NewTaskSheet({ repos, token, onClose }) {
  const [repo, setRepo] = useState(repos[0]?.identity ?? '')
  const [branch, setBranch] = useState('')
  const { busy, failure, submit } = useSubmit(token, onClose)
  const name = branch.trim()
  const base = repos.find((candidate) => candidate.identity === repo)?.defaultBase

  return html`
    <${Modal} title="New Task" onClose=${onClose}>
      ${repos.length === 0
        ? html`
            <p class="hint">No registered repositories. Open a PR from a repo first to register its clone, then create tasks against it.</p>
            <div class="modal-buttons"><button onClick=${onClose}>Cancel</button></div>
          `
        : html`
            <form onSubmit=${(event) => { event.preventDefault(); if (name) submit({ type: 'createTask', repo, branch: name }) }}>
              ${repos.length > 1 &&
                html`<select value=${repo} onChange=${(event) => setRepo(event.target.value)}>
                  ${repos.map((entry) => html`<option key=${entry.identity} value=${entry.identity}>${entry.identity.replace('github.com/', '')}</option>`)}
                </select>`}
              <input autofocus value=${branch} placeholder="new branch name (e.g. feat/parallel-validation)" onInput=${(event) => setBranch(event.target.value)} />
              ${base && html`<p class="hint">Branches off ${base}.</p>`}
              ${failure && html`<p class="failed">${failure}</p>`}
              <div class="modal-buttons">
                <button type="button" onClick=${onClose}>Cancel</button>
                <button class="primary" disabled=${busy || !name}>${busy ? 'Creating…' : 'Create'}</button>
              </div>
            </form>
          `}
    <//>
  `
}

export function ClonesSheet({ repos, token, onClose }) {
  const [path, setPath] = useState('')
  const [failure, setFailure] = useState(null)
  const run = (command) => {
    setFailure(null)
    return runCommand(token, command, { onError: setFailure })
  }

  return html`
    <${Modal} title="Local Clones" onClose=${onClose}>
      ${repos.length === 0 && html`<p class="hint">No local clones registered.</p>`}
      ${repos.map(
        (repo) => html`
          <div key=${repo.identity} class="clone">
            <div><strong>${repo.identity}</strong><div class="hint">${repo.path}</div></div>
            <button title="Remove" onClick=${() => run({ type: 'removeRepo', repo: repo.identity })}>🗑</button>
          </div>
        `
      )}
      <form onSubmit=${async (event) => {
        event.preventDefault()
        if (path && (await run({ type: 'registerClone', path }))) setPath('')
      }}>
        <input value=${path} placeholder="Folder of a clone on the Mac" onInput=${(event) => setPath(event.target.value)} />
        ${failure && html`<p class="failed">${failure}</p>`}
        <div class="modal-buttons">
          <button disabled=${!path}>Add…</button>
          <button type="button" class="primary" onClick=${onClose}>Done</button>
        </div>
      </form>
    <//>
  `
}

export async function pruneWorktrees(token, { onError, onNotice }) {
  try {
    const { orphanedWorktrees } = await fetchSettings(token)
    if (orphanedWorktrees === 0) return onNotice('No orphaned worktrees.')
    const confirmed = window.confirm(
      `Delete ${orphanedWorktrees} orphaned worktree directories? This removes worktree checkouts no work item points at. Local commits in those directories are lost.`
    )
    if (confirmed) await runCommand(token, { type: 'pruneWorktrees' }, { onError, onNotice })
  } catch (error) {
    onError(String(error.message || error))
  }
}
