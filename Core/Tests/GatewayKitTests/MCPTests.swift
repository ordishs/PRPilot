import Testing
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import NIOCore
@testable import GatewayKit

private struct Reply: Sendable {
    var status: HTTPResponse.Status
    var body: Data

    var json: [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }
    var result: [String: Any] { json["result"] as? [String: Any] ?? [:] }
    var errorCode: Int? { (json["error"] as? [String: Any])?["code"] as? Int }
    var text: String {
        ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    }
    var isError: Bool { result["isError"] as? Bool ?? false }
}

@MainActor
private func makeBackend(mcp: Bool = true) -> FakeGatewayBackend {
    let backend = FakeGatewayBackend()
    backend.access = GatewayAccess(allowMCP: mcp)
    backend.sections = [
        GatewaySection(kind: .myWork, items: [
            GatewayItem(
                id: "github.com/o/r#7", kind: .pr, owner: "o", repo: "r", number: 7,
                url: "https://github.com/o/r/pull/7", title: "fix the thing", author: "me",
                headBranch: "fix", baseBranch: "main", attentionReason: nil, agent: nil,
                badges: [], issueStatus: nil, label: nil, isDisabled: false, ahead: 0, behind: 0,
                localChanges: 0, lastActivityAt: nil, primaryCommand: nil,
                addedAt: Date(timeIntervalSince1970: 0)
            )
        ])
    ]
    return backend
}

private func send(
    _ backend: FakeGatewayBackend,
    method: HTTPRequest.Method = .post,
    headers: HTTPFields = [.authorization: "Bearer t"],
    body: String
) async throws -> Reply {
    let app = await Application(
        router: GatewayRouter.make(
            backend: backend,
            verifier: BearerTokenVerifier(token: "t"),
            ledger: CommandLedger(capacity: 8),
            appVersion: "test"
        )
    )
    return try await app.test(.router) { client in
        try await client.execute(uri: "/mcp", method: method, headers: headers, body: ByteBuffer(string: body)) {
            Reply(status: $0.status, body: Data(buffer: $0.body))
        }
    }
}

private func call(_ backend: FakeGatewayBackend, _ tool: String, _ arguments: String = "{}") async throws -> Reply {
    try await send(
        backend,
        body: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#
    )
}

@Test func sendKeysTypesRawKeysIntoTheTerminal() async throws {
    let backend = await makeBackend()
    await MainActor.run {
        backend.access = GatewayAccess(allowPrompts: true, allowMCP: true)
        backend.terminalChunks["coordinator"] = []
    }

    let reply = try await call(
        backend, "send_keys",
        #"{"id":"coordinator","keys":["escape","ctrl-c","Ctrl-Z","down","shift-tab","enter","2","é"]}"#
    )

    #expect(!reply.isError, "\(reply.text)")
    let sent = await backend.terminalInputs
    #expect(sent.map(\.id) == ["coordinator"])
    #expect(sent.first?.data == Data("\u{1b}\u{03}\u{1a}\u{1b}[B\u{1b}[Z\r2é".utf8))
}

