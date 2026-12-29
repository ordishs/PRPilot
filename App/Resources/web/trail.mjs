// The recent trail, mirroring TrailSwitcher.swift and the labels of the Mac rows.

export class TrailSwitcher {
  ids = []
  highlight = null

  get isOpen() {
    return this.highlight !== null
  }

  /// Returns the id to open, or null.
  handle(key, trail) {
    if (!this.isOpen) {
      this.open(key, trail)
      return null
    }

    const count = this.ids.length
    if (key === 'tab') this.highlight = (this.highlight + 1) % count
    if (key === 'shiftTab') this.highlight = (this.highlight - 1 + count) % count
    if (key === 'escape') this.close()
    if (key === 'controlReleased') {
      const current = this.highlight
      const chosen = this.ids[current]
      this.close()
      return current === 0 ? null : chosen
    }
    return null
  }

  open(key, trail) {
    if (trail.length < 2 || (key !== 'tab' && key !== 'shiftTab')) return
    this.ids = [...trail]
    this.highlight = key === 'tab' ? 1 : trail.length - 1
  }

  close() {
    this.ids = []
    this.highlight = null
  }
}

export function ageLabel(iso, now = new Date()) {
  const seconds = Math.floor((now - new Date(iso)) / 1000)
  if (seconds < 60) return 'now'
  if (seconds < 3600) return `${Math.floor(seconds / 60)}m`
  if (seconds < 86400) return `${Math.floor(seconds / 3600)}h`
  return `${Math.floor(seconds / 86400)}d`
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

export function dateLabel(iso, now = new Date()) {
  if (!iso) return ''
  const at = new Date(iso)
  const clock = [at.getHours(), at.getMinutes()].map((n) => String(n).padStart(2, '0')).join(':')
  const yesterday = new Date(now)
  yesterday.setDate(now.getDate() - 1)

  if (at.toDateString() === now.toDateString()) return `Today ${clock}`
  if (at.toDateString() === yesterday.toDateString()) return `Yesterday ${clock}`

  const day = `${at.getDate()} ${MONTHS[at.getMonth()]}`
  return at.getFullYear() === now.getFullYear() ? `${day} ${clock}` : `${day} ${at.getFullYear()}`
}

export function trailTabLabel(item, agents) {
  const detail = item.detail || {}
  if (detail.pane !== 'claude') return 'GitHub'
  return agents.find((agent) => agent.key === detail.agentKey)?.label ?? detail.agentKey
}
