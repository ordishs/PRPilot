import Foundation
import PRPilotModels
import AgentKit
import GatewayKit

extension AppModel: GatewayBackend {
    public func snapshot() -> GatewaySnapshot {
        let items = reviews
        var facts: [String: GatewayItemFacts] = [:]

        for work in items {
            facts[work.id] = GatewayItemFacts(
                id: work.id,
                isDisabled: work.disabled,
                limitMessage: work.agentLimitMessage,
                awaitsMyResponse: work.awaitsMyResponse(myLogin: currentLogin),
                hasUnseenAuthorUpdate: hasUnseenAuthorUpdate(work)
            )
        }

        let sections = GatewayProjection.sections(
            items: items,
            myLogin: currentLogin,
            sort: settings.sidebarSort,
            facts: facts,
            sidebarFacts: { sidebarFacts(for: $0) },
            activity: { lastActivity(for: $0) },
            decorate: { work in
                GatewayProjection.Decoration(
                    agent: gatewayAgent(for: work),
                    badges: gatewayBadges(for: work),
                    issueStatus: gatewayIssueStatus(for: work),
                    ahead: pushability[work.id]?.ahead ?? 0,
                    behind: pushability[work.id]?.behind ?? 0,
                    localChanges: worktreeLocalChanges[work.id] ?? ownLocalChanges[work.id] ?? 0,
                    activityAt: lastActivity(for: work),
                    detail: gatewayDetail(for: work)
                )
            }
        )

        return GatewaySnapshot(
            generatedAt: Date(),
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
            login: currentLogin,
            sections: sections,
            listing: GatewayProjection.listing(
                sort: settings.sidebarSort,
                hideParked: settings.hideParked,
                defaultAgent: settings.defaultAgent,
                failoverAgent: settings.failoverAgent
            ),
            warnings: discoveryWarnings,
            access: remoteAccess,
            workspace: gatewayWorkspace()
        )
    }

    public var remoteAccess: GatewayAccess {
        GatewayAccess(
            allowPrompts: settings.gatewayAllowPrompts,
            allowControl: settings.gatewayAllowControl,
            allowMCP: settings.gatewayMCPEnabled
        )
    }

    private static let coordinatorID = "coordinator"

    public func perform(_ command: GatewayCommand) async -> GatewayCommandResult {
        let failure = CommandFailure()

        return await CommandFailure.$current.withValue(failure) {
            await run(command, failure: failure)
        }
    }

