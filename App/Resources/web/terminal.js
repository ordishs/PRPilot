// The live agent terminal: the Mac's pty, drawn by xterm.js.
import { html, useEffect, useRef, useState } from '/vendor/preact-htm.mjs'
import { Terminal } from '/vendor/xterm.mjs'
import { FitAddon } from '/vendor/addon-fit.mjs'
import { sendTerminalInput, sendTerminalSize, terminalStreamURL } from '/api.js'

/// The Mac's own terminal already answers what a program asks a terminal. A second answer
/// from the browser would arrive in the agent's input as typed text.
function silenceReplies(term) {
  const swallow = () => true
  const queries = [
    { final: 'c' },
    { prefix: '>', final: 'c' },
    { final: 'n' },
    { prefix: '?', final: 'n' },
    { intermediates: '$', final: 'p' },
    { prefix: '?', intermediates: '$', final: 'p' },
    { prefix: '>', final: 'q' },
    { prefix: '?', final: 'u' },
  ]
  for (const query of queries) term.parser.registerCsiHandler(query, swallow)
  term.parser.registerDcsHandler({ intermediates: '$', final: 'q' }, swallow)
  for (const code of [4, 10, 11, 12]) {
    term.parser.registerOscHandler(code, (data) => data.includes('?'))
  }
}

function toBase64(bytes) {
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary)
}

export function AgentTerminal({ token, id, onError }) {
  const host = useRef(null)
  const [ended, setEnded] = useState(false)

  useEffect(() => {
    setEnded(false)
    const style = getComputedStyle(document.documentElement)
    const color = (name) => style.getPropertyValue(name).trim()
    const term = new Terminal({
      fontFamily: 'Menlo, ui-monospace, monospace',
      fontSize: 12,
      scrollback: 5000,
      theme: {
        background: color('--bg'),
        foreground: color('--text'),
        cursor: color('--text'),
        selectionBackground: color('--blue-bg'),
      },
    })
    const fit = new FitAddon()
    term.loadAddon(fit)
    silenceReplies(term)
    term.open(host.current)

    // One request at a time, so keystrokes arrive in the order they were typed.
    let pending = []
    let sending = false
    const flush = async () => {
      if (sending || pending.length === 0) return
      sending = true
      const bytes = pending
      pending = []
      try {
        await sendTerminalInput(token, id, toBase64(bytes))
      } catch (error) {
        onError(String(error.message || error))
      }
      sending = false
      flush()
    }
    const type = (bytes) => {
      pending.push(...bytes)
      flush()
    }
    term.onData((data) => type(new TextEncoder().encode(data)))
    term.onBinary((data) => type(Uint8Array.from(data, (c) => c.charCodeAt(0))))

    // The Mac refuses a resize while one of its windows shows this terminal. The size
    // event on the stream says what the program really uses.
    const askForSize = () => {
      const size = fit.proposeDimensions()
      if (size?.cols && size?.rows) {
        sendTerminalSize(token, id, size.cols, size.rows).catch((error) =>
          onError(String(error.message || error))
        )
      }
    }
    const observer = new ResizeObserver(askForSize)
    observer.observe(host.current)

    const source = new EventSource(terminalStreamURL(token, id))
    // Every connection replays the buffer, so start from an empty screen.
    source.onopen = () => term.reset()
    source.addEventListener('size', (event) => {
      const [columns, rows] = event.data.split('x').map(Number)
      term.resize(columns, rows)
    })
    source.addEventListener('end', () => {
      source.close()
      setEnded(true)
    })
    source.onmessage = (event) => {
      term.write(Uint8Array.from(atob(event.data), (c) => c.charCodeAt(0)))
    }
    source.onerror = () => {
      if (source.readyState === EventSource.CLOSED) setEnded(true)
    }

    return () => {
      observer.disconnect()
      source.close()
      term.dispose()
    }
  }, [token, id])

  return html`
    <div class="terminal">
      <div class="terminal-host" ref=${host}></div>
      ${ended && html`<div class="terminal-ended">The terminal session ended.</div>`}
    </div>
  `
}
