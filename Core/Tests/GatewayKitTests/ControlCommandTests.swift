import Testing
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import NIOCore
@testable import GatewayKit

private func decode(_ json: String) throws -> GatewayCommand {
    try JSONDecoder().decode(GatewayCommand.self, from: Data(json.utf8))
}

private let controlCommands: [GatewayCommand] = [
    .rebase(id: "a#1"),
    .continueRebase(id: "a#1"),
    .abortRebase(id: "a#1"),
    .push(id: "a#1"),
    .discardLocalChanges(id: "a#1"),
    .createTask(repo: "github.com/o/r", branch: "feat/x"),
    .registerClone(path: "/tmp/r"),
    .removeRepo(repo: "github.com/o/r"),
    .pruneWorktrees,
    .runStep(id: "a#1"),
    .setAuto(enabled: true),
    .startCoordinator,
    .removeItem(id: "a#1", force: true),
]

private let openCommands: [GatewayCommand] = [
    .refreshAll,
    .markReviewerUpdateSeen(id: "a#1"),
    .stopCoordinator,
    .setSort(sort: "recent"),
    .setHideParked(enabled: true),
    .removeItem(id: "a#1", force: false),
    .sendPrompt(id: "a#1", text: "hi"),
]

@Test func everyNewCommandSurvivesARoundTrip() throws {
    for command in controlCommands + openCommands {
        let data = try JSONEncoder().encode(command)
        #expect(try JSONDecoder().decode(GatewayCommand.self, from: data) == command)
    }
}

@Test func removeItemWithoutForceDecodesAsNotForced() throws {
    #expect(try decode(#"{"type":"removeItem","id":"a#1"}"#) == .removeItem(id: "a#1", force: false))
}

@Test func gitAndDestructiveCommandsNeedControl() {
    for command in controlCommands {
        #expect(command.requiresControl, "\(command)")
    }
    for command in openCommands {
        #expect(!command.requiresControl, "\(command)")
    }
}

@MainActor
private func post(
    _ command: GatewayCommand,
    access: GatewayAccess
) async throws -> (GatewayCommandResult, [GatewayCommand]) {
    let backend = FakeGatewayBackend()
    backend.access = access
    let app = Application(
        router: GatewayRouter.make(
            backend: backend,
            verifier: BearerTokenVerifier(token: "t"),
            ledger: CommandLedger(capacity: 8),
            appVersion: "test"
        )
    )
    let body = try GatewayCoding.encoder.encode(GatewayCommandEnvelope(commandID: UUID().uuidString, command: command))
    let result = try await app.test(.router) { client in
        try await client.execute(
            uri: "/api/command",
            method: .post,
            headers: [.authorization: "Bearer t"],
            body: ByteBuffer(data: body)
        ) { response in
            try GatewayCoding.decoder.decode(GatewayCommandResult.self, from: Data(buffer: response.body))
        }
    }
    return (result, backend.received)
}

@Test func theWebCannotRunAGitCommandWhileControlIsOff() async throws {
    for command in controlCommands {
        let (result, received) = try await post(command, access: GatewayAccess(allowPrompts: true))

        #expect(result.status == .rejected, "\(command)")
        #expect(received.isEmpty, "\(command)")
    }
}

@Test func theWebRunsAGitCommandWhenControlIsOn() async throws {
    let (result, received) = try await post(.push(id: "a#1"), access: GatewayAccess(allowControl: true))

    #expect(result.status == .accepted)
    #expect(received == [.push(id: "a#1")])
}

@Test func theWebCannotPromptWhilePromptsAreOff() async throws {
    let (result, received) = try await post(.sendPrompt(id: "a#1", text: "hi"), access: GatewayAccess())

    #expect(result.status == .rejected)
    #expect(result.message?.contains("off") == true)
    #expect(received.isEmpty)
}

@Test func theWebPromptsWhenPromptsAreOn() async throws {
    let (result, received) = try await post(.sendPrompt(id: "a#1", text: "hi"), access: GatewayAccess(allowPrompts: true))

    #expect(result.status == .accepted)
    #expect(received == [.sendPrompt(id: "a#1", text: "hi")])
}