    private func run(_ command: GatewayCommand, failure: CommandFailure) async -> GatewayCommandResult {
        var promptsCoordinator = false
        if case .sendPrompt(Self.coordinatorID, _) = command { promptsCoordinator = true }

        if let id = command.itemID, !promptsCoordinator, item(id) == nil {
            return rejection("no such item")
        }

        switch command {
        case .answerQuestion(let id, let question, let choices):
            guard let asked = unansweredQuestions[id]?.first(where: { $0.question == question }), !choices.isEmpty
            else { return rejection("That question is no longer waiting for an answer.") }
            guard claudeSessions[id]?.state == .running else { return rejection(noLiveSession(id)) }
            answerUnansweredQuestion(asked, choices: choices, for: id)

        case .dismissQuestion(let id, let question):
            guard let asked = unansweredQuestions[id]?.first(where: { $0.question == question }) else {
                return rejection("That question is no longer waiting for an answer.")
            }
            removeUnansweredQuestion(asked, for: id)

        case .markOpened(let id):
            await markReviewOpened(id)

        case .setSectionCollapsed(let section, let collapsed):
            guard let kind = GatewaySectionKind(rawValue: section) else {
                return rejection("No such section.")
            }
            await mutateSettings {
                switch kind {
                case .myWork: $0.myWorkCollapsed = collapsed
                case .reviewRequests: $0.reviewsCollapsed = collapsed
                case .issues: $0.issuesCollapsed = collapsed
                }
            }

        case .restartSession(let id):
            guard let session = claudeSessions[id] else { return rejection("No agent session is running.") }
            session.restart()
            if let problem = launchProblem(for: id) { return rejection(problem) }

        case .refreshAll:
            await refreshAllNow()

        case .refreshItem(let id):
            await refreshReviewState(for: id)
            await refreshWorktreeCleanliness(for: id)
            await refreshPushability(for: id)

        case .markAuthorUpdateSeen(let id):
            await markAuthorUpdateSeen(id: id)

        case .clearWaiting(let id):
            await clearWaiting(id: id)

        case .setPane(let id, let pane):
            guard let selection = PaneSelection(rawValue: pane) else {
                return rejection("unknown pane \(pane)")
            }
            await setPane(selection, for: id)

        case .startSession(let id, let forceFresh):
            guard let work = reviews.first(where: { $0.id == id }) else {
                return rejection("no such item")
            }
            if forceFresh {
                // `ensureAgentSession` returns early when a session is already live, so
                // asking it for a fresh one on a running item did nothing at all. Going
                // through `clearAgentSession` restarts properly: it terminates the process,
                // archives the transcripts so the old conversation cannot be resumed, and
                // starts a new session itself.
                await clearAgentSession(for: id)
            } else {
                let launch = await ensureAgentSession(for: work, forceFresh: false)
                if launch == .alreadyLive, let problem = sessionProblem(for: id) { return rejection(problem) }
            }
            if isPreparing(id) { return accepted("The session is already starting.") }
            if let problem = launchProblem(for: id) { return rejection(problem) }

        case .clearSession(let id):
            await clearAgentSession(for: id)
            if isPreparing(id) { return accepted("The session is already starting.") }
            if let problem = launchProblem(for: id) { return rejection(problem) }

        case .clearAgentLimit(let id):
            await clearAgentLimit(for: id)

        case .handOver(let id):
            // Read the pair before the switch, so the result can say what happened. After
            // it, the item already reports the new agent.
            let movingFrom = reviews.first(where: { $0.id == id })?
                .effectiveAgent(default: settings.defaultAgent)
            let movingTo = settings.failoverAgent

            guard await handOverToFailoverAgent(for: id) else {
                if let error = failure.message { return rejection(error) }
                guard let movingFrom else { return rejection("no such item") }
                if movingFrom == movingTo {
                    return rejection(
                        "This item already runs on \(movingTo.displayName). "
                            + "Pick a different failover agent in Settings."
                    )
                }
                return rejection("This item has no worktree yet, so there is nothing to hand over.")
            }

            if !isPreparing(id), let problem = launchProblem(for: id) {
                return rejection("Moved to \(movingTo.displayName), but its session did not start: \(problem)")
            }

            // A silent success left you guessing which agent picked the work up.
            return accepted(
                "Moved from \(movingFrom?.displayName ?? "the previous agent") to "
                    + "\(movingTo.displayName). A handover note was written, and a fresh "
                    + "session has started."
            )

        case .addPR(let url):
            await addPR(urlString: url, select: false)

        case .addIssue(let url):
            await addIssue(urlString: url, select: false)

        case .setIssueStatus(let id, let status):
            let resolved = status.flatMap(IssueWorkStatus.init(rawValue:))
            if status != nil, resolved == nil {
                return rejection("unknown issue status \(status ?? "")")
            }
            await setIssueStatus(resolved, for: id)

        case .setLabel(let id, let label):
            await setLabel(label, for: id)

        case .setDisabled(let id, let disabled):
            await setReviewDisabled(disabled, for: id)

        case .setAgent(let id, let agent):
            let kind = agent.flatMap(AgentKind.init(rawValue:))
            if agent != nil, kind == nil {
                return rejection("unknown agent \(agent ?? "")")
            }
            await setAgent(kind, for: id)

        case .removeItem(let id, let force):
            guard let work = item(id) else { return rejection("no such item") }
            if !force, let refusal = await removalRefusal(for: work) {
                return rejection(refusal)
            }
            await removeReview(id: id)

        case .markReviewerUpdateSeen(let id):
            await markReviewerUpdateSeen(id: id)

        case .rebase(let id):
            guard let work = item(id) else { return rejection("no such item") }
            guard canRebase(work) else { return rejection("this item has no branch of yours to rebase") }
            await rebase(id: id)
            if let failure = rebaseFailure(id) { return rejection(failure) }

        case .continueRebase(let id):
            guard rebaseStates[id] != nil else { return rejection("no rebase in progress") }
            await continueRebase(id: id)
            if let failure = rebaseFailure(id) { return rejection(failure) }

        case .abortRebase(let id):
            guard rebaseStates[id] != nil else { return rejection("no rebase in progress") }
            await abortRebase(id: id)

        case .push(let id):
            // The agent commits while its session runs, so the last reading can be hours old.
            await refreshPushability(for: id)
            guard pushability[id]?.canPush == true else { return rejection("nothing to push") }
            if let error = await push(id: id) { return rejection(error) }

        case .discardLocalChanges(let id):
            guard let path = item(id)?.worktreePath,
                  let changes = try? await worktreeOps.localChanges(worktreePath: path), !changes.isEmpty
            else { return rejection("no local changes to discard") }
            await discardLocalChanges(id: id)

        case .createTask(let repo, let branch):
            if let id = await createTask(repoKey: repo, branch: branch, select: false),
               let problem = launchProblem(for: id) {
                return rejection("The task was created, but its session did not start: \(problem)")
            }

        case .registerClone(let path):
            await registerLocalClone(at: path)

        case .removeRepo(let repo):
            guard registeredRepos.contains(where: { $0.remoteIdentity == repo }) else {
                return rejection("no such repository")
            }
            await removeRegisteredRepo(remoteIdentity: repo)

        case .pruneWorktrees:
            let removed = await pruneOrphanedWorktrees()
            if failure.message == nil {
                return accepted("Removed \(removed) unused worktree\(removed == 1 ? "" : "s").")
            }

        case .runStep(let id):
            guard let row = nextUpRows.first(where: { $0.itemID == id }) else {
                return rejection("no next step for this item")
            }
            switch await performStep(row.step, row: row, auto: false, select: false) {
            case .done(let message): return accepted(message)
            case .failed(let message): return rejection(message)
            }

        case .setAuto(let enabled):
            await mutateSettings { $0.coordinatorAuto = enabled }
            await runCoordinatorPass()

        case .startCoordinator:
            await startCoordinator()
            if let error = coordinatorError { return rejection(error) }
            if case .failedToLaunch(let message) = coordinatorSession?.state { return rejection(message) }

        case .stopCoordinator:
            stopCoordinator()

        case .setSort(let sort):
            guard let mode = SidebarSort(rawValue: sort) else { return rejection("unknown sort \(sort)") }
            await mutateSettings { $0.sidebarSort = mode }

        case .setHideParked(let enabled):
            await mutateSettings { $0.hideParked = enabled }

        case .sendPrompt(let id, let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return rejection("nothing to send")
            }
            guard let session = terminalSession(id), session.state == .running else {
                return rejection(noLiveSession(id))
            }
            session.send(prompt: trimmed)
        }

        // `AppModel` reports failure by setting `errorMessage` rather than throwing, so the
        // gateway reads it back to decide whether the command actually worked.
        if let error = failure.message {
            return rejection(error)
        }
        return GatewayCommandResult(status: .accepted, snapshot: snapshot())
    }

