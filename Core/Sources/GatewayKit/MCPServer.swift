import Foundation

/// The Model Context Protocol over Streamable HTTP, without sessions or streams. Each POST
/// carries one JSON-RPC message and gets one JSON answer, so the server holds no state.
///
/// Every action tool builds a `GatewayCommand`, so an agent runs the same code as the web
/// client and the two cannot drift apart.
enum MCPServer {
    static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    struct Parameter: Sendable {
        var name: String
        var type: String
        var help: String
        var required: Bool
        var key: String?
    }

    struct CommandTool: Sendable {
        var name: String
        var command: String
        var help: String
        var parameters: [Parameter]
    }

    private static func text(_ name: String, _ help: String, required: Bool = true) -> Parameter {
        Parameter(name: name, type: "string", help: help, required: required)
    }

    private static func flag(_ name: String, _ help: String, required: Bool = true, key: String? = nil) -> Parameter {
        Parameter(name: name, type: "boolean", help: help, required: required, key: key)
    }

    private static func list(_ name: String, _ help: String) -> Parameter {
        Parameter(name: name, type: "array", help: help, required: true)
    }

    private static let id = text("id", "Item id, from list_items")
    private static let sessionID = text("id", "Item id, from list_items, or coordinator for the coordinator agent")

    private static func onItem(_ name: String, _ command: String, _ help: String) -> CommandTool {
        CommandTool(name: name, command: command, help: help, parameters: [id])
    }

    private static func bare(_ name: String, _ command: String, _ help: String) -> CommandTool {
        CommandTool(name: name, command: command, help: help, parameters: [])
    }

    static let commandTools: [CommandTool] = [
        bare("refresh_all", "refreshAll", "Run discovery again and refresh every open item."),
        onItem("refresh_item", "refreshItem", "Refresh one item from GitHub and check its worktree."),
        CommandTool(name: "add_pr", command: "addPR", help: "Add a pull request by URL.", parameters: [text("url", "GitHub pull request URL")]),
        CommandTool(name: "add_issue", command: "addIssue", help: "Add an issue by URL.", parameters: [text("url", "GitHub issue URL")]),
        CommandTool(
            name: "create_task", command: "createTask",
            help: "Create a task on a new branch of a registered repository and start its agent.",
            parameters: [text("repo", "Repository identity, from list_repos"), text("branch", "New branch name")]
        ),
        CommandTool(
            name: "start_session", command: "startSession",
            help: "Start the agent session for an item. This starts a review of a pull request.",
            parameters: [id, flag("fresh", "End the current conversation and start a new one", required: false, key: "forceFresh")]
        ),
        onItem("clear_session", "clearSession", "End the session and start a new one. The old conversation cannot be resumed."),
        CommandTool(name: "send_prompt", command: "sendPrompt", help: "Type a prompt into a live agent session.", parameters: [sessionID, text("text", "The prompt")]),
        CommandTool(name: "set_agent", command: "setAgent", help: "Choose the agent for an item. Omit agent to follow the default.", parameters: [id, text("agent", "claudeCode, codex or pi", required: false)]),
        onItem("hand_over", "handOver", "Hand a blocked item to the failover agent with a handover note."),
        onItem("run_step", "runStep", "Run the next-up step of an item, from get_next_up."),
        onItem("rebase", "rebase", "Rebase the item's branch on its base branch."),
        onItem("continue_rebase", "continueRebase", "Continue a rebase after you resolve its conflicts."),
        onItem("abort_rebase", "abortRebase", "Abort a rebase."),
        onItem("push", "push", "Push the item's branch. Uses --force-with-lease when the branch was rebased."),
        onItem("discard_local_changes", "discardLocalChanges", "Permanently delete all uncommitted changes in the worktree."),
        CommandTool(
            name: "remove_item", command: "removeItem",
            help: "Remove an item and delete its worktree. Permanent.",
            parameters: [id, flag("force", "Also delete a worktree with uncommitted changes", required: false)]
        ),
        CommandTool(name: "set_disabled", command: "setDisabled", help: "Disable or enable an item.", parameters: [id, flag("disabled", "True to disable")]),
        CommandTool(name: "set_label", command: "setLabel", help: "Set the label of an item. Omit label to clear it.", parameters: [id, text("label", "Label text", required: false)]),
        CommandTool(name: "set_issue_status", command: "setIssueStatus", help: "Set the status of an issue. Omit status for automatic.", parameters: [id, text("status", "new, inReview, reviewed, onHold or done", required: false)]),
        onItem("clear_agent_badge", "clearWaiting", "Mark the agent's last turn as answered."),
        onItem("clear_author_badge", "markAuthorUpdateSeen", "Mark the author's update as seen."),
        onItem("clear_reviewer_badge", "markReviewerUpdateSeen", "Mark the reviewer's update as seen."),
        onItem("clear_limit_badge", "clearAgentLimit", "Clear the usage limit badge and resume."),
        CommandTool(name: "set_auto", command: "setAuto", help: "Turn coordinator AUTO mode on or off.", parameters: [flag("enabled", "True for on")]),
        bare("start_coordinator", "startCoordinator", "Start the read-only coordinator agent."),
        bare("stop_coordinator", "stopCoordinator", "Stop the coordinator agent."),
        CommandTool(name: "register_clone", command: "registerClone", help: "Register a local clone on the Mac.", parameters: [text("path", "Absolute path of the clone")]),
        CommandTool(name: "remove_repo", command: "removeRepo", help: "Remove a registered clone. Its files stay.", parameters: [text("repo", "Repository identity")]),
        bare("prune_worktrees", "pruneWorktrees", "Delete managed worktrees that no item uses."),
        CommandTool(
            name: "answer_question", command: "answerQuestion",
            help: "Answer a question the agent asked before it stopped. get_item lists them.",
            parameters: [id, text("question", "The question, word for word"), list("choices", "Option labels")]
        ),
        CommandTool(name: "dismiss_question", command: "dismissQuestion", help: "Drop a question without an answer.", parameters: [id, text("question", "The question, word for word")]),
        onItem("restart_session", "restartSession", "Restart the agent process of an item."),
        onItem("mark_opened", "markOpened", "Record that the user looked at an item."),
        CommandTool(name: "set_sort", command: "setSort", help: "Set the sidebar order.", parameters: [text("sort", "recent, byStatus, byAuthor or byNumber")]),
        CommandTool(name: "set_hide_parked", command: "setHideParked", help: "Hide or show parked pull requests.", parameters: [flag("enabled", "True to hide")]),
    ]

