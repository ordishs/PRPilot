import AppKit
import Foundation
import Testing
@testable import AgentKit

@MainActor
struct AgentSessionStreamTests {
    private func session(_ command: String) -> AgentSession {
        AgentSession(spec: AgentLaunchSpec(executable: "/bin/sh", cwd: "/tmp", arguments: ["-c", command]))
    }

    private func read(_ stream: AsyncStream<Data>, until marker: String) async -> String {
        let reader = Task {
            var text = ""
            for await chunk in stream {
                text += String(decoding: chunk, as: UTF8.self)
                if text.contains(marker) { break }
            }
            return text
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(5))
            reader.cancel()
        }
        let text = await reader.value
        timeout.cancel()
        return text
    }

    @Test func aWatcherReceivesTheProgramOutput() async {
        let session = session("sleep 0.2; printf 'from-the-pty'; sleep 5")
        defer { session.terminate() }
        session.start()

        let text = await read(session.output(), until: "from-the-pty")

        #expect(text.contains("from-the-pty"))
    }

    @Test func aLateWatcherIsReplayedWhatItMissed() async throws {
        let session = session("printf 'early-output'; sleep 5")
        defer { session.terminate() }
        session.start()
        try await Task.sleep(for: .milliseconds(800))

        let text = await read(session.output(), until: "early-output")

        #expect(text.contains("early-output"))
    }

    @Test func inputReachesTheProgram() async throws {
        let session = session("read line; printf 'got:%s:' \"$line\"; sleep 5")
        defer { session.terminate() }
        session.start()
        let stream = session.output()
        try await Task.sleep(for: .milliseconds(500))

        session.send(input: Data("hello\r".utf8))

        #expect(await read(stream, until: "got:hello:").contains("got:hello:"))
    }

    @Test func aResizeReachesTheProgramWhileNoWindowShowsTheTerminal() async throws {
        let session = session("read line; stty size; sleep 5")
        defer { session.terminate() }
        session.start()
        let stream = session.output()
        try await Task.sleep(for: .milliseconds(500))

        #expect(session.resize(columns: 91, rows: 33))
        #expect(session.size.columns == 91)
        session.send(input: Data("\r".utf8))

        #expect(await read(stream, until: "33 91").contains("33 91"))
    }

    @Test func theReplayKeepsOnlyTheNewestBytes() {
        var buffer = ReplayBuffer(limit: 8)

        buffer.append(Data("abcdef".utf8))
        buffer.append(Data("ghijkl".utf8))

        #expect(String(decoding: buffer.data, as: UTF8.self) == "efghijkl")
    }

    @Test func theReplayStartsWithTheModesOfTheBytesItDropped() {
        var buffer = ReplayBuffer(limit: 16)

        buffer.append(Data("\u{1b}[?2004h\u{1b}[?25;1h\u{1b}[?1l".utf8))
        buffer.append(Data("0123456789abcdef".utf8))

        #expect(String(decoding: buffer.replay, as: UTF8.self) == "\u{1b}[?1l\u{1b}[?25h\u{1b}[?2004h0123456789abcdef")
    }

    @Test func aFullResetForgetsTheModesBeforeIt() {
        var buffer = ReplayBuffer(limit: 4)

        buffer.append(Data("\u{1b}[?2004h\u{1b}c".utf8))
        buffer.append(Data("abcd".utf8))

        #expect(String(decoding: buffer.replay, as: UTF8.self) == "abcd")
    }

    @Test func theReplayNeverStartsInsideASequence() {
        var buffer = ReplayBuffer(limit: 12)

        buffer.append(Data("x\u{1b}[38;5;200mred\u{1b}[0mend".utf8))

        #expect(String(decoding: buffer.replay, as: UTF8.self) == "\u{1b}[0mend")
    }

    @Test func aWatcherThatDoesNotReadIsDroppedInsteadOfBufferedWithoutLimit() async throws {
        let session = session("sleep 5")
        let view = session.terminalView
        let stream = session.output()
        #expect(view.watchers.count == 1)

        for _ in 0..<(AgentTerminalView.watcherBacklog + 10) {
            view.dataReceived(slice: Array("x".utf8)[...])
        }

        try #require(view.watchers.isEmpty)
        var received = 0
        for await _ in stream { received += 1 }
        #expect(received == AgentTerminalView.watcherBacklog)
    }

    @Test func aRestartGivesTheTerminalANewGeneration() {
        let first = session("sleep 5")
        let second = session("sleep 5")
        defer {
            first.terminate()
            second.terminate()
        }
        first.start()
        second.start()
        let before = first.generation
        #expect(before != second.generation)

        first.restart()

        #expect(first.generation != before)
        #expect(first.generation != second.generation)
    }

    @Test func theWindowSizeComesBackWhenTheMacShowsTheTerminalAgain() async throws {
        let session = session("sleep 5")
        let view = session.terminalView
        let macSize = session.size

        #expect(session.resize(columns: 40, rows: 20))
        #expect(session.size.columns == 40)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)

        #expect(view.frame.size == NSSize(width: 800, height: 600))
        #expect(session.size.columns == macSize.columns)
        #expect(session.size.rows == macSize.rows)
        view.removeFromSuperview()
    }

    @Test func aWatcherResizeKeepsTheModesOfTheProgram() async throws {
        let session = session("sleep 5")
        session.terminalView.feed(text: "\u{1b}[?2004h\u{1b}[?1h")

        #expect(session.resize(columns: 40, rows: 20))

        #expect(session.terminalView.getTerminal().bracketedPasteMode)
        #expect(session.terminalView.getTerminal().applicationCursor)
    }

    @Test func terminatingEndsTheStream() async throws {
        let session = session("sleep 30")
        session.start()
        let stream = session.output()

        session.terminate()
        var chunks = 0
        for await _ in stream { chunks += 1 }

        #expect(chunks >= 0)
    }
}