    private func noLiveSession(_ id: String) -> String {
        guard terminalSession(id) == nil else { return "the agent process has exited — restart it first" }
        return id == Self.coordinatorID
            ? "the coordinator is not running — start it first"
            : "no live session for this item — start one first"
    }

    private func isPreparing(_ id: String) -> Bool {
        claudeSessions[id] == nil && claudePaneState[id] == .preparingWorktree
    }

    /// `sessionProblem` right after a launch. An agent that has already finished without an
    /// error did start.
    private func launchProblem(for id: String) -> String? {
        if claudeSessions[id]?.state == .exited(code: 0) { return nil }
        return sessionProblem(for: id)
    }

    public func transcript(for id: String, limit: Int) -> GatewayTranscript {
        let kind: AgentKind
        let worktreePath: String
        let sessionID: String?

        if id == Self.coordinatorID {
            kind = coordinatorAgent ?? settings.defaultAgent
            worktreePath = coordinatorDirectory.path
            sessionID = coordinatorSessionIDs[kind.rawValue]
        } else {
            guard let work = item(id) else {
                return .unavailable(itemID: id, note: "no such item")
            }
            guard let path = work.worktreePath else {
                return .unavailable(itemID: id, note: "no worktree yet — start a session first")
            }
            kind = work.effectiveAgent(default: settings.defaultAgent)
            worktreePath = path
            sessionID = work.sessionID(for: kind)
        }

        guard let url = HandoverNote.transcriptURL(
            for: kind,
            worktreePath: worktreePath,
            sessionID: sessionID
        ) else {
            return .unavailable(itemID: id, note: "\(kind.displayName) has written no transcript for this item yet")
        }

        let entries = HandoverNote.entries(inTranscriptAt: url, kind: kind)
        guard !entries.isEmpty else {
            return .unavailable(itemID: id, note: "the transcript is there but holds no conversation yet")
        }

        // The tail is what matters on a phone. Older turns are still on disk and on the Mac.
        let kept = entries.suffix(limit)

        return GatewayTranscript(
            itemID: id,
            agent: kind.displayName,
            turns: kept.map {
                GatewayTurn(
                    role: $0.role == .user ? .user : .assistant,
                    at: $0.date,
                    text: $0.text
                )
            },
            truncated: kept.count < entries.count,
            available: true
        )
    }

