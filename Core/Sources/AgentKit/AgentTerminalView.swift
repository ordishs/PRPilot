import AppKit
import Foundation
import SwiftTerm

/// The newest bytes a program wrote, so a watcher that joins late can redraw the screen.
struct ReplayBuffer {
    let limit: Int
    private(set) var data = Data()

    init(limit: Int) {
        self.limit = limit
    }

    mutating func append(_ chunk: Data) {
        data.append(chunk)
        if data.count > limit {
            data = Data(data.suffix(limit))
        }
    }

    mutating func clear() {
        data = Data()
    }
}

/// The terminal view, with a copy of the program's output for watchers outside the app.
///
/// The view still owns the pty. SwiftTerm delivers output on the main queue, which is why
/// the override needs no lock.
public final class AgentTerminalView: LocalProcessTerminalView {
    private var replay = ReplayBuffer(limit: 1 << 20)
    private var watchers: [UUID: AsyncStream<Data>.Continuation] = [:]

    override public func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)

        let chunk = Data(slice)
        replay.append(chunk)
        for watcher in watchers.values {
            watcher.yield(chunk)
        }
    }

    func output() -> AsyncStream<Data> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Data>.makeStream()

        if !replay.data.isEmpty {
            continuation.yield(replay.data)
        }
        watchers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.watchers.removeValue(forKey: id)
            }
        }
        return stream
    }

    func endOutput() {
        let ending = watchers.values
        watchers = [:]
        for watcher in ending {
            watcher.finish()
        }
    }

    func clearReplay() {
        replay.clear()
    }
}