    private struct ReadTool {
        var name: String
        var help: String
        var parameters: [Parameter]
    }

    private static let readTools: [ReadTool] = [
        ReadTool(name: "list_items", help: "List every pull request, issue and task with its state and badges.", parameters: []),
        ReadTool(name: "get_item", help: "Get all the detail of one item.", parameters: [id]),
        ReadTool(
            name: "get_transcript",
            help: "Get the recent agent conversation of an item, review verdicts included.",
            parameters: [sessionID, Parameter(name: "limit", type: "integer", help: "Turns, 1 to 500", required: false)]
        ),
        ReadTool(name: "get_github_thread", help: "Get the description and discussion of an item from GitHub.", parameters: [id]),
        ReadTool(name: "get_next_up", help: "Get the ranked list of items that need action, and the AUTO log.", parameters: []),
        ReadTool(name: "list_repos", help: "List the registered repositories.", parameters: []),
        ReadTool(name: "get_settings", help: "Get every setting.", parameters: []),
    ]

    private static let updateSettings = ReadTool(
        name: "update_settings",
        help: "Change settings. Takes an object of the keys that get_settings returns. The Mac's remote access switches cannot be changed.",
        parameters: [Parameter(name: "changes", type: "object", help: "Keys and their new values", required: true)]
    )

    /// Not a `CommandTool`: a key has no command, and it goes where the web terminal types.
    private static let sendKeys = ReadTool(
        name: "send_keys",
        help: "Press keys in the terminal of a live agent, for example to interrupt it or to pick from a menu. "
            + "Needs the Mac's switch for prompts.",
        parameters: [
            sessionID,
            list("keys", "Keys in order: escape, enter, tab, shift-tab, up, down, left, right, backspace, space, ctrl-a to ctrl-z, or one character"),
        ]
    )

    private static let namedKeys: [String: String] = [
        "escape": "\u{1b}", "enter": "\r", "tab": "\t", "shift-tab": "\u{1b}[Z", "space": " ",
        "up": "\u{1b}[A", "down": "\u{1b}[B", "right": "\u{1b}[C", "left": "\u{1b}[D",
        "backspace": "\u{7f}",
    ]