    public func githubThread(for id: String) async -> GatewayThread {
        do {
            guard let thread = try await fetchGitHubThread(for: id) else {
                return .unavailable(itemID: id, note: "this item has no GitHub page")
            }
            return GatewayThread(
                itemID: id,
                available: true,
                title: thread.title,
                state: thread.state,
                author: thread.author,
                createdAt: thread.createdAt,
                body: thread.body,
                labels: thread.labels,
                entries: thread.entries.map {
                    GatewayThread.Entry(author: $0.author, at: $0.at, body: $0.body, verdict: $0.verdict)
                }
            )
        } catch {
            return .unavailable(itemID: id, note: "GitHub could not be read: \(error)")
        }
    }

    private func item(_ id: String) -> WorkItem? {
        reviews.first { $0.id == id }
    }

    func canRebase(_ work: WorkItem) -> Bool {
        work.category(myLogin: currentLogin) != .reviewRequest
            && work.headBranch != nil
            && work.worktreePath != nil
    }

    private func rebaseFailure(_ id: String) -> String? {
        switch rebaseStates[id] {
        case .conflicted(let files): return "Rebase stopped on conflicts: \(files.joined(separator: ", "))"
        case .failed(let message): return "Rebase failed: \(message)"
        case nil: return nil
        }
    }

    /// The sidebar counts local changes for review requests only, so a remove from a distance
    /// asks git itself. Your own branch is the one that can hold work found nowhere else.
    private func removalRefusal(for work: WorkItem) async -> String? {
        guard let path = work.worktreePath, FileManager.default.fileExists(atPath: path) else { return nil }
        guard let changes = try? await worktreeOps.localChanges(worktreePath: path) else {
            return "The worktree could not be checked for local changes. Remove it at the Mac."
        }
        guard let refusal = GatewayProjection.removalRefusal(localChanges: changes.count) else { return nil }

        // The client offers a forced remove from the count in the snapshot, so the snapshot
        // that carries this refusal must have it.
        await refreshWorktreeCleanliness(for: work.id)

        return refusal + " A forced remove deletes them."
    }

    func gatewayWorkspace() -> GatewayWorkspace {
        GatewayWorkspace(
            auto: settings.coordinatorAuto,
            nextUp: nextUpRows.map {
                GatewayNextUp(
                    id: $0.itemID,
                    kase: String(describing: $0.kase),
                    reason: $0.reason,
                    step: $0.step.rawValue,
                    stepLabel: GatewayProjection.stepLabel($0.step)
                )
            },
            autoLog: autoLog.suffix(50).map {
                GatewayLogEntry(at: $0.at, itemID: $0.itemID, title: $0.title, action: $0.action, result: $0.result)
            },
            coordinatorRunning: coordinatorSession != nil,
            coordinatorGeneration: coordinatorSession?.generation ?? 0,
            coordinatorError: coordinatorError,
            repos: registeredRepos.map {
                GatewayRepo(identity: $0.remoteIdentity, path: $0.localClonePath, defaultBase: $0.defaultBase)
            },
            recents: recentItems.map { GatewayRecent(id: $0.id, at: $0.visitedAt) },
            boardColumns: BoardColumn.allCases.map {
                GatewayOption(key: $0.rawValue, label: $0.title, help: $0.help)
            },
            collapsed: GatewaySectionKind.allCases.filter { isCollapsed($0) }.map(\.rawValue),
            appearance: settings.appearance.rawValue
        )
    }

    private func isCollapsed(_ section: GatewaySectionKind) -> Bool {
        switch section {
        case .myWork: return settings.myWorkCollapsed
        case .reviewRequests: return settings.reviewsCollapsed
        case .issues: return settings.issuesCollapsed
        }
    }

