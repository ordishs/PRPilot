import Testing
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import NIOCore
@testable import GatewayKit

private let auth: HTTPFields = [.authorization: "Bearer t"]

@MainActor
private func backend(control: Bool = true) -> FakeGatewayBackend {
    let backend = FakeGatewayBackend()
    backend.access = GatewayAccess(allowPrompts: control, allowControl: control)
    backend.terminalChunks = ["a#1": [Data("hello".utf8)]]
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

@Test func theTerminalStreamSendsTheSizeThenBase64OutputThenTheEnd() async throws {
    let application = await app(await backend())

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=a%231&token=t", method: .get) { response in
            let text = String(buffer: response.body)

            #expect(response.status == .ok)
            #expect(response.headers[.contentType] == "text/event-stream")
            #expect(text == "event: size\ndata: 80x24\n\ndata: aGVsbG8=\n\nevent: end\ndata: \n\n")
        }
    }
}

@Test func theTerminalStreamOfAnItemWithNoSessionIsNotFound() async throws {
    let application = await app(await backend())

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=zzz", method: .get, headers: auth) { response in
            #expect(response.status == .notFound)
        }
    }
}

@Test func everyTerminalRouteIsForbiddenWhileControlIsOff() async throws {
    let fake = await backend(control: false)
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=a%231", method: .get, headers: auth) { response in
            #expect(response.status == .forbidden)
        }
        try await client.execute(
            uri: "/api/terminal/input", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","data":"aGk="}"#)
        ) { response in
            #expect(response.status == .forbidden)
        }
        try await client.execute(
            uri: "/api/terminal/resize", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","columns":90,"rows":30}"#)
        ) { response in
            #expect(response.status == .forbidden)
        }
    }

    #expect(await fake.terminalInputs.isEmpty)
    #expect(await fake.terminalResizes.isEmpty)
}

@Test func terminalRoutesNeedTheToken() async throws {
    let application = await app(await backend())

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=a%231", method: .get) { response in
            #expect(response.status == .unauthorized)
        }
        try await client.execute(
            uri: "/api/terminal/input?token=t", method: .post,
            body: ByteBuffer(string: #"{"id":"a#1","data":"aGk="}"#)
        ) { response in
            #expect(response.status == .unauthorized)
        }
    }
}

@Test func typedBytesReachTheBackend() async throws {
    let fake = await backend()
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(
            uri: "/api/terminal/input", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","data":"G1tB"}"#)
        ) { response in
            #expect(response.status == .noContent)
        }
        try await client.execute(
            uri: "/api/terminal/input", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"zzz","data":"aGk="}"#)
        ) { response in
            #expect(response.status == .notFound)
        }
        try await client.execute(
            uri: "/api/terminal/input", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","data":"***"}"#)
        ) { response in
            #expect(response.status == .badRequest)
        }
    }

    #expect(await fake.terminalInputs.map(\.data) == [Data([0x1b, 0x5b, 0x41])])
}

@Test func aResizeReachesTheBackend() async throws {
    let fake = await backend()
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(
            uri: "/api/terminal/resize", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","columns":90,"rows":30}"#)
        ) { response in
            #expect(response.status == .noContent)
        }
    }

    #expect(await fake.terminalResizes.map { "\($0.columns)x\($0.rows)" } == ["90x30"])
}

@Test func typingDoesNotProjectTheQueue() async throws {
    let fake = await backend()
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(
            uri: "/api/terminal/input", method: .post, headers: auth,
            body: ByteBuffer(string: #"{"id":"a#1","data":"aGkN"}"#)
        ) { response in
            #expect(response.status == .noContent)
        }
    }

    #expect(await fake.terminalInputs.count == 1)
    #expect(await fake.snapshotReads == 0)
}

@Test func aStreamCutShortWhileTheProgramRunsDoesNotSayItEnded() async throws {
    let fake = await backend()
    await MainActor.run { fake.runningTerminals = ["a#1"] }
    let application = await app(fake)

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=a%231", method: .get, headers: auth) { response in
            let text = String(buffer: response.body)
            #expect(text.contains("data: "))
            #expect(!text.contains("event: end"))
        }
    }
}

@Test func typingNeedsBothControlAndPrompts() async throws {
    let fake = await backend()

    for access in [GatewayAccess(allowControl: true), GatewayAccess(allowPrompts: true)] {
        await MainActor.run { fake.access = access }
        let application = await app(fake)

        try await application.test(.router) { client in
            try await client.execute(
                uri: "/api/terminal/input", method: .post, headers: auth,
                body: ByteBuffer(string: #"{"id":"a#1","data":"aGkN"}"#)
            ) { response in
                #expect(response.status == .forbidden)
            }
        }
    }

    #expect(await fake.terminalInputs.isEmpty)
}

@Test func anOpenTerminalStreamStopsWhenTheMacTurnsControlOff() async throws {
    let fake = await backend()
    let terminal = await fake.openTerminal("live")
    let application = await app(fake)

    try await application.test(.router) { client in
        async let body = client.execute(uri: "/api/terminal/stream?id=live", method: .get, headers: auth) { response in
            String(buffer: response.body)
        }
        terminal.yield(Data("before".utf8))
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run { fake.access = GatewayAccess() }
        terminal.yield(Data("after".utf8))
        try await Task.sleep(for: .milliseconds(200))
        terminal.finish()

        let text = try await body
        #expect(text.contains(Data("before".utf8).base64EncodedString()))
        #expect(!text.contains(Data("after".utf8).base64EncodedString()))
    }
}

@Test func aProxyIsToldNotToBufferTheStreams() async throws {
    let fake = await backend()
    let broadcaster = SnapshotBroadcaster(backend: fake)
    let application = await Application(
        router: GatewayRouter.make(
            backend: fake, verifier: BearerTokenVerifier(token: "t"),
            ledger: CommandLedger(capacity: 8), appVersion: "test", broadcaster: broadcaster
        )
    )
    let name = try #require(HTTPField.Name("X-Accel-Buffering"))

    try await application.test(.router) { client in
        try await client.execute(uri: "/api/terminal/stream?id=a%231", method: .get, headers: auth) { response in
            #expect(response.headers[name] == "no")
        }
        async let events = client.execute(uri: "/api/events", method: .get, headers: auth) { response in
            response.headers[name]
        }
        try await Task.sleep(for: .milliseconds(200))
        await broadcaster.shutdown()
        #expect(try await events == "no")
    }
}