    static func bytes(forKey key: String) -> Data? {
        if key.count == 1 { return Data(key.utf8) }

        let name = key.lowercased()
        if let sequence = namedKeys[name] { return Data(sequence.utf8) }

        guard name.hasPrefix("ctrl-"), name.utf8.count == 6, let letter = name.utf8.last,
              (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(letter)
        else { return nil }
        return Data([letter & 0x1f])
    }

    private struct RPCError: Error {
        var code: Int
        var message: String
    }

    private struct ToolFailure: Error {
        var message: String
    }

    /// Returns nil for a notification, which takes no answer.
    @MainActor
    static func handle(_ data: Data, backend: any GatewayBackend, appVersion: String) async -> Data? {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return envelope(id: nil, error: RPCError(code: -32700, message: "parse error"))
        }
        guard let method = message["method"] as? String else {
            return envelope(id: message["id"], error: RPCError(code: -32600, message: "invalid request"))
        }
        guard let requestID = message["id"] else { return nil }

        let params = message["params"] as? [String: Any] ?? [:]

        do {
            let result: [String: Any]
            switch method {
            case "initialize":
                let asked = params["protocolVersion"] as? String ?? ""
                result = [
                    "protocolVersion": protocolVersions.contains(asked) ? asked : protocolVersions[0],
                    "capabilities": ["tools": [String: Any]()],
                    "serverInfo": ["name": "prpilot", "version": appVersion],
                    "instructions": "PR Pilot queues pull requests, issues and tasks and runs a coding agent on each. "
                        + "Call list_items or get_next_up first. Use start_session, send_prompt and get_transcript to run a review.",
                ]
            case "ping":
                result = [:]
            case "tools/list":
                result = ["tools": toolList()]
            case "tools/call":
                result = try await callTool(params, backend: backend)
            default:
                throw RPCError(code: -32601, message: "method not found: \(method)")
            }
            return serialize(["jsonrpc": "2.0", "id": requestID, "result": result])
        } catch let error as RPCError {
            return envelope(id: requestID, error: error)
        } catch {
            return envelope(id: requestID, error: RPCError(code: -32603, message: "\(error)"))
        }
    }

    private static func toolList() -> [[String: Any]] {
        let all = readTools.map { ($0.name, $0.help, $0.parameters) }
            + commandTools.map { ($0.name, $0.help, $0.parameters) }
            + [updateSettings, sendKeys].map { ($0.name, $0.help, $0.parameters) }

        return all.map { name, help, parameters in
            var properties: [String: Any] = [:]
            for parameter in parameters {
                var schema: [String: Any] = ["type": parameter.type, "description": parameter.help]
                if parameter.type == "array" {
                    schema["items"] = ["type": "string"]
                }
                properties[parameter.name] = schema
            }
            return [
                "name": name,
                "description": help,
                "inputSchema": [
                    "type": "object",
                    "properties": properties,
                    "required": parameters.filter(\.required).map(\.name),
                ] as [String: Any],
            ]
        }
    }

    @MainActor
    private static func callTool(_ params: [String: Any], backend: any GatewayBackend) async throws -> [String: Any] {
        let name = params["name"] as? String ?? ""
        let arguments = params["arguments"] as? [String: Any] ?? [:]

        do {
            if let tool = commandTools.first(where: { $0.name == name }) {
                return try await run(tool, arguments: arguments, backend: backend)
            }
            if let tool = readTools.first(where: { $0.name == name }) {
                try require(tool.parameters, in: arguments)
                return try await read(name, arguments: arguments, backend: backend)
            }
            if name == updateSettings.name {
                try require(updateSettings.parameters, in: arguments)
                return try await apply(arguments["changes"], backend: backend)
            }
            if name == sendKeys.name {
                try require(sendKeys.parameters, in: arguments)
                return try press(arguments["keys"], in: arguments["id"], backend: backend)
            }
        } catch let failure as ToolFailure {
            return content(failure.message, isError: true)
        }

        throw RPCError(code: -32602, message: "unknown tool: \(name)")
    }

    @MainActor
    private static func apply(_ changes: Any?, backend: any GatewayBackend) async throws -> [String: Any] {
        guard let changes = changes as? [String: Any] else {
            throw ToolFailure(message: "changes must be an object")
        }
        let patch = try JSONSerialization.data(withJSONObject: changes)

        if let refusal = await backend.applySettings(patch) {
            return content(refusal, isError: true)
        }
        return content("done")
    }

