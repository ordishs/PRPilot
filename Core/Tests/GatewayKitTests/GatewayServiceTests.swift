import Testing
import Foundation
@testable import GatewayKit

@Test @MainActor func theServiceReportsTheTailscaleCommandForItsPort() {
    let backend = FakeGatewayBackend()
    let service = GatewayService(backend: backend, port: 8776, token: "t", appVersion: "test")

    #expect(service.tailscaleCommand == "tailscale serve --bg 8776")
}

@Test @MainActor func theServiceIsNotRunningBeforeItIsStarted() {
    let backend = FakeGatewayBackend()
    let service = GatewayService(backend: backend, port: 8776, token: "t", appVersion: "test")

    #expect(service.isRunning == false)
}

@Test @MainActor func startingThenStoppingLeavesTheServiceStopped() async throws {
    let backend = FakeGatewayBackend()
    let service = GatewayService(backend: backend, port: 0, token: "t", appVersion: "test")

    service.start()
    try await Task.sleep(for: .milliseconds(250))
    #expect(service.isRunning)

    service.stop()
    #expect(service.isRunning == false)
}

@Test @MainActor func startingTwiceDoesNotCreateASecondListener() async throws {
    let backend = FakeGatewayBackend()
    let service = GatewayService(backend: backend, port: 0, token: "t", appVersion: "test")

    service.start()
    service.start()
    try await Task.sleep(for: .milliseconds(250))
    #expect(service.isRunning)

    service.stop()
    #expect(service.isRunning == false)
}

/// Drives the assembled service over a real loopback socket, not the in-memory router, so
/// the binding, the middleware and the JSON encoding are all exercised together.
@Test @MainActor func theRunningServiceServesHealthAndSnapshotOverARealSocket() async throws {
    let port = 18_776
    let backend = FakeGatewayBackend()
    let service = GatewayService(backend: backend, port: port, token: "live-token", appVersion: "live")
    service.start()
    defer { service.stop() }

    try await Task.sleep(for: .milliseconds(400))

    let health = try await get("http://127.0.0.1:\(port)/api/health", token: nil)
    #expect(health.status == 200)
    #expect(String(decoding: health.body, as: UTF8.self).contains("\"appVersion\":\"live\""))

    let unauthorized = try await get("http://127.0.0.1:\(port)/api/snapshot", token: nil)
    #expect(unauthorized.status == 401)

    let wrong = try await get("http://127.0.0.1:\(port)/api/snapshot", token: "nope")
    #expect(wrong.status == 401)

    let ok = try await get("http://127.0.0.1:\(port)/api/snapshot", token: "live-token")
    #expect(ok.status == 200)
    let snapshot = try GatewayCoding.decoder.decode(GatewaySnapshot.self, from: ok.body)
    #expect(snapshot.login == "ordishs")
}

@Test @MainActor func aNewTokenOnTheSamePortLocksTheOldOneOut() async throws {
    let port = 18_779
    let backend = FakeGatewayBackend()
    backend.access = GatewayAccess(allowPrompts: true, allowControl: true)
    let terminal = backend.openTerminal("live")
    defer { terminal.finish() }
    let old = GatewayService(backend: backend, port: port, token: "old", appVersion: "live")
    old.start()
    try await Task.sleep(for: .milliseconds(400))

    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/terminal/stream?id=live")!)
    request.setValue("Bearer old", forHTTPHeaderField: "Authorization")
    let (stream, response) = try await URLSession.shared.bytes(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)

    let new = GatewayService(backend: backend, port: port, token: "new", appVersion: "live")
    new.start(after: old.stop())
    defer { new.stop() }

    var status = 0
    let deadline = Date().addingTimeInterval(10)
    while status != 200, Date() < deadline {
        status = (try? await get("http://127.0.0.1:\(port)/api/snapshot", token: "new").status) ?? 0
        try await Task.sleep(for: .milliseconds(100))
    }

    #expect(status == 200)
    #expect(try await get("http://127.0.0.1:\(port)/api/snapshot", token: "old").status == 401)
    withExtendedLifetime(stream) {}
}

