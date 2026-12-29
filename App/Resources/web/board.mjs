// The kanban board. The Mac places each item and writes its card badges; this only
// groups, searches and orders them as BoardView.swift does.
import { flatten, matchesQuery } from './listing.mjs'

export function boardCards(snapshot, query) {
  const visible = flatten(snapshot).filter(
    (item) => item.detail?.board && matchesQuery(item, query)
  )
  const activity = (item) => new Date(item.lastActivityAt || 0).getTime()

  return snapshot.workspace.boardColumns.map((column) => ({
    ...column,
    cards: visible
      .filter((item) => item.detail.board.column === column.key)
      .sort((a, b) => activity(b) - activity(a)),
  }))
}
