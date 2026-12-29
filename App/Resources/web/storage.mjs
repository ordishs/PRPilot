// Per-browser preferences. Private browsing can throw on any storage access, and a lost
// preference must never stop the client from rendering.

export function readStored(key) {
  try {
    return localStorage.getItem(key)
  } catch {
    return null
  }
}

export function writeStored(key, value) {
  try {
    localStorage.setItem(key, value)
  } catch {
    // Not fatal — the value lasts for the life of the tab.
  }
}
