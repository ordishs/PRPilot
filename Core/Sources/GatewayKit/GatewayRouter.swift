import Foundation
import Hummingbird
import HTTPTypes
import NIOCore

struct GatewayAuthMiddleware: RouterMiddleware {
    typealias Context = BasicRequestContext

    static let streamPath = "/api/events"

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

        // `EventSource` cannot set a request header, so the stream route — and only the
        // stream route — accepts the token as a query parameter. A token in a query string
        // lands in logs and history, so it is tolerated where it cannot be avoided and
        // nowhere else.
        if lowered["authorization"] == nil,
           request.uri.path == Self.streamPath,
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

        let mcp = router.group("/mcp").add(middleware: GatewayAuthMiddleware(verifier: verifier))

        mcp.post { request, _ -> Response in
            guard await MainActor.run(body: { backend.snapshot().access.allowMCP }) else {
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

    @MainActor
    static func webRefusal(_ command: GatewayCommand, backend: any GatewayBackend) -> GatewayCommandResult? {
        let snapshot = backend.snapshot()
        let message: String

        if command.requiresControl, !snapshot.access.allowControl {
            message = "Remote control is off. Turn it on at the Mac, in Settings, Remote."
        } else if case .sendPrompt = command, !snapshot.access.allowPrompts {
            message = "Prompting from the phone is off. Turn it on at the Mac, in Settings, Remote."
        } else {
            return nil
        }

        return GatewayCommandResult(status: .rejected, message: message, snapshot: snapshot)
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
