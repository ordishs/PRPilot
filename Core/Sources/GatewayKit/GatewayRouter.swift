import Foundation
import Hummingbird
import HTTPTypes
import NIOCore

private extension HTTPField.Name {
    /// Tells nginx not to hold a stream back until its buffer fills.
    static let accelBuffering = HTTPField.Name("X-Accel-Buffering")!
}

struct GatewayAuthMiddleware: RouterMiddleware {
    typealias Context = BasicRequestContext

    static let streamPaths: Set<String> = ["/api/events", "/api/terminal/stream"]

    let verifier: any IdentityVerifier

    func handle(
        _ request: Request,
        context: Context,
        next: (Request, Context) async throws -> Response
    ) async throws -> Response {
        var lowered: [String: String] = [:]
        for field in request.headers {
            lowered[field.name.canonicalName.lowercased()] = field.value
        }

        // `EventSource` cannot set a request header, so the stream routes — and only the
        // stream routes — accept the token as a query parameter. A token in a query string
        // lands in logs and history, so it is tolerated where it cannot be avoided and
        // nowhere else.
        if lowered["authorization"] == nil,
           Self.streamPaths.contains(request.uri.path),
           let token = request.uri.queryParameters["token"] {
            lowered["authorization"] = "Bearer \(token)"
        }

        guard verifier.verify(headers: lowered) != nil else {
            throw HTTPError(.unauthorized)
        }
        return try await next(request, context)
    }
}