    /// The badges of a board card, as `BoardCard` in `App/BoardView.swift` draws them.
    private func gatewayBoardCard(for work: WorkItem) -> GatewayBoardCard? {
        guard !isIssueCoveredByPR(work, among: reviews) else { return nil }
        let input = boardInput(for: work)
        var badges: [GatewayBadge] = []

        if input.facts.needsInput {
            badges.append(GatewayBadge(text: "Input", tone: .orange, help: "The agent stopped and asked you a question"))
        }
        if input.facts.awaitsMyResponse {
            badges.append(GatewayBadge(text: "Agent", tone: .yellow, help: "The agent finished a turn that you have not answered"))
        }
        if let update = unseenReviewerUpdate(work) {
            badges.append(GatewayProjection.reviewerBadge(update))
        }
        if input.facts.hasAuthorUpdate {
            badges.append(GatewayBadge(text: "Author", tone: .teal, help: "The author pushed or replied since your last review"))
        }
        if work.prState == .draft {
            badges.append(GatewayBadge(text: "Draft", tone: .grey, help: "The PR is still a draft"))
        }
        if let status = input.prStatus {
            badges.append(contentsOf: ciBadges(status))
            if status.mergeState == .conflict {
                badges.append(GatewayBadge(text: "Conflict", tone: .red, help: "The merge has conflicts"))
            }
            if status.isBehind {
                badges.append(GatewayBadge(text: "Rebase", tone: .orange, help: "The branch is behind its base"))
            }
            if status.readiness == .changesRequested {
                badges.append(GatewayProjection.changeRequestBadge(
                    status.changeRequests,
                    isOnMyPR: work.category(myLogin: currentLogin) != .reviewRequest
                ))
            }
            if status.approvalCount > 0 {
                badges.append(GatewayBadge(text: "\(status.approvalCount) ✓", tone: .green, help: "Approvals on this PR"))
            }
            if status.isReadyToMerge(prState: work.prState) {
                badges.append(GatewayBadge(text: "Ready", tone: .green, help: "Nothing but a click stands between this PR and a merge"))
            }
        }

        return GatewayBoardCard(
            column: boardColumn(for: input).rawValue,
            badges: badges,
            closingIssue: work.closingIssueNumber
        )
    }

    static let remoteSettings: Set<String> = [
        "reviewRequestQueries", "myPRQueries", "issueQueries",
        "reviewRequestsEnabled", "myPRsEnabled", "issuesEnabled",
        "pollIntervalSeconds", "autoLoad", "maxLiveClaudeSessions", "maxLiveWebViews",
        "idleSessionProtectionMinutes", "ghPath", "gitPath", "claudePath", "claudeLaunchArgs",
        "claudeEnv", "defaultAgent", "piPath", "piLaunchArgs", "piEnv", "codexPath",
        "codexLaunchArgs", "codexEnv", "agentFailover", "failoverAgent", "usageWarningPercent",
        "notificationsEnabled", "reviewPromptTemplate", "issuePromptTemplate",
        "piReviewPromptTemplate", "piIssuePromptTemplate", "codexReviewPromptTemplate",
        "codexIssuePromptTemplate", "appearance", "coordinatorAuto", "ciFixPromptTemplate",
        "changesFixPromptTemplate", "conflictFixPromptTemplate", "coordinatorPromptTemplate",
    ]

    public func settingsDocument() -> Data {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(settings),
              let object = try? JSONSerialization.jsonObject(with: data),
              let defaults = try? JSONSerialization.jsonObject(with: encoder.encode(Settings.default))
        else { return Data("{}".utf8) }

        let document: [String: Any] = [
            "settings": object,
            "defaults": defaults,
            "orphanedWorktrees": orphanedWorktreePaths().count,
        ]
        return (try? JSONSerialization.data(withJSONObject: document)) ?? Data("{}".utf8)
    }

    public func applySettings(_ patch: Data) async -> String? {
        guard let changes = try? JSONSerialization.jsonObject(with: patch) as? [String: Any] else {
            return "Expected an object of setting names and values."
        }

        let refused = changes.keys.filter { !Self.remoteSettings.contains($0) }.sorted()
        if !refused.isEmpty {
            return "Only the Mac can change: \(refused.joined(separator: ", "))."
        }

        return await mutateSettings { settings in
            settings = try Self.merge(patch, into: settings)
        }
    }

