import Foundation

public struct Settings: Codable, Sendable, Equatable {
    public var managedRoot: String
    public var reviewRequestQueries: [DiscoveryQuery]
    public var myPRQueries: [DiscoveryQuery]
    public var reviewRequestsEnabled: Bool
    public var myPRsEnabled: Bool
    public var pollIntervalSeconds: Int
    public var ghPath: String?
    public var gitPath: String?
    public var claudePath: String?
    public var claudeLaunchArgs: String
    public var claudeEnv: String
    /// Agent used by a work item that has made no explicit choice of its own.
    public var defaultAgent: AgentKind
    /// Path to the `pi` executable. Nil means resolve it from the shell, the same convention as
    /// `ghPath`, `gitPath` and `claudePath`. `LoginShellResolver` runs an interactive login
    /// shell, so a version-manager PATH set in `.zshrc` is found without help.
    public var piPath: String?
    public var piLaunchArgs: String
    public var piEnv: String
    /// Path to the `codex` executable. Same convention as `piPath`: nil means resolve it from
    /// the login shell.
    public var codexPath: String?
    public var codexLaunchArgs: String
    public var codexEnv: String
    /// Whether a limit stop switches the item to another agent on its own, or only offers to.
    public var agentFailover: AgentFailoverMode
    /// Agent an item moves to when its own hits a limit. Ignored when it equals the blocked
    /// agent — an account cannot rescue itself.
    public var failoverAgent: AgentKind
    /// Percentage of an agent's allowance at which PR Pilot warns. codex reports what it has
    /// spent on every turn, so the warning arrives while the agent is still working rather
    /// than after it has stopped.
    public var usageWarningPercent: Int
    public var autoLoad: Bool
    public var notificationsEnabled: Bool
    public var diffMode: DiffMode
    public var diffIgnoreWhitespace: Bool
    public var sidebarSort: SidebarSort
    public var issueQueries: [DiscoveryQuery]
    public var issuesEnabled: Bool
    public var myWorkCollapsed: Bool
    public var reviewsCollapsed: Bool
    public var issuesCollapsed: Bool
    public var appearance: Appearance
    /// First prompt of a review session. The user owns it because what `/review` does is
    /// decided upstream and has changed under us before.
    public var reviewPromptTemplate: String
    /// First prompt of an issue session.
    public var issuePromptTemplate: String
    /// First prompt of a pi review session. Separate from the Claude Code template because
    /// `/review` is a Claude Code slash command with no pi equivalent.
    public var piReviewPromptTemplate: String
    /// First prompt of a pi issue session.
    public var piIssuePromptTemplate: String
    /// First prompt of a codex review session. codex has no `/review` command either, so this
    /// is prose for the same reason as the pi template.
    public var codexReviewPromptTemplate: String
    /// First prompt of a codex issue session.
    public var codexIssuePromptTemplate: String
    /// Live `claude` child processes allowed at once. Each costs roughly 550 MB, so an
    /// uncapped one-per-item spread exhausts swap on a large work list.
    public var maxLiveAgentSessions: Int
    /// Live web views allowed at once. Each holds its own WebContent process.
    public var maxLiveWebViews: Int
    /// Hides PRs you approved that have gone quiet — see `isParkedReview`. A standing
    /// preference rather than momentary triage, so unlike the other filter pills it is
    /// stored and survives a restart.
    public var hideParked: Bool

    /// How long a quiet agent session still counts as mid-turn, in minutes.
    ///
    /// An agent inside a long tool call writes nothing, so the app cannot tell it apart from
    /// one parked for hours except by how long the silence has lasted. Raise it if your
    /// reviews run long tool calls; lower it to make the session cap bite sooner.
    public var idleSessionProtectionMinutes: Int

