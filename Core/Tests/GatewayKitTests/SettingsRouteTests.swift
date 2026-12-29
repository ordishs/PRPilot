import Testing
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import NIOCore
@testable import GatewayKit

private let auth: HTTPFields = [.authorization: "Bearer t"]

@MainActor
private func backend(_ access: GatewayAccess) -> FakeGatewayBackend {
    let backend = FakeGatewayBackend()
    backend.access = access
    return backend
}

private func app(_ backend: FakeGatewayBackend) async -> some ApplicationProtocol {
    await Application(
        router: GatewayRouter.make(
            backend: backend,
            verifier: BearerTokenVerifier(token: "t"),
            ledger: CommandLedger(capacity: 8),
            appVersion: "test"
        )
    )
}

@Test func settingsNeedControlToBeReadOrChanged() async throws {
    let fake = await backend(GatewayAccess())
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/settings", method: .get, headers: auth) { response in
            #expect(response.status == .forbidden)
        }
        try await client.execute(
            uri: "/api/settings", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"autoLoad":true}"#)
        ) { response in
            #expect(response.status == .forbidden)
        }
    }

    #expect(await fake.settingsPatches.isEmpty)
}

@Test func settingsAreServedAndPatched() async throws {
    let fake = await backend(GatewayAccess(allowControl: true))
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/settings", method: .get, headers: auth) { response in
            #expect(response.status == .ok)
            #expect(String(buffer: response.body) == #"{"settings":{}}"#)
        }
        try await client.execute(
            uri: "/api/settings", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"autoLoad":true}"#)
        ) { response in
            #expect(response.status == .noContent)
        }
        try await client.execute(
            uri: "/api/settings", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"refuse":true}"#)
        ) { response in
            #expect(response.status == .badRequest)
            #expect(String(buffer: response.body).contains("refused"))
        }
    }

    #expect(await fake.settingsPatches.count == 2)
}

@Test func theWebCannotAnswerAQuestionWhilePromptsAreOff() async throws {
    let fake = await backend(GatewayAccess(allowControl: true))
    let application = await app(fake)
    let envelope = GatewayCommandEnvelope(
        commandID: "q",
        command: .answerQuestion(id: "a#1", question: "?", choices: ["y"])
    )
    let body = ByteBuffer(data: try JSONEncoder().encode(envelope))

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/command", method: .post, headers: auth, body: body) { response in
            #expect(String(buffer: response.body).contains("rejected"))
        }
    }

    #expect(await fake.received.isEmpty)
}

@Test func theNewCommandsSurviveARoundTrip() throws {
    let commands: [GatewayCommand] = [
        .answerQuestion(id: "a", question: "q", choices: ["x", "y"]),
        .dismissQuestion(id: "a", question: "q"),
        .markOpened(id: "a"),
        .setSectionCollapsed(section: "issues", enabled: true),
        .restartSession(id: "a"),
    ]

    for command in commands {
        let data = try JSONEncoder().encode(command)
        #expect(try JSONDecoder().decode(GatewayCommand.self, from: data) == command)
    }
}

@Test func anMCPClientCanReadAndChangeSettingsAndAnswerQuestions() async throws {
    let fake = await backend(GatewayAccess(allowMCP: true))
    let application = await app(fake)

    @Sendable func call(_ tool: String, _ arguments: String) -> ByteBuffer {
        ByteBuffer(string: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#)
    }

    try await application.test(.router) { client in
        try await client.execute(uri: "/mcp", method: .post, headers: auth, body: call("get_settings", "{}")) { response in
            #expect(String(buffer: response.body).contains("settings"))
            #expect(!String(buffer: response.body).contains(#""isError":true"#))
        }
        try await client.execute(uri: "/mcp", method: .post, headers: auth, body: call("update_settings", #"{"changes":{"autoLoad":true}}"#)) { response in
            #expect(!String(buffer: response.body).contains(#""isError":true"#))
        }
        try await client.execute(uri: "/mcp", method: .post, headers: auth, body: call("update_settings", #"{"changes":{"refuse":true}}"#)) { response in
            #expect(String(buffer: response.body).contains(#""isError":true"#))
        }
        try await client.execute(uri: "/mcp", method: .post, headers: auth, body: call("answer_question", #"{"id":"a","question":"q","choices":["y"]}"#)) { response in
            #expect(!String(buffer: response.body).contains(#""isError":true"#))
        }
    }

    #expect(await fake.settingsPatches.count == 2)
    #expect(await fake.received == [.answerQuestion(id: "a", question: "q", choices: ["y"])])
}
