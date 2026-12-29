import Foundation

/// What the gateway needs from the app, and nothing more.
///
/// `AppCore` conforms `AppModel` to this. The dependency flows `AppCore -> GatewayKit`, so
/// every route in this module is testable against a fake with no `AppModel`, no `gh` and
/// no git.
@MainActor
public protocol GatewayBackend: AnyObject, Sendable {
    func snapshot() -> GatewaySnapshot
    /// The access switches alone. A route checks them on every keystroke, and a snapshot
    /// projects the whole queue.
    var remoteAccess: GatewayAccess { get }
    func perform(_ command: GatewayCommand) async -> GatewayCommandResult
    /// The recent conversation for one item. Separate from the snapshot because a
    /// transcript is far larger than the queue and is only wanted for the open item.
    func transcript(for id: String, limit: Int) -> GatewayTranscript
    /// The GitHub description and discussion for one item. Async because it asks GitHub.
    func githubThread(for id: String) async -> GatewayThread
    /// The live terminal of one item, or of the coordinator. Nil when no session runs.
    func terminalOutput(for id: String) -> AsyncStream<Data>?
    func terminalSize(for id: String) -> GatewayTerminalSize?
    /// Whether a program runs in the terminal. An output stream that ends while one does was
    /// cut short, so the client may connect again.
    func terminalIsRunning(_ id: String) -> Bool
    /// False when no program runs to read the input.
    func terminalInput(_ data: Data, for id: String) -> Bool
    func terminalResize(columns: Int, rows: Int, for id: String)
    /// Every setting as JSON, for a remote settings screen.
    func settingsDocument() -> Data
    /// Changes the named settings. Returns why not, or nil when they were saved.
    func applySettings(_ patch: Data) async -> String?
}

public struct GatewayTerminalSize: Codable, Sendable, Equatable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}
