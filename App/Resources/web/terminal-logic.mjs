// The parts of the terminal that need no browser, so node can test them directly.

/// Base64 in JSON must stay under the 256 KB body limit of /api/terminal/input.
export const INPUT_CHUNK = 64 * 1024

/// One request at a time, so keystrokes arrive in the order they were typed. When the Mac
/// refuses a chunk, the rest of what was typed goes too: half a paste must not run.
export function inputQueue(send, onError) {
  let pending = []
  let sending = false

  const flush = async () => {
    if (sending || pending.length === 0) return
    sending = true
    try {
      await send(pending.splice(0, INPUT_CHUNK))
    } catch (error) {
      pending = []
      onError(String(error.message || error))
    }
    sending = false
    flush()
  }

  return (bytes) => {
    for (const byte of bytes) pending.push(byte)
    flush()
  }
}

const SMALLEST_FONT = 6

/// The font size at which `shown` cells fit where `natural` cells fit at `base`.
export function fittingFontSize(shown, natural, base) {
  const scale = Math.min(1, natural.cols / shown.cols, natural.rows / shown.rows)
  return Math.max(SMALLEST_FONT, Math.floor(base * scale))
}