public enum GatewayRouter {
    public static func make(
        backend: any GatewayBackend,
        verifier: any IdentityVerifier,
        ledger: CommandLedger,
        appVersion: String,
        broadcaster: SnapshotBroadcaster? = nil,
        webRoot: URL? = nil
    ) -> Router<BasicRequestContext> {
        let router = Router()
        let encoder = GatewayCoding.encoder
        let decoder = GatewayCoding.decoder

        // Health carries no state and no secret. It exists to tell you the tunnel is up
        // before you have pasted a token in.
        router.get("/api/health") { _, _ -> Response in
            let payload: [String: Any] = [
                "gatewayVersion": GatewayVersion.current,
                "appVersion": appVersion,
            ]
            return json(try JSONSerialization.data(withJSONObject: payload))
        }

        let guarded = router.group("/api").add(middleware: GatewayAuthMiddleware(verifier: verifier))

        guarded.get("/snapshot") { _, _ -> Response in
            let snapshot = await MainActor.run { backend.snapshot() }
            return json(try encoder.encode(snapshot))
        }

        guarded.get("/events") { _, _ -> Response in
            guard let broadcaster else { throw HTTPError(.serviceUnavailable) }
            let stream = await broadcaster.subscribe()

            let body = ResponseBody { writer in
                for await snapshot in stream {
                    var frame = ByteBuffer()
                    frame.writeString("data: ")
                    frame.writeBytes(try encoder.encode(snapshot))
                    frame.writeString("\n\n")
                    try await writer.write(frame)
                }
                try await writer.finish(nil)
            }

            return Response(
                status: .ok,
                headers: [
                    .contentType: "text/event-stream",
                    .cacheControl: "no-cache",
                    .connection: "keep-alive",
                    .accelBuffering: "no",
                ],
                body: body
            )
        }

        // The item id contains "/" and "#", so it travels as a query parameter rather
        // than a path component.
        guarded.get("/transcript") { request, _ -> Response in
            guard let id = request.uri.queryParameters["id"].map(String.init), !id.isEmpty else {
                throw HTTPError(.badRequest, message: "missing id")
            }
            let limit = request.uri.queryParameters["limit"]
                .flatMap { Int($0) }
                .map { max(1, min(500, $0)) } ?? 80

            let transcript = await MainActor.run { backend.transcript(for: id, limit: limit) }
            return json(try encoder.encode(transcript))
        }

        guarded.get("/github") { request, _ -> Response in
            guard let id = request.uri.queryParameters["id"].map(String.init), !id.isEmpty else {
                throw HTTPError(.badRequest, message: "missing id")
            }
            let thread = await backend.githubThread(for: id)
            return json(try encoder.encode(thread))
        }

        guarded.post("/command") { request, _ -> Response in
            var request = request
            let body = try await request.collectBody(upTo: 64 * 1024)

            let envelope: GatewayCommandEnvelope
            do {
                envelope = try decoder.decode(GatewayCommandEnvelope.self, from: Data(buffer: body))
            } catch {
                throw HTTPError(.badRequest, message: "\(error)")
            }

            if let cached = await ledger.result(for: envelope.commandID) {
                return json(try encoder.encode(cached))
            }

            let result: GatewayCommandResult
            if let refusal = await webRefusal(envelope.command, backend: backend) {
                result = refusal
            } else {
                result = await backend.perform(envelope.command)
            }
            await ledger.record(result, for: envelope.commandID)
            broadcaster?.poke()
            return json(try encoder.encode(result))
        }

        guarded.get("/terminal/stream") { request, _ -> Response in
            try await requireControl(backend)
            guard let id = request.uri.queryParameters["id"].map(String.init), !id.isEmpty else {
                throw HTTPError(.badRequest, message: "missing id")
            }
            guard let output = await backend.terminalOutput(for: id),
                  let initial = await backend.terminalSize(for: id)
            else {
                throw HTTPError(.notFound, message: "no live session")
            }

            let body = ResponseBody { writer in
                func send(_ text: String) async throws {
                    try await writer.write(ByteBuffer(string: text))
                }
                func sizeEvent(_ size: GatewayTerminalSize) -> String {
                    "event: size\ndata: \(size.columns)x\(size.rows)\n\n"
                }

                // An idle terminal writes nothing, so a failed write cannot reveal that the
                // client has gone. Watching the inbound side does.
                try await request.body.consumeWithCancellationOnInboundClose { _ in
                    var shown = initial
                    try await send(sizeEvent(shown))
                    for await chunk in output {
                        guard await backend.remoteAccess.allowControl else { return }
                        if let size = await backend.terminalSize(for: id), size != shown {
                            shown = size
                            try await send(sizeEvent(size))
                        }
                        try await send("data: \(chunk.base64EncodedString())\n\n")
                    }
                    if await !backend.terminalIsRunning(id) {
                        try await send("event: end\ndata: \n\n")
                    }
                }
                try await writer.finish(nil)
            }

            return Response(
                status: .ok,
                headers: [
                    .contentType: "text/event-stream",
                    .cacheControl: "no-cache",
                    .accelBuffering: "no",
                ],
                body: body
            )
        }

        guarded.post("/terminal/input") { request, _ -> Response in
            try await requireControl(backend)
            guard await backend.remoteAccess.allowPrompts else {
                throw HTTPError(.forbidden, message: "remote prompts are off")
            }
            var request = request
            let body = try await request.collectBody(upTo: 256 * 1024)

            guard let input = try? decoder.decode(TerminalInput.self, from: Data(buffer: body)),
                  let data = Data(base64Encoded: input.data)
            else {
                throw HTTPError(.badRequest, message: "expected id and base64 data")
            }
            guard await backend.terminalInput(data, for: input.id) else {
                throw HTTPError(.notFound, message: "no live session")
            }
            return Response(status: .noContent)
        }

        guarded.post("/terminal/resize") { request, _ -> Response in
            try await requireControl(backend)
            var request = request
            let body = try await request.collectBody(upTo: 1024)

            guard let resize = try? decoder.decode(TerminalResize.self, from: Data(buffer: body)) else {
                throw HTTPError(.badRequest, message: "expected id, columns and rows")
            }
            await backend.terminalResize(columns: resize.columns, rows: resize.rows, for: resize.id)
            return Response(status: .noContent)
        }

        guarded.get("/settings") { _, _ -> Response in
            try await requireControl(backend)
            return json(await backend.settingsDocument())
        }

        guarded.post("/settings") { request, _ -> Response in
            try await requireControl(backend)
            var request = request
            let body = try await request.collectBody(upTo: 256 * 1024)

            if let refusal = await backend.applySettings(Data(buffer: body)) {
                throw HTTPError(.badRequest, message: refusal)
            }
            broadcaster?.poke()
            return Response(status: .noContent)
        }

        let mcp = router.group("/mcp").add(middleware: GatewayAuthMiddleware(verifier: verifier))

        mcp.post { request, _ -> Response in
            guard await backend.remoteAccess.allowMCP else {
                throw HTTPError(.notFound)
            }
            guard originIsAllowed(request) else { throw HTTPError(.forbidden) }

            var request = request
            let body = try await request.collectBody(upTo: 256 * 1024)

            guard let reply = await MCPServer.handle(Data(buffer: body), backend: backend, appVersion: appVersion) else {
                return Response(status: .accepted)
            }
            broadcaster?.poke()
            return json(reply)
        }

        mcp.get { _, _ -> Response in
            Response(status: .methodNotAllowed)
        }

        // Static files carry no token, because they hold no data. Every byte of state comes
        // from a guarded /api route.
        if let webRoot {
            // `no-cache` means revalidate, not "never store". Without it Safari applies
            // heuristic caching and can serve a stale client for hours — and an installed
            // home-screen app has no reload button to force the issue.
            let revalidate = CacheControl([
                (.textHtml, [.noCache]),
                (.textJavascript, [.noCache]),
                (.textCss, [.noCache]),
                (.applicationJson, [.noCache]),
            ])
            router.add(
                middleware: FileMiddleware(
                    webRoot.path,
                    cacheControl: revalidate,
                    searchForIndexHtml: true
                )
            )
        }

        return router
    }

