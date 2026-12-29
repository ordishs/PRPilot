// Every request the client makes to the Mac.

export function newCommandID() {
  if (crypto.randomUUID) return crypto.randomUUID()
  return `c-${Date.now()}-${Math.random().toString(36).slice(2)}`
}

async function request(token, path, body) {
  const response = await fetch(path, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  if (!response.ok) {
    const reply = await response.json().catch(() => null)
    throw new Error(reply?.error?.message || `Request failed (${response.status})`)
  }
  return response.status === 204 ? null : response.json()
}

/// Commands are never applied optimistically. `startSession` takes real time on the Mac,
/// and a guess the stream later contradicts is worse than a spinner.
export function sendCommand(token, command) {
  return request(token, '/api/command', { commandID: newCommandID(), command })
}

/// Sends a command and reports what the Mac said. True when it was accepted.
export async function runCommand(token, command, { onError, onNotice }) {
  try {
    const result = await sendCommand(token, command)
    if (result.status === 'rejected') {
      onError(result.message || 'The Mac refused that command.')
      return false
    }
    if (result.message) onNotice?.(result.message)
    return true
  } catch (error) {
    onError(String(error.message || error))
    return false
  }
}

export const fetchTranscript = (token, id, limit = 80) =>
  request(token, `/api/transcript?id=${encodeURIComponent(id)}&limit=${limit}`)

export const fetchThread = (token, id) => request(token, `/api/github?id=${encodeURIComponent(id)}`)

export const fetchSettings = (token) => request(token, '/api/settings')

export const saveSettings = (token, changes) => request(token, '/api/settings', changes)

export const sendTerminalInput = (token, id, data) =>
  request(token, '/api/terminal/input', { id, data })

export const sendTerminalSize = (token, id, columns, rows) =>
  request(token, '/api/terminal/resize', { id, columns, rows })

export const terminalStreamURL = (token, id) =>
  `/api/terminal/stream?id=${encodeURIComponent(id)}&token=${encodeURIComponent(token)}`