    /// Whether the remote gateway listens. Off by default — a listener nobody asked for is
    /// a listener nobody is watching.
    public var gatewayEnabled: Bool
    /// Port the gateway binds.
    public var gatewayPort: Int
    /// Which interface the gateway listens on. Loopback unless a reverse proxy on another
    /// tailnet node needs to reach it.
    public var gatewayBindScope: GatewayBindScope
    /// Whether the remote client may type into a running agent.
    ///
    /// Off by default, and deliberately separate from the gateway toggle. Reading the queue
    /// is a different risk from driving an agent that runs with permissions skipped: with
    /// this on, whoever holds the token can tell Claude to do anything in your worktrees.
    public var gatewayAllowPrompts: Bool
    /// Whether the web client may open an agent terminal and run git or destructive commands.
    public var gatewayAllowControl: Bool
    /// Whether the MCP endpoint answers. An agent that connects can do everything the app
    /// can, including delete uncommitted work.
    public var gatewayMCPEnabled: Bool
    /// Whether the coordinator starts the next step itself. Off by default: it notifies and
    /// offers the step instead.
    public var coordinatorAuto: Bool
    /// First prompt of a fix session for failing CI. Placeholders: the usual ones, `{checks}`
    /// and `{base}`.
    public var ciFixPromptTemplate: String
    /// First prompt of a fix session for requested changes and open review threads.
    public var changesFixPromptTemplate: String
    /// First prompt of a fix session for a merge conflict.
    public var conflictFixPromptTemplate: String
    /// First prompt of the coordinator agent.
    public var coordinatorPromptTemplate: String

    private enum LegacyKeys: String, CodingKey {
        case discoveryQueries
        case sidebarGrouping
    }

    /// Spelled out rather than synthesised, because `maxLiveAgentSessions` must keep the
    /// key it shipped under. The property was renamed when the session layer stopped being
    /// Claude-specific; the stored JSON was not, so a synthesised key would silently reset
    /// every existing user's cap to the default.
    enum CodingKeys: String, CodingKey {
        case managedRoot
        case reviewRequestQueries
        case myPRQueries
        case reviewRequestsEnabled
        case myPRsEnabled
        case pollIntervalSeconds
        case ghPath
        case gitPath
        case claudePath
        case claudeLaunchArgs
        case claudeEnv
        case defaultAgent
        case piPath
        case piLaunchArgs
        case piEnv
        case piReviewPromptTemplate
        case piIssuePromptTemplate
        case codexPath
        case codexLaunchArgs
        case codexEnv
        case agentFailover
        case failoverAgent
        case usageWarningPercent
        case codexReviewPromptTemplate
        case codexIssuePromptTemplate
        case autoLoad
        case notificationsEnabled
        case diffMode
        case diffIgnoreWhitespace
        case sidebarSort
        case issueQueries
        case issuesEnabled
        case myWorkCollapsed
        case reviewsCollapsed
        case issuesCollapsed
        case appearance
        case reviewPromptTemplate
        case issuePromptTemplate
        case maxLiveAgentSessions = "maxLiveClaudeSessions"
        case maxLiveWebViews
        case idleSessionProtectionMinutes
        case hideParked
        case gatewayEnabled
        case gatewayPort
        case gatewayBindScope
        case gatewayAllowPrompts
        case gatewayAllowControl
        case gatewayMCPEnabled
        case coordinatorAuto
        case ciFixPromptTemplate
        case changesFixPromptTemplate
        case conflictFixPromptTemplate
        case coordinatorPromptTemplate
    }