    private struct TerminalInput: Decodable {
        var id: String
        var data: String
    }

    private struct TerminalResize: Decodable {
        var id: String
        var columns: Int
        var rows: Int
    }

    /// A terminal is a shell, so it sits behind the same switch as the git commands. Typing
    /// into one is a prompt as well, so the input route checks both switches.
    @MainActor
    static func requireControl(_ backend: any GatewayBackend) throws {
        guard backend.remoteAccess.allowControl else {
            throw HTTPError(.forbidden, message: "remote control is off")
        }
    }

    private static func isPrompt(_ command: GatewayCommand) -> Bool {
        switch command {
        case .sendPrompt, .answerQuestion: return true
        default: return false
        }
    }

    @MainActor
    static func webRefusal(_ command: GatewayCommand, backend: any GatewayBackend) -> GatewayCommandResult? {
        let access = backend.remoteAccess
        let message: String

        if command.requiresControl, !access.allowControl {
            message = "Remote control is off. Turn it on at the Mac, in Settings, Remote."
        } else if isPrompt(command), !access.allowPrompts {
            message = "Prompting from the phone is off. Turn it on at the Mac, in Settings, Remote."
        } else {
            return nil
        }

        return GatewayCommandResult(status: .rejected, message: message, snapshot: backend.snapshot())
    }

    /// A browser sends `Origin`; other MCP clients send none. A page from another host must
    /// not reach the tools, even when it has found the token.
    static func originIsAllowed(_ request: Request) -> Bool {
        guard let origin = request.headers[.origin] else { return true }
        guard let host = URL(string: origin)?.host else { return false }

        let own = request.head.authority.flatMap { URL(string: "http://\($0)")?.host }

        return host == own || host == "localhost" || host == "127.0.0.1"
    }

    static func json(_ data: Data) -> Response {
        Response(
            status: .ok,
            headers: [.contentType: "application/json"],
            body: .init(byteBuffer: ByteBuffer(data: data))
        )
    }
}
