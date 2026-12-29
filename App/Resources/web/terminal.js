// The live agent terminal: the Mac's pty, drawn by xterm.js.
import { html, useEffect, useRef, useState } from '/vendor/preact-htm.mjs'
import { Terminal } from '/vendor/xterm.mjs'
import { FitAddon } from '/vendor/addon-fit.mjs'
import { sendTerminalInput, sendTerminalSize, terminalStreamURL } from '/api.js'
import { fittingFontSize, inputQueue } from '/terminal-logic.mjs'

const FONT_SIZE = 12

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
      fontSize: FONT_SIZE,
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

    const type = inputQueue((bytes) => sendTerminalInput(token, id, toBase64(bytes)), onError)
    term.onData((data) => type(new TextEncoder().encode(data)))
    term.onBinary((data) => type(Uint8Array.from(data, (c) => c.charCodeAt(0))))

    let shown = null
    const naturalSize = () => {
      const scaled = term.options.fontSize
      term.options.fontSize = FONT_SIZE
      const size = fit.proposeDimensions()
      term.options.fontSize = scaled
      return size?.cols && size?.rows ? size : null
    }
    const shrinkToFit = () => {
      const natural = naturalSize()
      if (natural && shown) term.options.fontSize = fittingFontSize(shown, natural, FONT_SIZE)
    }

    // The Mac refuses a resize while one of its windows shows this terminal. The size
    // event on the stream says what the program really uses. The Mac does not say when it
    // lets go of the terminal, so ask again whenever the viewer comes back to this one.
    const askForSize = () => {
      const natural = naturalSize()
      if (!natural || (natural.cols === shown?.cols && natural.rows === shown?.rows)) return
      sendTerminalSize(token, id, natural.cols, natural.rows).catch((error) =>
        onError(String(error.message || error))
      )
    }
    const observer = new ResizeObserver(() => {
      shrinkToFit()
      askForSize()
    })
    observer.observe(host.current)
    host.current.addEventListener('pointerdown', askForSize)
    window.addEventListener('focus', askForSize)

    // A browser allows about six connections to one host, and each stream holds one for as
    // long as it is open. A hidden tab gives its terminal streams back.
    let source = null
    let over = false
    const disconnect = () => {
      source?.close()
      source = null
    }
    const end = () => {
      over = true
      disconnect()
      setEnded(true)
    }
    const connect = () => {
      if (source || over) return
      const stream = new EventSource(terminalStreamURL(token, id))
      source = stream
      // Every connection replays the buffer, so start from an empty screen.
      stream.onopen = () => term.reset()
      stream.addEventListener('size', (event) => {
        const [cols, rows] = event.data.split('x').map(Number)
        shown = { cols, rows }
        term.resize(cols, rows)
        shrinkToFit()
      })
      stream.addEventListener('end', end)
      stream.onmessage = (event) => {
        term.write(Uint8Array.from(atob(event.data), (c) => c.charCodeAt(0)))
      }
      stream.onerror = () => {
        if (stream.readyState === EventSource.CLOSED) end()
      }
    }
    const followVisibility = () => (document.hidden ? disconnect() : connect())
    document.addEventListener('visibilitychange', followVisibility)
    followVisibility()

    return () => {
      observer.disconnect()
      window.removeEventListener('focus', askForSize)
      document.removeEventListener('visibilitychange', followVisibility)
      disconnect()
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