@Test @MainActor func aClientThatGoesAwayReleasesAnIdleTerminal() async throws {
    let port = 18_780
    let backend = FakeGatewayBackend()
    backend.access = GatewayAccess(allowPrompts: true, allowControl: true)
    let terminal = backend.openTerminal("idle")
    let service = GatewayService(backend: backend, port: port, token: "t", appVersion: "live")
    service.start()
    defer {
        service.stop()
        terminal.finish()
    }
    try await Task.sleep(for: .milliseconds(400))

    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/terminal/stream?id=idle")!)
    request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
    let session = URLSession(configuration: .ephemeral)
    let (_, response) = try await session.bytes(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    #expect(backend.closedTerminals.isEmpty)
    session.invalidateAndCancel()

    let deadline = Date().addingTimeInterval(5)
    while backend.closedTerminals.isEmpty, Date() < deadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(backend.closedTerminals == ["idle"])
}

private func get(_ urlString: String, token: String?) async throws -> (status: Int, body: Data) {
    var request = URLRequest(url: URL(string: urlString)!)
    if let token {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    return ((response as! HTTPURLResponse).statusCode, data)
}

/// The repository's real web client, located from this file so the test does not depend on
/// the working directory.
private var webClientRoot: URL {
    URL(fileURLWithPath: #filePath)          // .../Core/Tests/GatewayKitTests/GatewayServiceTests.swift
        .deletingLastPathComponent()          // GatewayKitTests
        .deletingLastPathComponent()          // Tests
        .deletingLastPathComponent()          // Core
        .deletingLastPathComponent()          // repo root
        .appendingPathComponent("App/Resources/web", isDirectory: true)
}

@Test @MainActor func theServiceServesTheWebClientWithoutATokenBecauseItHoldsNoState() async throws {
    let port = 18_777
    let backend = FakeGatewayBackend()
    let service = GatewayService(
        backend: backend,
        port: port,
        token: "live-token",
        appVersion: "live",
        webRoot: webClientRoot
    )
    service.start()
    defer { service.stop() }

    try await Task.sleep(for: .milliseconds(400))

    let page = try await get("http://127.0.0.1:\(port)/", token: nil)
    #expect(page.status == 200)
    let markup = String(decoding: page.body, as: UTF8.self)
    #expect(markup.contains("<title>PR Pilot</title>"))
    #expect(markup.contains("/app.js"))

    // The page asks for this exact path, so a flattened copy into the bundle would 404 here.
    let vendored = try await get("http://127.0.0.1:\(port)/vendor/preact-htm.mjs", token: nil)
    #expect(vendored.status == 200)
    #expect(String(decoding: vendored.body, as: UTF8.self).contains("export{"))

    // A module script served under any other type is refused by the browser, and the list
    // then never renders.
    var listingRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/listing.mjs")!)
    listingRequest.httpMethod = "GET"
    let (listingBody, listingResponse) = try await URLSession.shared.data(for: listingRequest)
    let listingHTTP = try #require(listingResponse as? HTTPURLResponse)
    #expect(listingHTTP.statusCode == 200)
    #expect(listingHTTP.value(forHTTPHeaderField: "Content-Type")?.contains("javascript") == true)
    #expect(String(decoding: listingBody, as: UTF8.self).contains("export function matchesFilters("))

    let manifest = try await get("http://127.0.0.1:\(port)/manifest.json", token: nil)
    #expect(manifest.status == 200)
    #expect(String(decoding: manifest.body, as: UTF8.self).contains("\"display\": \"standalone\""))
}

@Test @MainActor func servingTheClientDoesNotOpenTheApiToUnauthenticatedCallers() async throws {
    let port = 18_778
    let backend = FakeGatewayBackend()
    let service = GatewayService(
        backend: backend,
        port: port,
        token: "live-token",
        appVersion: "live",
        webRoot: webClientRoot
    )
    service.start()
    defer { service.stop() }

    try await Task.sleep(for: .milliseconds(400))

    let snapshot = try await get("http://127.0.0.1:\(port)/api/snapshot", token: nil)
    #expect(snapshot.status == 401)
}