    @MainActor
    private static func press(_ keys: Any?, in id: Any?, backend: any GatewayBackend) throws -> [String: Any] {
        guard backend.remoteAccess.allowPrompts else {
            throw ToolFailure(message: "Remote prompts are off. Turn them on at the Mac, in Settings, Remote.")
        }
        guard let id = id as? String, let keys = keys as? [String], !keys.isEmpty else {
            throw ToolFailure(message: "id must be a string and keys a list of key names")
        }

        var input = Data()
        for key in keys {
            guard let bytes = bytes(forKey: key) else { throw ToolFailure(message: "unknown key: \(key)") }
            input.append(bytes)
        }

        guard backend.terminalInput(input, for: id) else {
            throw ToolFailure(message: "no live session: \(id)")
        }
        return content("done")
    }

    private static func require(_ parameters: [Parameter], in arguments: [String: Any]) throws {
        let missing = parameters.filter { $0.required && arguments[$0.name] == nil }.map(\.name)

        if !missing.isEmpty {
            throw ToolFailure(message: "missing argument: \(missing.joined(separator: ", "))")
        }
    }

    @MainActor
    private static func run(
        _ tool: CommandTool,
        arguments: [String: Any],
        backend: any GatewayBackend
    ) async throws -> [String: Any] {
        try require(tool.parameters, in: arguments)

        var payload: [String: Any] = ["type": tool.command]
        for parameter in tool.parameters {
            if let value = arguments[parameter.name] {
                payload[parameter.key ?? parameter.name] = value
            }
        }

        let command: GatewayCommand
        do {
            command = try JSONDecoder().decode(
                GatewayCommand.self,
                from: JSONSerialization.data(withJSONObject: payload)
            )
        } catch {
            throw ToolFailure(message: "invalid arguments for \(tool.name): \(error)")
        }

        let result = await backend.perform(command)

        guard result.status == .accepted else {
            return content(result.message ?? "rejected", isError: true)
        }
        return content(result.message ?? "done")
    }

    @MainActor
    private static func read(
        _ name: String,
        arguments: [String: Any],
        backend: any GatewayBackend
    ) async throws -> [String: Any] {
        let id = arguments["id"] as? String ?? ""

        switch name {
        case "list_items":
            let items = backend.snapshot().sections.flatMap { section in
                section.items.map { ItemSummary(section: section.kind.rawValue, item: $0) }
            }
            return content(try encode(items))
        case "get_item":
            guard let item = backend.snapshot().sections.flatMap(\.items).first(where: { $0.id == id }) else {
                throw ToolFailure(message: "no such item: \(id)")
            }
            return content(try encode(item))
        case "get_transcript":
            let limit = max(1, min(500, arguments["limit"] as? Int ?? 80))
            return content(try encode(backend.transcript(for: id, limit: limit)))
        case "get_github_thread":
            let thread = await backend.githubThread(for: id)
            return content(try encode(thread))
        case "get_settings":
            return content(String(decoding: backend.settingsDocument(), as: UTF8.self))
        case "get_next_up":
            return content(try encode(backend.snapshot().workspace))
        default:
            return content(try encode(backend.snapshot().workspace.repos))
        }
    }

    private struct ItemSummary: Encodable {
        var id: String
        var section: String
        var kind: String
        var title: String
        var url: String?
        var author: String?
        var agentStatus: String?
        var badges: [String]
        var disabled: Bool

        init(section: String, item: GatewayItem) {
            self.id = item.id
            self.section = section
            self.kind = item.kind.rawValue
            self.title = item.title
            self.url = item.url
            self.author = item.author
            self.agentStatus = item.agent?.status
            self.badges = item.badges.map(\.text)
            self.disabled = item.isDisabled
        }
    }

    private static func encode(_ value: some Encodable) throws -> String {
        let encoder = GatewayCoding.encoder
        encoder.outputFormatting.insert(.withoutEscapingSlashes)
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func content(_ text: String, isError: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    private static func envelope(id: Any?, error: RPCError) -> Data {
        serialize([
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "error": ["code": error.code, "message": error.message] as [String: Any],
        ])
    }

    private static func serialize(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
    }
}
