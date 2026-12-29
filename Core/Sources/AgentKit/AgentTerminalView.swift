import AppKit
import Foundation
import SwiftTerm

/// The newest bytes a program wrote, so a watcher that joins late can redraw the screen.
struct ReplayBuffer {
    let limit: Int
    private(set) var data = Data()
    /// The DEC private modes the dropped bytes had left set or reset. A program sets
    /// bracketed paste once, at launch, so a watcher that never hears of it pastes wrongly.
    private var modes: [Int: Bool] = [:]

    init(limit: Int) {
        self.limit = limit
    }

    /// What to send a watcher: the modes at the cut, then the kept bytes.
    var replay: Data {
        let prefix = modes.sorted { $0.key < $1.key }
            .map { "\u{1b}[?\($0.key)\($0.value ? "h" : "l")" }
            .joined()
        return Data(prefix.utf8) + data
    }

    mutating func append(_ chunk: Data) {
        data.append(chunk)
        if data.count > limit {
            let cut = Self.boundary(in: data, from: data.count - limit)
            recordModes(in: data.prefix(cut))
            data = Data(data.dropFirst(cut))
        }
    }

    mutating func clear() {
        data = Data()
        modes = [:]
    }

    /// The first place at or after `offset` where a control sequence starts or a line has
    /// ended, so the kept bytes never begin inside a sequence. Plain text has neither, and a
    /// cut there does no harm.
    private static func boundary(in data: Data, from offset: Int) -> Int {
        let window = data.dropFirst(offset).prefix(4096)
        guard let index = window.firstIndex(where: { $0 == 0x1b || $0 == 0x0a }) else { return offset }
        return index - data.startIndex + (data[index] == 0x0a ? 1 : 0)
    }

    /// Reads `ESC [ ? n ; n h` and `l`, and `ESC c`, which resets every mode.
    private mutating func recordModes(in dropped: Data) {
        let bytes = Array(dropped)
        var index = 0
        while let escape = bytes[index...].firstIndex(of: 0x1b) {
            index = escape + 1
            guard index < bytes.count else { return }
            if bytes[index] == UInt8(ascii: "c") {
                modes = [:]
                continue
            }
            guard bytes[index...].starts(with: Array("[?".utf8)) else { continue }
            let parameters = bytes[(index + 2)...].prefix {
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || $0 == UInt8(ascii: ";")
            }
            guard parameters.endIndex < bytes.count else { return }
            let final = bytes[parameters.endIndex]
            guard final == UInt8(ascii: "h") || final == UInt8(ascii: "l") else { continue }
            for mode in String(decoding: parameters, as: UTF8.self).split(separator: ";").compactMap({ Int($0) }) {
                modes[mode] = final == UInt8(ascii: "h")
            }
        }
    }
}

/// The terminal view, with a copy of the program's output for watchers outside the app.
///
/// The view still owns the pty. SwiftTerm delivers output on the main queue, which is why
/// the override needs no lock.
public final class AgentTerminalView: LocalProcessTerminalView {
    private var replay = ReplayBuffer(limit: 1 << 20)
    private(set) var watchers: [UUID: AsyncStream<Data>.Continuation] = [:]
    static let watcherBacklog = 256

    override public func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)

        let chunk = Data(slice)
        replay.append(chunk)
        for (id, watcher) in watchers {
            if case .dropped = watcher.yield(chunk) {
                watchers.removeValue(forKey: id)
                watcher.finish()
            }
        }
    }

    /// SwiftTerm works out the grid only when the frame changes. A watcher may have resized
    /// the grid while no window showed it, and the window can come back with the same frame.
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            setFrameSize(frame.size)
        }
    }

    /// Holds a bounded number of chunks for a watcher that reads slowly, then ends its stream.
    /// A gap would corrupt the screen; a watcher that connects again gets the replay instead.
    func output() -> AsyncStream<Data> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Data>.makeStream(
            bufferingPolicy: .bufferingOldest(Self.watcherBacklog)
        )

        if !replay.data.isEmpty {
            continuation.yield(replay.replay)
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
