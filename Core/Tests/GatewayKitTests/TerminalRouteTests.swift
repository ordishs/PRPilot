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
    backend.access = GatewayAccess(allowControl: control)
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
