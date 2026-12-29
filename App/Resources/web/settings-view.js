// The settings window of the Mac.
import { html, useState, useEffect } from '/vendor/preact-htm.mjs'
import { fetchSettings, saveSettings } from '/api.js'
import { SETTINGS_TABS, isScoped } from '/settings.mjs'
import { Modal } from '/dialogs.js'

function Queries({ rows, onSave }) {
  const [draft, setDraft] = useState(rows)
  useEffect(() => setDraft(rows), [JSON.stringify(rows)])

  const change = (index, patch) => draft.map((row, at) => (at === index ? { ...row, ...patch } : row))
  const save = (next) => {
    setDraft(next)
    onSave(next.map((row) => ({ ...row, text: row.text.trim() })).filter((row) => row.text))
  }

  return html`
    <div class="queries">
      ${draft.map(
        (row, index) => html`
          <div key=${index}>
            <div class="query">
              <input
                class="mono"
                value=${row.text}
                placeholder="gh search prs query"
                onInput=${(event) => setDraft(change(index, { text: event.target.value }))}
                onChange=${(event) => save(change(index, { text: event.target.value }))}
              />
              <button title="Remove" onClick=${() => save(draft.filter((_, at) => at !== index))}>−</button>
            </div>
            ${row.text.trim() && !isScoped(row.text) &&
              html`<label class="unscoped">
                ⚠ Not scoped to you, an org, or a repo — matches PRs across all of GitHub.
                <input type="checkbox" checked=${row.allowUnscoped} onChange=${(event) => save(change(index, { allowUnscoped: event.target.checked }))} />
                Run anyway
              </label>`}
          </div>
        `
      )}
      <button onClick=${() => setDraft([...draft, { text: '', allowUnscoped: false }])}>+ Add query</button>
    </div>
  `
}

function Field({ field, value, fallback, onSave }) {
  const [draft, setDraft] = useState(value ?? '')
  useEffect(() => setDraft(value ?? ''), [value])

  switch (field.type) {
    case 'toggle':
      return html`<label class="field toggle">
        <input type="checkbox" checked=${value} onChange=${(event) => onSave(event.target.checked)} />
        ${field.label}
      </label>`
    case 'segmented':
      return html`<div class="field">
        ${field.label && html`<span>${field.label}</span>`}
        <div class="segments">
          ${field.options.map(
            ([key, label]) => html`<button key=${key} class=${value === key ? 'on' : ''} onClick=${() => onSave(key)}>${label}</button>`
          )}
        </div>
      </div>`
    case 'select':
      return html`<label class="field">
        ${field.label}
        <select value=${value} onChange=${(event) => onSave(event.target.value)}>
          ${field.options.map(([key, label]) => html`<option key=${key} value=${key}>${label}</option>`)}
        </select>
      </label>`
    case 'stepper': {
      const step = (by) => onSave(Math.min(field.max, Math.max(field.min, value + by)))
      return html`<div class="field stepper">
        <span>${field.label.replace('{}', value)}</span>
        <button onClick=${() => step(-field.step)}>−</button>
        <button onClick=${() => step(field.step)}>+</button>
      </div>`
    }
    case 'queries':
      return html`<${Queries} rows=${value ?? []} onSave=${onSave} />`
    case 'prompt':
      return html`<div class="field column">
        <div class="field-head">
          <strong>${field.label}</strong>
          <button disabled=${value === fallback} onClick=${() => onSave(fallback)}>Reset</button>
        </div>
        <textarea class="mono" rows="4" value=${draft} onInput=${(event) => setDraft(event.target.value)} onChange=${(event) => onSave(event.target.value)}></textarea>
      </div>`
    default:
      return html`<label class="field">
        ${field.label && html`<span class="mono">${field.label}</span>`}
        <input class="mono" value=${draft} onInput=${(event) => setDraft(event.target.value)} onChange=${(event) => onSave(field.type === 'path' && event.target.value === '' ? null : event.target.value)} />
      </label>`
  }
}

function Remote({ access }) {
  const rows = [
    ['Allow prompts from the web', access.allowPrompts],
    ['Allow git and destructive actions from the web', access.allowControl],
    ['Let AI agents drive PR Pilot over MCP', access.allowMCP],
  ]
  return html`
    <section>
      <h3>Remote access</h3>
      ${rows.map(
        ([label, on]) => html`<label key=${label} class="field toggle"><input type="checkbox" checked=${on} disabled />${label}</label>`
      )}
      <p class="hint">These switches limit what the web and MCP can do, so only the Mac can change them.</p>
    </section>
  `
}

export function SettingsSheet({ token, access, warnings, onClose }) {
  const [tab, setTab] = useState('Appearance')
  const [document, setDocument] = useState(null)
  const [failure, setFailure] = useState(null)

  const load = async () => {
    try {
      setDocument(await fetchSettings(token))
    } catch (error) {
      setFailure(String(error.message || error))
    }
  }
  useEffect(() => {
    if (access.allowControl) load()
  }, [access.allowControl])

  const save = async (key, value) => {
    setFailure(null)
    try {
      await saveSettings(token, { [key]: value })
    } catch (error) {
      setFailure(String(error.message || error))
    }
    await load()
  }

  const sections = SETTINGS_TABS.find((entry) => entry.title === tab).sections

  return html`
    <${Modal} title="Settings" wide onClose=${onClose}>
      <div class="segments tabs-row">
        ${SETTINGS_TABS.map((entry) => html`<button key=${entry.title} class=${tab === entry.title ? 'on' : ''} onClick=${() => setTab(entry.title)}>${entry.title}</button>`)}
      </div>
      <div class="settings-body">
        ${failure && html`<p class="failed">${failure}</p>`}
        ${tab === 'Remote' && html`<${Remote} access=${access} />`}
        ${tab !== 'Remote' && !access.allowControl &&
          html`<p class="hint">Remote control is off. Turn it on at the Mac, in Settings, Remote, to read and change settings here.</p>`}
        ${access.allowControl && document &&
          sections.map(
            (section) => html`
              <section key=${section.title}>
                <h3>${section.title}</h3>
                ${section.fields.map(
                  (field) => html`<${Field}
                    key=${field.key}
                    field=${field}
                    value=${document.settings[field.key]}
                    fallback=${document.defaults[field.key]}
                    onSave=${(value) => save(field.key, value)}
                  />`
                )}
                ${section.note && html`<p class="hint">${section.note}</p>`}
              </section>
            `
          )}
        ${tab === 'Discovery' && warnings.length > 0 &&
          html`<section><h3>Discovery warnings</h3>${warnings.map((w) => html`<p key=${w} class="failed">⚠ ${w}</p>`)}</section>`}
      </div>
      <div class="modal-buttons"><button class="primary" onClick=${onClose}>Done</button></div>
    <//>
  `
}