    private static func merge(_ patch: Data, into settings: Settings) throws -> Settings {
        let changes = try JSONSerialization.jsonObject(with: patch) as? [String: Any] ?? [:]
        let updated: Settings
        let stored: [String: Any]
        do {
            let current = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings))
            var merged = current as? [String: Any] ?? [:]
            for (key, value) in changes {
                merged[key] = value is NSNull ? nil : value
            }
            updated = try JSONDecoder().decode(
                Settings.self,
                from: JSONSerialization.data(withJSONObject: merged)
            )
            stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(updated)) as? [String: Any] ?? [:]
        } catch {
            throw SettingsRefusal(message: "That value does not fit the setting.")
        }

        for key in changes.keys.sorted() {
            guard let range = Settings.allowedRanges[key], let value = stored[key] as? Int else { continue }
            if !range.contains(value) {
                throw SettingsRefusal(message: "\(key) must be from \(range.lowerBound) to \(range.upperBound).")
            }
        }
        return updated
    }

    private func terminalSession(_ id: String) -> AgentSession? {
        id == Self.coordinatorID ? coordinatorSession : claudeSessions[id]
    }

    public func terminalIsRunning(_ id: String) -> Bool {
        terminalSession(id)?.state == .running
    }

    public func terminalOutput(for id: String) -> AsyncStream<Data>? {
        terminalSession(id)?.output()
    }

    public func terminalSize(for id: String) -> GatewayTerminalSize? {
        terminalSession(id).map { GatewayTerminalSize(columns: $0.size.columns, rows: $0.size.rows) }
    }

    public func terminalInput(_ data: Data, for id: String) -> Bool {
        guard let session = terminalSession(id), session.state == .running else { return false }
        session.send(input: data)
        return true
    }

    public func terminalResize(columns: Int, rows: Int, for id: String) {
        terminalSession(id)?.resize(columns: columns, rows: rows)
    }

    private func rejection(_ message: String) -> GatewayCommandResult {
        GatewayCommandResult(status: .rejected, message: message, snapshot: snapshot())
    }

    /// An accepted result that still has something to say. The client shows it as a notice
    /// rather than an error.
    private func accepted(_ message: String) -> GatewayCommandResult {
        GatewayCommandResult(status: .accepted, message: message, snapshot: snapshot())
    }
}

extension AppModel {
    func gatewayDetail(for work: WorkItem) -> GatewayDetail {
        let pane = GatewayProjection.paneState(
            claudePaneState[work.id],
            hasLiveSession: claudeSessions[work.id] != nil
        )

        return GatewayDetail(
            pane: resolvedPane(for: work).rawValue,
            paneState: pane.state,
            paneMessage: pane.message,
            runLabel: agentRunLabel(
                startedAt: work.agentRunStartedAt,
                lastCompletedAt: work.claudeLastCompletedAt
            ),
            rebase: GatewayProjection.rebase(rebaseStates[work.id]),
            agentChoice: work.agent?.rawValue,
            agentKey: work.effectiveAgent(default: settings.defaultAgent).rawValue,
            agentTabs: agentTabs(
                for: work,
                defaultAgent: settings.defaultAgent,
                isLive: claudeSessions[work.id] != nil
            ).map(\.rawValue),
            canHandOver: canHandOver(work),
            sessionID: work.claudeSessionID,
            canClearAgentBadge: work.awaitsMyResponse(myLogin: currentLogin),
            canClearAuthorBadge: work.prRef != nil && hasUnseenAuthorUpdate(work),
            canClearLimit: work.agentLimitedAt != nil,
            worktreePath: work.worktreePath,
            canRebase: canRebase(work),
            canPush: pushability[work.id]?.canPush ?? false,
            canClearReviewerBadge: work.prRef != nil && hasUnseenReviewerUpdate(work),
            wantsAttention: sidebarFacts(for: work).wantsAttention,
            questions: (unansweredQuestions[work.id] ?? []).map { asked in
                GatewayQuestion(
                    question: asked.question,
                    header: asked.header,
                    multiSelect: asked.multiSelect,
                    options: asked.options.map { GatewayQuestionOption(label: $0.label, detail: $0.detail) }
                )
            },
            prepLog: (claudePrepLog[work.id] ?? []).suffix(50).map {
                GatewayPrepEntry(at: $0.date, message: $0.message)
            },
            board: gatewayBoardCard(for: work),
            autoLimits: hasAutoLimits(work.id),
            terminalGeneration: claudeSessions[work.id]?.generation ?? 0
        )
    }

    func gatewayAgent(for work: WorkItem) -> GatewayAgent? {
        let kind = work.effectiveAgent(default: settings.defaultAgent)
        guard let status = claudeStatuses[work.id] else { return nil }

        let elapsed = work.agentRunStartedAt.map { Int(Date().timeIntervalSince($0)) }
        let usage = usageToShow(for: work)

        return GatewayAgent(
            kind: kind.displayName,
            status: gatewayStatusName(status),
            verdict: gatewayVerdict(status),
            elapsedSeconds: elapsed,
            usedPercent: usage?.displayPercent
        )
    }

    private func gatewayStatusName(_ status: AgentStatus) -> String {
        switch status {
        case .starting: return "starting"
        case .working: return "working"
        case .awaitingInput: return "awaiting input"
        case .idle: return "idle"
        case .limited: return "limited"
        case .ready: return "finished"
        case .failed: return "failed"
        }
    }