    public init(
        managedRoot: String,
        reviewRequestQueries: [DiscoveryQuery],
        myPRQueries: [DiscoveryQuery],
        reviewRequestsEnabled: Bool = true,
        myPRsEnabled: Bool = true,
        issueQueries: [DiscoveryQuery] = Settings.defaultIssueQueries,
        issuesEnabled: Bool = true,
        pollIntervalSeconds: Int,
        ghPath: String? = nil,
        gitPath: String? = nil,
        claudePath: String? = nil,
        claudeLaunchArgs: String = "",
        claudeEnv: String = "",
        defaultAgent: AgentKind = .claudeCode,
        piPath: String? = nil,
        piLaunchArgs: String = "",
        piEnv: String = "",
        codexPath: String? = nil,
        codexLaunchArgs: String = "",
        codexEnv: String = "",
        agentFailover: AgentFailoverMode = .manual,
        failoverAgent: AgentKind = .codex,
        usageWarningPercent: Int = SessionDefaults.usageWarningPercent,
        autoLoad: Bool = false,
        notificationsEnabled: Bool,
        diffMode: DiffMode,
        diffIgnoreWhitespace: Bool,
        sidebarSort: SidebarSort = .recent,
        myWorkCollapsed: Bool = false,
        reviewsCollapsed: Bool = false,
        issuesCollapsed: Bool = false,
        appearance: Appearance = .system,
        reviewPromptTemplate: String = Settings.defaultReviewPromptTemplate,
        issuePromptTemplate: String = Settings.defaultIssuePromptTemplate,
        piReviewPromptTemplate: String = Settings.defaultPiReviewPromptTemplate,
        piIssuePromptTemplate: String = Settings.defaultPiIssuePromptTemplate,
        codexReviewPromptTemplate: String = Settings.defaultCodexReviewPromptTemplate,
        codexIssuePromptTemplate: String = Settings.defaultCodexIssuePromptTemplate,
        maxLiveAgentSessions: Int = 5,
        maxLiveWebViews: Int = 8,
        idleSessionProtectionMinutes: Int = SessionDefaults.idleProtectionMinutes,
        hideParked: Bool = false,
        gatewayEnabled: Bool = false,
        gatewayPort: Int = 8776,
        gatewayBindScope: GatewayBindScope = .loopback,
        gatewayAllowPrompts: Bool = false,
        gatewayAllowControl: Bool = false,
        gatewayMCPEnabled: Bool = false,
        coordinatorAuto: Bool = false,
        ciFixPromptTemplate: String = Settings.defaultCIFixPromptTemplate,
        changesFixPromptTemplate: String = Settings.defaultChangesFixPromptTemplate,
        conflictFixPromptTemplate: String = Settings.defaultConflictFixPromptTemplate,
        coordinatorPromptTemplate: String = Settings.defaultCoordinatorPromptTemplate
    ) {
        self.managedRoot = managedRoot
        self.reviewRequestQueries = reviewRequestQueries
        self.myPRQueries = myPRQueries
        self.reviewRequestsEnabled = reviewRequestsEnabled
        self.myPRsEnabled = myPRsEnabled
        self.issueQueries = issueQueries
        self.issuesEnabled = issuesEnabled
        self.pollIntervalSeconds = pollIntervalSeconds
        self.ghPath = ghPath
        self.gitPath = gitPath
        self.claudePath = claudePath
        self.claudeLaunchArgs = claudeLaunchArgs
        self.claudeEnv = claudeEnv
        self.defaultAgent = defaultAgent
        self.piPath = piPath
        self.piLaunchArgs = piLaunchArgs
        self.piEnv = piEnv
        self.codexPath = codexPath
        self.codexLaunchArgs = codexLaunchArgs
        self.codexEnv = codexEnv
        self.agentFailover = agentFailover
        self.failoverAgent = failoverAgent
        self.usageWarningPercent = usageWarningPercent
        self.autoLoad = autoLoad
        self.notificationsEnabled = notificationsEnabled
        self.diffMode = diffMode
        self.diffIgnoreWhitespace = diffIgnoreWhitespace
        self.sidebarSort = sidebarSort
        self.myWorkCollapsed = myWorkCollapsed
        self.reviewsCollapsed = reviewsCollapsed
        self.issuesCollapsed = issuesCollapsed
        self.appearance = appearance
        self.reviewPromptTemplate = reviewPromptTemplate
        self.issuePromptTemplate = issuePromptTemplate
        self.piReviewPromptTemplate = piReviewPromptTemplate
        self.piIssuePromptTemplate = piIssuePromptTemplate
        self.codexReviewPromptTemplate = codexReviewPromptTemplate
        self.codexIssuePromptTemplate = codexIssuePromptTemplate
        self.maxLiveAgentSessions = maxLiveAgentSessions
        self.maxLiveWebViews = maxLiveWebViews
        self.idleSessionProtectionMinutes = idleSessionProtectionMinutes
        self.hideParked = hideParked
        self.gatewayEnabled = gatewayEnabled
        self.gatewayPort = gatewayPort
        self.gatewayBindScope = gatewayBindScope
        self.gatewayAllowPrompts = gatewayAllowPrompts
        self.gatewayAllowControl = gatewayAllowControl
        self.gatewayMCPEnabled = gatewayMCPEnabled
        self.coordinatorAuto = coordinatorAuto
        self.ciFixPromptTemplate = ciFixPromptTemplate
        self.changesFixPromptTemplate = changesFixPromptTemplate
        self.conflictFixPromptTemplate = conflictFixPromptTemplate
        self.coordinatorPromptTemplate = coordinatorPromptTemplate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        managedRoot = try c.decode(String.self, forKey: .managedRoot)
        pollIntervalSeconds = try c.decode(Int.self, forKey: .pollIntervalSeconds)
        ghPath = try c.decodeIfPresent(String.self, forKey: .ghPath)
        gitPath = try c.decodeIfPresent(String.self, forKey: .gitPath)
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath)
        if let argsString = try? c.decodeIfPresent(String.self, forKey: .claudeLaunchArgs) {
            claudeLaunchArgs = argsString
        } else {
            let argsArray = try c.decodeIfPresent([String].self, forKey: .claudeLaunchArgs) ?? []
            claudeLaunchArgs = argsArray.joined(separator: " ")
        }
        if let envString = try? c.decodeIfPresent(String.self, forKey: .claudeEnv) {
            claudeEnv = envString
        } else {
            let envArray = try c.decodeIfPresent([String].self, forKey: .claudeEnv) ?? []
            claudeEnv = envArray.joined(separator: " ")
        }
        defaultAgent = try c.decodeIfPresent(AgentKind.self, forKey: .defaultAgent) ?? .claudeCode
        piPath = try c.decodeIfPresent(String.self, forKey: .piPath)
        piLaunchArgs = try c.decodeIfPresent(String.self, forKey: .piLaunchArgs) ?? ""
        piEnv = try c.decodeIfPresent(String.self, forKey: .piEnv) ?? ""
        codexPath = try c.decodeIfPresent(String.self, forKey: .codexPath)
        codexLaunchArgs = try c.decodeIfPresent(String.self, forKey: .codexLaunchArgs) ?? ""
        codexEnv = try c.decodeIfPresent(String.self, forKey: .codexEnv) ?? ""
        agentFailover = try c.decodeIfPresent(AgentFailoverMode.self, forKey: .agentFailover) ?? .manual
        failoverAgent = try c.decodeIfPresent(AgentKind.self, forKey: .failoverAgent) ?? .codex
        usageWarningPercent = try c.decodeIfPresent(Int.self, forKey: .usageWarningPercent)
            ?? SessionDefaults.usageWarningPercent
        autoLoad = try c.decodeIfPresent(Bool.self, forKey: .autoLoad) ?? false
        notificationsEnabled = try c.decode(Bool.self, forKey: .notificationsEnabled)
        diffMode = try c.decode(DiffMode.self, forKey: .diffMode)
        diffIgnoreWhitespace = try c.decode(Bool.self, forKey: .diffIgnoreWhitespace)
        if let sort = try c.decodeIfPresent(SidebarSort.self, forKey: .sidebarSort) {
            sidebarSort = sort
        } else if let legacy = try? decoder.container(keyedBy: LegacyKeys.self),
                  let legacyGrouping = (try? legacy.decodeIfPresent(String.self, forKey: .sidebarGrouping)) ?? nil {
            sidebarSort = SidebarSort(legacyGrouping: legacyGrouping)
        } else {
            sidebarSort = .recent
        }
        myWorkCollapsed = try c.decodeIfPresent(Bool.self, forKey: .myWorkCollapsed) ?? false
        reviewsCollapsed = try c.decodeIfPresent(Bool.self, forKey: .reviewsCollapsed) ?? false
        issuesCollapsed = try c.decodeIfPresent(Bool.self, forKey: .issuesCollapsed) ?? false
        issueQueries = try c.decodeIfPresent([DiscoveryQuery].self, forKey: .issueQueries) ?? Settings.defaultIssueQueries
        issuesEnabled = try c.decodeIfPresent(Bool.self, forKey: .issuesEnabled) ?? true
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? .system
        reviewPromptTemplate = try c.decodeIfPresent(String.self, forKey: .reviewPromptTemplate)
            ?? Settings.defaultReviewPromptTemplate
        issuePromptTemplate = try c.decodeIfPresent(String.self, forKey: .issuePromptTemplate)
            ?? Settings.defaultIssuePromptTemplate
        piReviewPromptTemplate = try c.decodeIfPresent(String.self, forKey: .piReviewPromptTemplate)
            ?? Settings.defaultPiReviewPromptTemplate
        piIssuePromptTemplate = try c.decodeIfPresent(String.self, forKey: .piIssuePromptTemplate)
            ?? Settings.defaultPiIssuePromptTemplate
        codexReviewPromptTemplate = try c.decodeIfPresent(String.self, forKey: .codexReviewPromptTemplate)
            ?? Settings.defaultCodexReviewPromptTemplate
        codexIssuePromptTemplate = try c.decodeIfPresent(String.self, forKey: .codexIssuePromptTemplate)
            ?? Settings.defaultCodexIssuePromptTemplate
        maxLiveAgentSessions = try c.decodeIfPresent(Int.self, forKey: .maxLiveAgentSessions) ?? 5
        maxLiveWebViews = try c.decodeIfPresent(Int.self, forKey: .maxLiveWebViews) ?? 8
        idleSessionProtectionMinutes = try c.decodeIfPresent(Int.self, forKey: .idleSessionProtectionMinutes)
            ?? SessionDefaults.idleProtectionMinutes
        hideParked = try c.decodeIfPresent(Bool.self, forKey: .hideParked) ?? false
        gatewayEnabled = try c.decodeIfPresent(Bool.self, forKey: .gatewayEnabled) ?? false
        gatewayPort = try c.decodeIfPresent(Int.self, forKey: .gatewayPort) ?? 8776
        gatewayBindScope = try c.decodeIfPresent(GatewayBindScope.self, forKey: .gatewayBindScope) ?? .loopback
        gatewayAllowPrompts = try c.decodeIfPresent(Bool.self, forKey: .gatewayAllowPrompts) ?? false
        gatewayAllowControl = try c.decodeIfPresent(Bool.self, forKey: .gatewayAllowControl) ?? false
        gatewayMCPEnabled = try c.decodeIfPresent(Bool.self, forKey: .gatewayMCPEnabled) ?? false
        coordinatorAuto = try c.decodeIfPresent(Bool.self, forKey: .coordinatorAuto) ?? false
        ciFixPromptTemplate = try c.decodeIfPresent(String.self, forKey: .ciFixPromptTemplate)
            ?? Settings.defaultCIFixPromptTemplate
        changesFixPromptTemplate = try c.decodeIfPresent(String.self, forKey: .changesFixPromptTemplate)
            ?? Settings.defaultChangesFixPromptTemplate
        conflictFixPromptTemplate = try c.decodeIfPresent(String.self, forKey: .conflictFixPromptTemplate)
            ?? Settings.defaultConflictFixPromptTemplate
        coordinatorPromptTemplate = try c.decodeIfPresent(String.self, forKey: .coordinatorPromptTemplate)
            ?? Settings.defaultCoordinatorPromptTemplate

