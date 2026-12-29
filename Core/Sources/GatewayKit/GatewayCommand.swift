import Foundation

/// Every command the web client and the MCP server can send.
///
/// The cases that rewrite git history, run an agent unattended or delete files report
/// `requiresControl`, and the web client may send them only when the Mac allows it.
public enum GatewayCommand: Codable, Sendable, Hashable {
    case refreshAll
    case refreshItem(id: String)
    case markAuthorUpdateSeen(id: String)
    case markReviewerUpdateSeen(id: String)
    case clearWaiting(id: String)
    case setPane(id: String, pane: String)
    case startSession(id: String, forceFresh: Bool)
    case clearSession(id: String)
    case clearAgentLimit(id: String)
    case handOver(id: String)
    case addPR(url: String)
    case addIssue(url: String)
    case setIssueStatus(id: String, status: String?)
    case setLabel(id: String, label: String?)
    case setDisabled(id: String, disabled: Bool)
    case setAgent(id: String, agent: String?)
    case removeItem(id: String, force: Bool = false)
    /// Type a line into the running agent, as if at the keyboard.
    case sendPrompt(id: String, text: String)
    case rebase(id: String)
    case continueRebase(id: String)
    case abortRebase(id: String)
    case push(id: String)
    case discardLocalChanges(id: String)
    case createTask(repo: String, branch: String)
    case registerClone(path: String)
    case removeRepo(repo: String)
    case pruneWorktrees
    case runStep(id: String)
    case setAuto(enabled: Bool)
    case startCoordinator
    case stopCoordinator
    case setSort(sort: String)
    case setHideParked(enabled: Bool)
    case answerQuestion(id: String, question: String, choices: [String])
    case dismissQuestion(id: String, question: String)
    case markOpened(id: String)
    case setSectionCollapsed(section: String, enabled: Bool)
    case restartSession(id: String)

    public var requiresControl: Bool {
        switch self {
        case .rebase, .continueRebase, .abortRebase, .push, .discardLocalChanges, .createTask,
             .registerClone, .removeRepo, .pruneWorktrees, .runStep, .setAuto, .startCoordinator:
            return true
        case .removeItem(_, let force):
            return force
        default:
            return false
        }
    }