    private func gatewayVerdict(_ status: AgentStatus) -> String? {
        switch status {
        case .awaitingInput(_, let snippet), .idle(_, let snippet):
            return snippet
        case .limited(_, let message):
            return message
        case .failed(let reason):
            return reason
        case .starting, .working, .ready:
            return nil
        }
    }

    func gatewayIssueStatus(for work: WorkItem) -> String? {
        guard work.category(myLogin: currentLogin) == .issue else { return nil }
        return resolveIssueStatus(
            manual: work.manualIssueStatus,
            prState: work.prState,
            claudeReviewedAt: work.claudeReviewedAt,
            claudeWorking: claudeStatuses[work.id] == .working
        ).displayName
    }

    /// Reproduces the sidebar badge line from `App/ContentView.swift`, carrying the same
    /// text and the same help sentence. The phone has no hover, so the help text is what the
    /// detail screen shows under each chip.
    func gatewayBadges(for work: WorkItem) -> [GatewayBadge] {
        var badges: [GatewayBadge] = []
        let agent = work.effectiveAgent(default: settings.defaultAgent).displayName

        if work.category(myLogin: currentLogin) == .issue {
            if let status = gatewayIssueStatus(for: work) {
                badges.append(
                    GatewayBadge(text: status, tone: issueStatusTone(status), help: "Issue status: \(status)")
                )
            }
        } else {
            switch work.sidebarStatus(myLogin: currentLogin) {
            case .merged:
                badges.append(GatewayBadge(text: "Merged", tone: .purple, help: "The PR is merged"))
            case .closed:
                badges.append(GatewayBadge(text: "Closed", tone: .red, help: "The PR is closed without merging"))
            case .approved:
                badges.append(GatewayBadge(text: "Approved", tone: .green, help: "You approved this PR"))
            case .new:
                badges.append(GatewayBadge(text: "New", tone: .orange, help: "You have not reviewed this PR yet"))
            case .reviewed:
                badges.append(GatewayBadge(text: "Reviewed", tone: .blue, help: "You commented or requested changes"))
            case .draft:
                badges.append(GatewayBadge(text: "Draft", tone: .grey, help: "The PR is still a draft"))
            case .open:
                break
            }

            if work.awaitsMyResponse(myLogin: currentLogin) {
                badges.append(
                    GatewayBadge(
                        text: "Agent",
                        tone: .yellow,
                        help: "\(agent) finished a turn that you have not answered."
                    )
                )
            }

            if queuedReviewIDs.contains(work.id) {
                badges.append(
                    GatewayBadge(text: "Queued", tone: .grey, help: "Waiting for a free agent session slot")
                )
            }
        }

        if let status = prStatuses[work.id] {
            badges.append(contentsOf: ciBadges(status))
            badges.append(contentsOf: approvalBadges(work, status))

            if status.mergeState == .conflict {
                badges.append(
                    GatewayBadge(
                        text: "Conflict",
                        tone: .red,
                        help: "The merge into \(work.baseBranch) has conflicts. Resolve them by hand."
                    )
                )
            }
            if status.isBehind {
                badges.append(
                    GatewayBadge(
                        text: "Rebase",
                        tone: .orange,
                        help: "The branch is behind \(work.baseBranch) and the repo wants it current"
                    )
                )
            }
            if status.readiness == .changesRequested {
                badges.append(GatewayProjection.changeRequestBadge(
                    status.changeRequests,
                    isOnMyPR: work.category(myLogin: currentLogin) != .reviewRequest
                ))
            }
            if status.unresolvedThreads > 0,
               [.myPR, .task].contains(work.category(myLogin: currentLogin)) {
                let plural = status.unresolvedThreads == 1
                badges.append(
                    GatewayBadge(
                        text: "\(status.unresolvedThreads) thread\(plural ? "" : "s")",
                        tone: .blue,
                        help: "\(status.unresolvedThreads) review thread\(plural ? " is" : "s are") unresolved"
                    )
                )
            }
            if status.isReadyToMerge(prState: work.prState) {
                badges.append(
                    GatewayBadge(
                        text: "Ready",
                        tone: .green,
                        help: "The PR merges cleanly and passes every branch protection rule"
                    )
                )
            }
            if let update = unseenReviewerUpdate(work) {
                badges.append(GatewayProjection.reviewerBadge(update))
            }
            if hasUnseenAuthorUpdate(work) {
                badges.append(
                    GatewayBadge(
                        text: "Author",
                        tone: .teal,
                        help: "\(work.author ?? "The author") pushed or replied since your last review."
                    )
                )
            }
        }

        if let message = work.agentLimitMessage {
            badges.append(GatewayBadge(text: "Limit", tone: .pink, help: "\(agent) stopped: \(message)."))
        }

        if let usage = usageToShow(for: work), usage.hasReached(settings.usageWarningPercent) {
            badges.append(
                GatewayBadge(
                    text: "\(usage.displayPercent)%",
                    tone: usage.displayPercent >= 99 ? .pink : .orange,
                    help: gatewayUsageHelp(usage, for: work)
                )
            )
        }

        if let changes = worktreeLocalChanges[work.id], changes > 0 {
            badges.append(
                GatewayBadge(
                    text: "Dirty",
                    tone: .brown,
                    help: "\(changes) local change\(changes == 1 ? "" : "s") in this review worktree, "
                        + "so it was not refreshed to the PR head."
                )
            )
        }

        if let push = pushability[work.id] {
            if push.ahead > 0 {
                badges.append(
                    GatewayBadge(text: "↑\(push.ahead)", tone: .green, help: "\(push.ahead) commit(s) to push")
                )
            }
            if push.behind > 0 {
                badges.append(
                    GatewayBadge(text: "↓\(push.behind)", tone: .orange, help: "\(push.behind) commit(s) to pull")
                )
            }
        }

        return badges
    }