        if let rrq = try c.decodeIfPresent([DiscoveryQuery].self, forKey: .reviewRequestQueries) {
            reviewRequestQueries = rrq
            myPRQueries = try c.decodeIfPresent([DiscoveryQuery].self, forKey: .myPRQueries) ?? Settings.defaultMyPRQueries
            reviewRequestsEnabled = try c.decodeIfPresent(Bool.self, forKey: .reviewRequestsEnabled) ?? true
            myPRsEnabled = try c.decodeIfPresent(Bool.self, forKey: .myPRsEnabled) ?? true
        } else {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let old = try legacy.decodeIfPresent([String].self, forKey: .discoveryQueries) ?? []
            reviewRequestQueries = old.map { DiscoveryQuery(text: $0, allowUnscoped: false) }
            myPRQueries = Settings.defaultMyPRQueries
            reviewRequestsEnabled = true
            myPRsEnabled = true
        }
    }

    /// What the steppers on the Mac allow, by stored key. A remote caller has no stepper.
    public static let allowedRanges: [String: ClosedRange<Int>] = [
        "pollIntervalSeconds": 30...3600,
        "maxLiveClaudeSessions": 1...20,
        "maxLiveWebViews": 1...30,
        "idleSessionProtectionMinutes": 1...240,
        "usageWarningPercent": 50...99,
    ]

    /// Takes over only the fields an editor changed. A settings form holds every field from
    /// the moment it opened, and writing them all back would undo a change made elsewhere.
    public mutating func apply(editFrom base: Settings, to edited: Settings) {
        guard let before = base.fields, let after = edited.fields, var merged = fields else { return }

        for key in Set(before.keys).union(after.keys) where before[key] != after[key] {
            merged[key] = after[key]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let updated = try? JSONDecoder().decode(Settings.self, from: data)
        else { return }
        self = updated
    }

    private var fields: [String: NSObject]? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: NSObject]
    }

    public static let defaultReviewPromptTemplate = "/review {url}"
    public static let defaultIssuePromptTemplate = "/start-issue {number}"

    /// pi has no `/review` or `/start-issue` command, so its templates are plain prose rather
    /// than a slash command. Kept deliberately short — the user owns and is expected to tune
    /// these, exactly as with the Claude Code templates.
    public static let defaultPiReviewPromptTemplate = "Review the pull request at {url}."
    public static let defaultPiIssuePromptTemplate = "Start work on issue {number}."

    /// codex has no `/review` command either, and its prompt is a positional argument rather
    /// than a flag, so the same prose defaults apply.
    public static let defaultCodexReviewPromptTemplate = "Review the pull request at {url}."
    public static let defaultCodexIssuePromptTemplate = "Start work on issue {number}."

    static let fixPromptRules = """
        Commit the fix. Push with `git push --force-with-lease`. Do not merge the PR. \
        Do not post a review or a comment. Write replies to review comments as drafts in your output.
        """

    public static let defaultCIFixPromptTemplate = """
        CI fails on {url} (#{number}). The failed checks are: {checks}. \
        Find the cause, fix it and run the tests. \
        \(Settings.fixPromptRules)
        """

    public static let defaultChangesFixPromptTemplate = """
        Reviewers asked for changes on {url} (#{number}). \
        Read the open review comments with `gh`, then make the fixes and run the tests. \
        \(Settings.fixPromptRules)
        """

    public static let defaultConflictFixPromptTemplate = """
        {url} (#{number}) conflicts with {base}. \
        Rebase the branch onto origin/{base}, resolve the conflicts and run the tests. \
        \(Settings.fixPromptRules)
        """

    public static let defaultCoordinatorPromptTemplate = """
        You coordinate my open tickets. Read state.json in this directory first. \
        Use `gh` and `git` to read more. Answer in short lists with ticket numbers. \
        Never merge a PR. Never post a review or a comment. Never push.
        """

    public static let defaultReviewRequestQueries: [DiscoveryQuery] = [
        DiscoveryQuery(text: "review-requested:@me is:open"),
        DiscoveryQuery(text: "assignee:@me is:open"),
    ]
    public static let defaultMyPRQueries: [DiscoveryQuery] = [
        DiscoveryQuery(text: "author:@me is:open"),
    ]
    public static let defaultIssueQueries: [DiscoveryQuery] = [
        DiscoveryQuery(text: "assignee:@me is:open"),
    ]

    public static let `default` = Settings(
        managedRoot: Settings.defaultManagedRoot(),
        reviewRequestQueries: Settings.defaultReviewRequestQueries,
        myPRQueries: Settings.defaultMyPRQueries,
        pollIntervalSeconds: 120,
        notificationsEnabled: true,
        diffMode: .unified,
        diffIgnoreWhitespace: false,
        sidebarSort: .recent
    )

    public static func defaultManagedRoot() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("PRPilot", isDirectory: true).path
    }
}
