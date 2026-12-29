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