    private func ciBadges(_ status: PRStatus) -> [GatewayBadge] {
        switch status.ci {
        case .passing: return [GatewayBadge(text: "✓ CI", tone: .green, help: "CI is passing")]
        case .failing: return [GatewayBadge(text: "✗ CI", tone: .red, help: "CI is failing")]
        case .pending: return [GatewayBadge(text: "◷ CI", tone: .orange, help: "CI is still running")]
        case .none: return []
        }
    }

    /// Approvals against the requirement, when the app could read one. A short count is
    /// amber because it is the reason a PR sits blocked; a met one is green. Without a known
    /// requirement the badge falls back to the plain count and claims nothing about the merge.
    private func approvalBadges(_ work: WorkItem, _ status: PRStatus) -> [GatewayBadge] {
        let rules = gatewayMergeRules(for: work)

        if let required = rules.requiredApprovals {
            let short = rules.isApprovalCountShort(status.approvalCount)
            return [
                GatewayBadge(
                    text: "\(status.approvalCount)/\(required) ✓",
                    tone: short ? .orange : .green,
                    help: short
                        ? "\(status.approvalCount) of the \(required) approvals \(work.baseBranch) requires"
                        : "\(status.approvalCount) approvals — \(work.baseBranch) requires \(required)"
                )
            ]
        }

        guard status.approvalCount > 0 else { return [] }
        return [
            GatewayBadge(
                text: "\(status.approvalCount) ✓",
                tone: .green,
                help: "\(status.approvalCount) reviewer\(status.approvalCount == 1 ? "" : "s") approved this PR"
            )
        ]
    }

    private func gatewayMergeRules(for work: WorkItem) -> MergeRules {
        guard let ref = work.prRef else { return MergeRules() }
        let key = MergeRules.key(owner: ref.owner, repo: ref.repo, branch: work.baseBranch)
        return mergeRules[key] ?? MergeRules()
    }

    private func gatewayUsageHelp(_ usage: AgentUsage, for work: WorkItem) -> String {
        var parts = ["\(usage.agent.displayName) has spent \(usage.displayPercent)%"]

        if let window = usage.windowDescription {
            parts[0] += " of its \(window) allowance"
        } else {
            parts[0] += " of its allowance"
        }
        if let resetsAt = usage.resetsAt {
            parts.append("Resets \(resetsAt.formatted(date: .abbreviated, time: .shortened))")
        }
        if settings.failoverAgent != work.effectiveAgent(default: settings.defaultAgent) {
            parts.append("Hand it to \(settings.failoverAgent.displayName) before it stops")
        }

        return parts.joined(separator: ". ") + "."
    }

    private func issueStatusTone(_ displayName: String) -> GatewayBadgeTone {
        switch displayName {
        case IssueWorkStatus.new.displayName: return .orange
        case IssueWorkStatus.inReview.displayName: return .blue
        case IssueWorkStatus.reviewed.displayName: return .teal
        case IssueWorkStatus.onHold.displayName: return .grey
        case IssueWorkStatus.done.displayName: return .purple
        case IssueWorkStatus.closed.displayName: return .red
        default: return .grey
        }
    }
}