    /// The item the command acts on, or nil for a command that names none.
    public var itemID: String? {
        switch self {
        case .refreshItem(let id), .markAuthorUpdateSeen(let id), .markReviewerUpdateSeen(let id),
             .clearWaiting(let id), .setPane(let id, _), .startSession(let id, _), .clearSession(let id),
             .clearAgentLimit(let id), .handOver(let id), .setIssueStatus(let id, _), .setLabel(let id, _),
             .setDisabled(let id, _), .setAgent(let id, _), .removeItem(let id, _), .sendPrompt(let id, _),
             .rebase(let id), .continueRebase(let id), .abortRebase(let id), .push(let id),
             .discardLocalChanges(let id), .runStep(let id), .answerQuestion(let id, _, _),
             .dismissQuestion(let id, _), .markOpened(let id), .restartSession(let id):
            return id
        case .refreshAll, .addPR, .addIssue, .createTask, .registerClone, .removeRepo, .pruneWorktrees,
             .setAuto, .startCoordinator, .stopCoordinator, .setSort, .setHideParked, .setSectionCollapsed:
            return nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, id, url, pane, status, label, disabled, forceFresh, text, agent
        case force, repo, branch, path, enabled, sort, question, choices, section
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)

        func string(_ key: CodingKeys) throws -> String { try c.decode(String.self, forKey: key) }
        func optional(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
        func bool(_ key: CodingKeys) throws -> Bool { try c.decode(Bool.self, forKey: key) }
        func flag(_ key: CodingKeys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: key) ?? false }
        func id() throws -> String { try string(.id) }

        switch type {
        case "refreshAll": self = .refreshAll
        case "refreshItem": self = .refreshItem(id: try id())
        case "markAuthorUpdateSeen": self = .markAuthorUpdateSeen(id: try id())
        case "markReviewerUpdateSeen": self = .markReviewerUpdateSeen(id: try id())
        case "clearWaiting": self = .clearWaiting(id: try id())
        case "setPane": self = .setPane(id: try id(), pane: try string(.pane))
        case "startSession": self = .startSession(id: try id(), forceFresh: try flag(.forceFresh))
        case "clearSession": self = .clearSession(id: try id())
        case "clearAgentLimit": self = .clearAgentLimit(id: try id())
        case "handOver": self = .handOver(id: try id())
        case "addPR": self = .addPR(url: try string(.url))
        case "addIssue": self = .addIssue(url: try string(.url))
        case "setIssueStatus": self = .setIssueStatus(id: try id(), status: try optional(.status))
        case "setLabel": self = .setLabel(id: try id(), label: try optional(.label))
        case "setDisabled": self = .setDisabled(id: try id(), disabled: try bool(.disabled))
        case "setAgent": self = .setAgent(id: try id(), agent: try optional(.agent))
        case "removeItem": self = .removeItem(id: try id(), force: try flag(.force))
        case "sendPrompt": self = .sendPrompt(id: try id(), text: try string(.text))
        case "rebase": self = .rebase(id: try id())
        case "continueRebase": self = .continueRebase(id: try id())
        case "abortRebase": self = .abortRebase(id: try id())
        case "push": self = .push(id: try id())
        case "discardLocalChanges": self = .discardLocalChanges(id: try id())
        case "createTask": self = .createTask(repo: try string(.repo), branch: try string(.branch))
        case "registerClone": self = .registerClone(path: try string(.path))
        case "removeRepo": self = .removeRepo(repo: try string(.repo))
        case "pruneWorktrees": self = .pruneWorktrees
        case "runStep": self = .runStep(id: try id())
        case "setAuto": self = .setAuto(enabled: try bool(.enabled))
        case "startCoordinator": self = .startCoordinator
        case "stopCoordinator": self = .stopCoordinator
        case "setSort": self = .setSort(sort: try string(.sort))
        case "setHideParked": self = .setHideParked(enabled: try bool(.enabled))
        case "answerQuestion":
            self = .answerQuestion(
                id: try id(),
                question: try string(.question),
                choices: try c.decode([String].self, forKey: .choices)
            )
        case "dismissQuestion": self = .dismissQuestion(id: try id(), question: try string(.question))
        case "markOpened": self = .markOpened(id: try id())
        case "setSectionCollapsed":
            self = .setSectionCollapsed(section: try string(.section), enabled: try bool(.enabled))
        case "restartSession": self = .restartSession(id: try id())
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: c,
                debugDescription: "unknown command type \(type)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)

        func type(_ name: String) throws { try c.encode(name, forKey: .type) }
        func item(_ name: String, _ id: String) throws {
            try type(name)
            try c.encode(id, forKey: .id)
        }

        switch self {
        case .refreshAll: try type("refreshAll")
        case .refreshItem(let id): try item("refreshItem", id)
        case .markAuthorUpdateSeen(let id): try item("markAuthorUpdateSeen", id)
        case .markReviewerUpdateSeen(let id): try item("markReviewerUpdateSeen", id)
        case .clearWaiting(let id): try item("clearWaiting", id)
        case .setPane(let id, let pane):
            try item("setPane", id)
            try c.encode(pane, forKey: .pane)
        case .startSession(let id, let forceFresh):
            try item("startSession", id)
            try c.encode(forceFresh, forKey: .forceFresh)
        case .clearSession(let id): try item("clearSession", id)
        case .clearAgentLimit(let id): try item("clearAgentLimit", id)
        case .handOver(let id): try item("handOver", id)
        case .addPR(let url):
            try type("addPR")
            try c.encode(url, forKey: .url)
        case .addIssue(let url):
            try type("addIssue")
            try c.encode(url, forKey: .url)
        case .setIssueStatus(let id, let status):
            try item("setIssueStatus", id)
            try c.encodeIfPresent(status, forKey: .status)
        case .setLabel(let id, let label):
            try item("setLabel", id)
            try c.encodeIfPresent(label, forKey: .label)
        case .setDisabled(let id, let disabled):
            try item("setDisabled", id)
            try c.encode(disabled, forKey: .disabled)
        case .setAgent(let id, let agent):
            try item("setAgent", id)
            try c.encodeIfPresent(agent, forKey: .agent)
        case .removeItem(let id, let force):
            try item("removeItem", id)
            try c.encode(force, forKey: .force)
        case .sendPrompt(let id, let text):
            try item("sendPrompt", id)
            try c.encode(text, forKey: .text)
        case .rebase(let id): try item("rebase", id)
        case .continueRebase(let id): try item("continueRebase", id)
        case .abortRebase(let id): try item("abortRebase", id)
        case .push(let id): try item("push", id)
        case .discardLocalChanges(let id): try item("discardLocalChanges", id)
        case .createTask(let repo, let branch):
            try type("createTask")
            try c.encode(repo, forKey: .repo)
            try c.encode(branch, forKey: .branch)
        case .registerClone(let path):
            try type("registerClone")
            try c.encode(path, forKey: .path)
        case .removeRepo(let repo):
            try type("removeRepo")
            try c.encode(repo, forKey: .repo)
        case .pruneWorktrees: try type("pruneWorktrees")
        case .runStep(let id): try item("runStep", id)
        case .setAuto(let enabled):
            try type("setAuto")
            try c.encode(enabled, forKey: .enabled)
        case .startCoordinator: try type("startCoordinator")
        case .stopCoordinator: try type("stopCoordinator")
        case .setSort(let sort):
            try type("setSort")
            try c.encode(sort, forKey: .sort)
        case .setHideParked(let enabled):
            try type("setHideParked")
            try c.encode(enabled, forKey: .enabled)
        case .answerQuestion(let id, let question, let choices):
            try item("answerQuestion", id)
            try c.encode(question, forKey: .question)
            try c.encode(choices, forKey: .choices)
        case .dismissQuestion(let id, let question):
            try item("dismissQuestion", id)
            try c.encode(question, forKey: .question)
        case .markOpened(let id): try item("markOpened", id)
        case .setSectionCollapsed(let section, let enabled):
            try type("setSectionCollapsed")
            try c.encode(section, forKey: .section)
            try c.encode(enabled, forKey: .enabled)
        case .restartSession(let id): try item("restartSession", id)
        }
    }
}

public struct GatewayCommandEnvelope: Codable, Sendable, Equatable {
    public var commandID: String
    public var command: GatewayCommand

    public init(commandID: String, command: GatewayCommand) {
        self.commandID = commandID
        self.command = command
    }
}

public struct GatewayCommandResult: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable, Equatable {
        case accepted
        case rejected
    }

    public var status: Status
    public var message: String?
    public var snapshot: GatewaySnapshot

    public init(status: Status, message: String? = nil, snapshot: GatewaySnapshot) {
        self.status = status
        self.message = message
        self.snapshot = snapshot
    }
}
