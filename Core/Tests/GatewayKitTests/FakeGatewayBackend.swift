import Foundation
@testable import GatewayKit

@MainActor
final class FakeGatewayBackend: GatewayBackend {
    private(set) var received: [GatewayCommand] = []
    var nextStatus: GatewayCommandResult.Status = .accepted
    var nextMessage: String?
    var login: String? = "ordishs"
    var sections: [GatewaySection] = []
    var access = GatewayAccess()
    var workspace = GatewayWorkspace()
    var cannedTranscript: GatewayTranscript?
    var cannedThread: GatewayThread?
    private(set) var threadRequests: [String] = []
    private(set) var transcriptRequests: [(id: String, limit: Int)] = []

    private(set) var settingsPatches: [String] = []

    func settingsDocument() -> Data { Data(#"{"settings":{}}"#.utf8) }

    func applySettings(_ patch: Data) async -> String? {
        let text = String(decoding: patch, as: UTF8.self)
        settingsPatches.append(text)
        return text.contains("refuse") ? "refused" : nil
    }

    var terminalChunks: [String: [Data]] = [:]
    private(set) var terminalInputs: [(id: String, data: Data)] = []
    private(set) var terminalResizes: [(id: String, columns: Int, rows: Int)] = []

    private var liveStreams: [String: AsyncStream<Data>] = [:]
    private(set) var closedTerminals: Set<String> = []

    /// A terminal that stays open until the test finishes it.
    func openTerminal(_ id: String) -> AsyncStream<Data>.Continuation {
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in _ = self?.closedTerminals.insert(id) }
        }
        liveStreams[id] = stream
        terminalChunks[id] = []
        return continuation
    }

    func terminalOutput(for id: String) -> AsyncStream<Data>? {
        if let live = liveStreams[id] { return live }
        guard let chunks = terminalChunks[id] else { return nil }
        return AsyncStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            continuation.finish()
        }
    }

    func terminalSize(for id: String) -> GatewayTerminalSize? {
        terminalChunks[id] == nil ? nil : GatewayTerminalSize(columns: 80, rows: 24)
    }

    func terminalInput(_ data: Data, for id: String) -> Bool {
        guard terminalChunks[id] != nil else { return false }
        terminalInputs.append((id: id, data: data))
        return true
    }

    var runningTerminals: Set<String> = []

    func terminalIsRunning(_ id: String) -> Bool { runningTerminals.contains(id) }

    var remoteAccess: GatewayAccess { access }

    func terminalResize(columns: Int, rows: Int, for id: String) {
        terminalResizes.append((id: id, columns: columns, rows: rows))
    }

    private(set) var snapshotReads = 0

    func snapshot() -> GatewaySnapshot {
        snapshotReads += 1
        return GatewaySnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_789_000_000),
            appVersion: "test",
            login: login,
            sections: sections,
            warnings: [],
            access: access,
            workspace: workspace
        )
    }

    func perform(_ command: GatewayCommand) async -> GatewayCommandResult {
        received.append(command)
        return GatewayCommandResult(status: nextStatus, message: nextMessage, snapshot: snapshot())
    }

    func transcript(for id: String, limit: Int) -> GatewayTranscript {
        transcriptRequests.append((id: id, limit: limit))
        guard let canned = cannedTranscript else {
            return .unavailable(itemID: id, note: "no session has run for this item yet")
        }
        return canned
    }

    func githubThread(for id: String) async -> GatewayThread {
        threadRequests.append(id)
        return cannedThread ?? .unavailable(itemID: id, note: "no GitHub page for this item")
    }
}