@Test func sendKeysNeedsThePromptsSwitch() async throws {
    let backend = await makeBackend()
    await MainActor.run { backend.terminalChunks["coordinator"] = [] }

    let reply = try await call(backend, "send_keys", #"{"id":"coordinator","keys":["escape"]}"#)

    #expect(reply.isError)
    #expect(reply.text.contains("prompts"))
    #expect(await backend.terminalInputs.isEmpty)
}

@Test func sendKeysSendsNothingWhenOneKeyIsUnknownOrNoSessionIsLive() async throws {
    let backend = await makeBackend()
    await MainActor.run {
        backend.access = GatewayAccess(allowPrompts: true, allowMCP: true)
        backend.terminalChunks["a"] = []
    }

    for arguments in [
        #"{"id":"a","keys":["enter","ctrl-1"]}"#, #"{"id":"a","keys":["ctrl-cc"]}"#, #"{"id":"a","keys":[]}"#,
        #"{"id":"a","keys":"enter"}"#, #"{"id":"a"}"#, #"{"id":"gone","keys":["enter"]}"#,
    ] {
        #expect(try await call(backend, "send_keys", arguments).isError, "\(arguments)")
    }
    #expect(await backend.terminalInputs.isEmpty)
}

@Test func theToolListOffersKeysAndTheCoordinator() async throws {
    let reply = try await send(await makeBackend(), body: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
    let tools = reply.result["tools"] as? [[String: Any]] ?? []

    for name in ["send_keys", "send_prompt", "get_transcript"] {
        let tool = try #require(tools.first { $0["name"] as? String == name })
        let schema = tool["inputSchema"] as? [String: Any]
        let id = (schema?["properties"] as? [String: Any])?["id"] as? [String: Any]
        #expect((id?["description"] as? String)?.contains("coordinator") == true, "\(name)")
    }
}

@Test func mcpNeedsTheToken() async throws {
    let reply = try await send(await makeBackend(), headers: [:], body: "{}")

    #expect(reply.status == .unauthorized)
}

@Test func mcpIsAbsentWhileSwitchedOff() async throws {
    let reply = try await send(
        await makeBackend(mcp: false),
        body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
    )

    #expect(reply.status == .notFound)
}

@Test func mcpRefusesABrowserFromAnotherOrigin() async throws {
    var headers: HTTPFields = [.authorization: "Bearer t"]
    headers[.origin] = "https://evil.example"
    let reply = try await send(await makeBackend(), headers: headers, body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#)

    #expect(reply.status == .forbidden)
}

@Test func initializeEchoesASupportedProtocolVersion() async throws {
    let reply = try await send(
        await makeBackend(),
        body: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#
    )

    #expect(reply.status == .ok)
    #expect(reply.result["protocolVersion"] as? String == "2025-06-18")
    #expect((reply.result["capabilities"] as? [String: Any])?["tools"] != nil)
    #expect((reply.result["serverInfo"] as? [String: Any])?["name"] as? String == "prpilot")
}

@Test func initializeAnswersAnUnknownVersionWithOurNewest() async throws {
    let reply = try await send(
        await makeBackend(),
        body: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#
    )

    #expect(reply.result["protocolVersion"] as? String == MCPServer.protocolVersions.first)
}

@Test func aNotificationIsAcceptedWithNoBody() async throws {
    let reply = try await send(await makeBackend(), body: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)

    #expect(reply.status == .accepted)
    #expect(reply.body.isEmpty)
}

@Test func getOnTheEndpointIsNotAllowed() async throws {
    let reply = try await send(await makeBackend(), method: .get, body: "")

    #expect(reply.status == .methodNotAllowed)
}

@Test func anUnknownMethodIsAJSONRPCError() async throws {
    let reply = try await send(await makeBackend(), body: #"{"jsonrpc":"2.0","id":1,"method":"nope"}"#)

    #expect(reply.errorCode == -32601)
}

@Test func unparseableInputIsAParseError() async throws {
    let reply = try await send(await makeBackend(), body: "not json")

    #expect(reply.errorCode == -32700)
}

@Test func toolsListDeclaresASchemaForEveryTool() async throws {
    let reply = try await send(await makeBackend(), body: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
    let tools = reply.result["tools"] as? [[String: Any]] ?? []
    let names = tools.compactMap { $0["name"] as? String }

    #expect(names.count == Set(names).count)
    for expected in ["list_items", "get_item", "get_transcript", "get_github_thread", "get_next_up",
                     "start_session", "send_prompt", "push", "rebase", "discard_local_changes", "remove_item"] {
        #expect(names.contains(expected), "\(expected)")
    }
    for tool in tools {
        #expect((tool["description"] as? String)?.isEmpty == false)
        #expect((tool["inputSchema"] as? [String: Any])?["type"] as? String == "object")
    }
}

@Test func everyCommandToolBuildsADecodableCommand() async throws {
    let arguments = #"{"id":"a#1","url":"https://x","status":"done","label":"l","disabled":true,"agent":"codex","text":"x","repo":"github.com/o/r","branch":"b","path":"/p","enabled":true,"force":true,"fresh":true,"question":"q","choices":["y"],"sort":"recent"}"#

    for tool in MCPServer.commandTools {
        let backend = await makeBackend()
        let reply = try await call(backend, tool.name, arguments)

        #expect(!reply.isError, "\(tool.name): \(reply.text)")
        #expect(await backend.received.count == 1, "\(tool.name)")
    }
}

@Test func startSessionPassesTheFreshFlag() async throws {
    let backend = await makeBackend()
    _ = try await call(backend, "start_session", #"{"id":"a#1","fresh":true}"#)

    #expect(await backend.received == [.startSession(id: "a#1", forceFresh: true)])
}

@Test func mcpRunsGitCommandsWithoutTheWebControlSwitch() async throws {
    let backend = await makeBackend()
    let reply = try await call(backend, "push", #"{"id":"a#1"}"#)

    #expect(!reply.isError)
    #expect(await backend.received == [.push(id: "a#1")])
}

@Test func aRejectedCommandIsAToolError() async throws {
    let backend = await makeBackend()
    await MainActor.run {
        backend.nextStatus = .rejected
        backend.nextMessage = "no such item"
    }
    let reply = try await call(backend, "push", #"{"id":"zzz"}"#)

    #expect(reply.isError)
    #expect(reply.text.contains("no such item"))
}

@Test func aMissingArgumentIsAToolErrorAndRunsNothing() async throws {
    let backend = await makeBackend()
    let reply = try await call(backend, "push")

    #expect(reply.isError)
    #expect(reply.text.contains("id"))
    #expect(await backend.received.isEmpty)
}

@Test func anUnknownToolIsAnInvalidParamsError() async throws {
    let reply = try await call(await makeBackend(), "format_disk")

    #expect(reply.errorCode == -32602)
}

@Test func listItemsReturnsTheQueue() async throws {
    let reply = try await call(await makeBackend(), "list_items")

    #expect(reply.text.contains("github.com/o/r#7"))
    #expect(reply.text.contains("fix the thing"))
}

@Test func getItemReturnsOneItemOrAnError() async throws {
    let found = try await call(await makeBackend(), "get_item", #"{"id":"github.com/o/r#7"}"#)
    let missing = try await call(await makeBackend(), "get_item", #"{"id":"nope"}"#)

    #expect(found.text.contains("headBranch"))
    #expect(missing.isError)
}

@Test func getTranscriptClampsTheLimit() async throws {
    let backend = await makeBackend()
    _ = try await call(backend, "get_transcript", #"{"id":"a#1","limit":100000}"#)

    #expect(await backend.transcriptRequests.map(\.limit) == [500])
}
