import SwiftUI
import AppKit
import CoreImage
import AppCore
import GatewayKit
import PRPilotModels
import struct PRPilotModels.Settings

struct SettingsView: View {
    @Bindable var model: AppModel
    /// `NSApp.delegate` is SwiftUI's own object, so the app passes its delegate's work in.
    let reconcileGateway: () -> Void

    var body: some View {
        TabView {
            AppearanceSettingsTab(model: model)
                .tabItem { Label("Appearance", systemImage: "paintbrush") }

            DiscoverySettingsTab(model: model)
                .tabItem { Label("Discovery", systemImage: "magnifyingglass") }

            ToolsSettingsTab(model: model)
                .tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }

            ClaudeSettingsTab(model: model)
                .tabItem { Label("Claude", systemImage: "terminal") }

            CoordinatorSettingsTab(model: model)
                .tabItem { Label("Coordinator", systemImage: "list.number") }

            RemoteSettingsTab(model: model, reconcileGateway: reconcileGateway)
                .tabItem { Label("Remote", systemImage: "iphone") }
        }
        .frame(width: 560, height: 520)
    }
}

private extension AppModel {
    /// Stores only what a tab changed since it loaded, because the web, MCP or another tab
    /// can change a setting while this window is open.
    @discardableResult
    func saveChanges(
        _ edited: Settings,
        since loaded: Binding<Settings>
    ) -> Task<Void, Never> {
        let base = loaded.wrappedValue
        loaded.wrappedValue = edited
        return Task { await mutateSettings { $0.apply(editFrom: base, to: edited) } }
    }
}

private struct AppearanceSettingsTab: View {
    let model: AppModel

    @State private var appearance: Appearance = .system

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Text("\"System\" follows your macOS appearance setting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            appearance = model.settings.appearance
        }
        .onChange(of: appearance) { _, _ in commit() }
    }

    private func commit() {
        let chosen = appearance
        Task { await model.mutateSettings { $0.appearance = chosen } }
    }
}

private struct DiscoverySettingsTab: View {
    let model: AppModel

    @State private var loaded = Settings.default
    @State private var reviewRows: [QueryRow] = []
    @State private var myPRRows: [QueryRow] = []
    @State private var issueRows: [QueryRow] = []
    @State private var reviewEnabled = true
    @State private var myPRsEnabled = true
    @State private var issuesEnabled = true
    @State private var pollIntervalSeconds = 120
    @State private var autoLoad = false
    @State private var maxLiveAgentSessions = 5
    @State private var maxLiveWebViews = 8
    @State private var idleSessionProtectionMinutes = SessionDefaults.idleProtectionMinutes

    private struct QueryRow: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var allowUnscoped: Bool
    }

    var body: some View {
        Form {
            Section("Auto load") {
                Toggle("Automatically start a Claude review for every PR", isOn: $autoLoad)
                Text("Reviews every PR at least once, up to the live session limit at a time. Items above the limit wait their turn and show a Queued badge. A queued review never takes a slot from a running agent — it starts when one comes free. Repos without a local clone are reviewed when first opened.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            querySection(title: "Review requests", rows: $reviewRows, enabled: $reviewEnabled)
            querySection(title: "My PRs", rows: $myPRRows, enabled: $myPRsEnabled)
            querySection(title: "Issues", rows: $issueRows, enabled: $issuesEnabled)

            if !model.discoveryWarnings.isEmpty {
                Section("Discovery warnings") {
                    ForEach(model.discoveryWarnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }

            Section("Poll interval") {
                Stepper(value: $pollIntervalSeconds, in: 30...3600, step: 30) {
                    Text("\(pollIntervalSeconds) seconds")
                }
            }

            Section("Resource limits") {
                Stepper(value: $maxLiveAgentSessions, in: 1...20) {
                    Text("\(maxLiveAgentSessions) live Claude sessions")
                }
                Stepper(value: $maxLiveWebViews, in: 1...30) {
                    Text("\(maxLiveWebViews) live GitHub pages")
                }
                Text("Each Claude session is a process of roughly 550 MB. Each GitHub page holds its own web content process. Least-recently-opened items are closed above these limits, and reopen where they left off. A session that is mid-turn is never closed.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper(value: $idleSessionProtectionMinutes, in: 1...240, step: 5) {
                    Text("Treat a quiet session as mid-turn for \(idleSessionProtectionMinutes) minutes")
                }
                Text("An agent inside a long tool call writes nothing, so silence is the only way to tell it apart from one that has been parked. Below this age a quiet session keeps its slot; above it the session limit may close it. Raise it if your reviews run long builds or test suites.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loaded = model.settings
            reviewRows = model.settings.reviewRequestQueries.map { QueryRow(text: $0.text, allowUnscoped: $0.allowUnscoped) }
            myPRRows = model.settings.myPRQueries.map { QueryRow(text: $0.text, allowUnscoped: $0.allowUnscoped) }
            issueRows = model.settings.issueQueries.map { QueryRow(text: $0.text, allowUnscoped: $0.allowUnscoped) }
            reviewEnabled = model.settings.reviewRequestsEnabled
            myPRsEnabled = model.settings.myPRsEnabled
            issuesEnabled = model.settings.issuesEnabled
            pollIntervalSeconds = model.settings.pollIntervalSeconds
            autoLoad = model.settings.autoLoad
            maxLiveAgentSessions = model.settings.maxLiveAgentSessions
            maxLiveWebViews = model.settings.maxLiveWebViews
            idleSessionProtectionMinutes = model.settings.idleSessionProtectionMinutes
        }
        .onChange(of: reviewRows) { _, _ in commit() }
        .onChange(of: myPRRows) { _, _ in commit() }
        .onChange(of: issueRows) { _, _ in commit() }
        .onChange(of: reviewEnabled) { _, _ in commit() }
        .onChange(of: myPRsEnabled) { _, _ in commit() }
        .onChange(of: issuesEnabled) { _, _ in commit() }
        .onChange(of: pollIntervalSeconds) { _, _ in commit() }
        .onChange(of: autoLoad) { _, _ in commit() }
        .onChange(of: maxLiveAgentSessions) { _, _ in commit() }
        .onChange(of: maxLiveWebViews) { _, _ in commit() }
        .onChange(of: idleSessionProtectionMinutes) { _, _ in commit() }
    }

    @ViewBuilder
    private func querySection(title: String, rows: Binding<[QueryRow]>, enabled: Binding<Bool>) -> some View {
        Section {
            Toggle("Enabled", isOn: enabled)
            ForEach(rows) { $row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("gh search prs query", text: $row.text)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        Button(role: .destructive) {
                            rows.wrappedValue.removeAll { $0.id == row.id }
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                    if !DiscoveryQuery.isScoped(row.text) && !row.text.trimmingCharacters(in: .whitespaces).isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("Not scoped to you, an org, or a repo — matches PRs across all of GitHub.")
                                .font(.caption).foregroundStyle(.secondary)
                            Toggle("Run anyway", isOn: $row.allowUnscoped).toggleStyle(.checkbox)
                        }
                    }
                }
            }
            Button {
                rows.wrappedValue.append(QueryRow(text: "", allowUnscoped: false))
            } label: { Label("Add query", systemImage: "plus") }
        } header: {
            Text(title)
        }
    }

    private func commit() {
        var updated = loaded
        updated.reviewRequestQueries = reviewRows
            .map { DiscoveryQuery(text: $0.text.trimmingCharacters(in: .whitespaces), allowUnscoped: $0.allowUnscoped) }
            .filter { !$0.text.isEmpty }
        updated.myPRQueries = myPRRows
            .map { DiscoveryQuery(text: $0.text.trimmingCharacters(in: .whitespaces), allowUnscoped: $0.allowUnscoped) }
            .filter { !$0.text.isEmpty }
        updated.issueQueries = issueRows
            .map { DiscoveryQuery(text: $0.text.trimmingCharacters(in: .whitespaces), allowUnscoped: $0.allowUnscoped) }
            .filter { !$0.text.isEmpty }
        updated.reviewRequestsEnabled = reviewEnabled
        updated.myPRsEnabled = myPRsEnabled
        updated.issuesEnabled = issuesEnabled
        updated.pollIntervalSeconds = pollIntervalSeconds
        updated.autoLoad = autoLoad
        updated.maxLiveAgentSessions = maxLiveAgentSessions
        updated.maxLiveWebViews = maxLiveWebViews
        updated.idleSessionProtectionMinutes = idleSessionProtectionMinutes
        model.saveChanges(updated, since: $loaded)
    }
}

private struct ToolsSettingsTab: View {
    let model: AppModel

    @State private var loaded = Settings.default
    @State private var ghPath: String = ""
    @State private var gitPath: String = ""

    var body: some View {
        Form {
            Section("Tool paths") {
                pathRow(label: "gh", binding: $ghPath)
                pathRow(label: "git", binding: $gitPath)
                Text("Leave empty to auto-detect from your shell PATH — matches what `which gh` returns in your terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loaded = model.settings
            ghPath = model.settings.ghPath ?? ""
            gitPath = model.settings.gitPath ?? ""
        }
        .onChange(of: ghPath) { _, _ in commit() }
        .onChange(of: gitPath) { _, _ in commit() }
    }

    private func commit() {
        var updated = loaded
        updated.ghPath = ghPath.isEmpty ? nil : ghPath
        updated.gitPath = gitPath.isEmpty ? nil : gitPath
        model.saveChanges(updated, since: $loaded)
    }
}

/// One executable path row: monospaced label, field, and a file picker. Every binary the app
/// shells out to uses this, so they all read and behave the same — blank means "find it on the
/// login PATH".
@ViewBuilder
private func pathRow(label: String, binding: Binding<String>) -> some View {
    HStack {
        Text(label)
            .frame(width: 60, alignment: .trailing)
            .foregroundStyle(.secondary)
            .font(.system(.body, design: .monospaced))
        TextField("", text: binding)
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.leading)
        Button("Choose…") {
            pickFile(into: binding)
        }
    }
}

private func pickFile(into binding: Binding<String>) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = URL(fileURLWithPath: "/usr/local/bin")
    if panel.runModal() == .OK, let url = panel.url {
        binding.wrappedValue = url.path
    }
}

private struct ClaudeSettingsTab: View {
    let model: AppModel

    @State private var loaded = Settings.default
    @State private var envText: String = ""
    @State private var claudePath: String = ""
    @State private var argsText: String = ""
    @State private var notificationsEnabled: Bool = true
    @State private var reviewPrompt: String = ""
    @State private var issuePrompt: String = ""
    @State private var defaultAgent: AgentKind = .claudeCode
    @State private var piPath: String = ""
    @State private var piArgsText: String = ""
    @State private var piEnvText: String = ""
    @State private var piReviewPrompt: String = ""
    @State private var piIssuePrompt: String = ""
    @State private var codexPath: String = ""
    @State private var codexArgsText: String = ""
    @State private var codexEnvText: String = ""
    @State private var codexReviewPrompt: String = ""
    @State private var codexIssuePrompt: String = ""
    @State private var agentFailover: AgentFailoverMode = .manual
    @State private var failoverAgent: AgentKind = .codex
    @State private var usageWarningPercent: Int = SessionDefaults.usageWarningPercent

    var body: some View {
        Form {
            Section("Default agent") {
                Picker("", selection: $defaultAgent) {
                    ForEach(AgentKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("Used by any item that has not picked an agent of its own. Change an individual item from the menu beside its Review tab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Extra environment variables for Claude Code") {
                TextField("", text: $envText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                Text("Prepended before the claude command, exactly as typed. Leave empty for none.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Agent binaries") {
                pathRow(label: "claude", binding: $claudePath)
                pathRow(label: "pi", binding: $piPath)
                pathRow(label: "codex", binding: $codexPath)
                Text("Leave empty to auto-detect from your shell PATH — matches what `which claude` returns in your terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Claude arguments") {
                TextField("", text: $argsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                Text("Appended to the claude command, exactly as typed. The app then appends the launch prompt below (or --resume to continue a session).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Launch prompts") {
                promptEditor(
                    title: "PR review",
                    text: $reviewPrompt,
                    defaultValue: Settings.defaultReviewPromptTemplate
                )
                promptEditor(
                    title: "Issue work",
                    text: $issuePrompt,
                    defaultValue: Settings.defaultIssuePromptTemplate
                )
                Text("The first prompt sent when a session starts. Placeholders: {url}, {number}, {owner}, {repo}, {title}. Add your own instructions on the lines below the command — they are passed through to the review. Leave a prompt empty to start the session without one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            piSections

            codexSections

            Section("When an agent hits its limit") {
                Picker("", selection: $agentFailover) {
                    ForEach(AgentFailoverMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Picker("Hand over to", selection: $failoverAgent) {
                    ForEach(AgentKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                Stepper(
                    "Warn at \(usageWarningPercent)% of the allowance",
                    value: $usageWarningPercent,
                    in: 50...99
                )
                Text("Codex reports what it has spent on every turn, so this warning arrives while the agent is still working. Claude Code says nothing until it is already blocked, so an item running it shows no percentage.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("A usage limit stops the agent without a trace, so PR Pilot writes a HANDOVER.md into the worktree — the work, why the agent stopped, and the conversation so far — and points the next agent at it. Automatic switches the item on its own. Manual offers the switch on the blocked item and waits. An item already running the chosen agent is never switched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                Toggle("Send notification when a review goes idle", isOn: $notificationsEnabled)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loaded = model.settings
            envText = model.settings.claudeEnv
            claudePath = model.settings.claudePath ?? ""
            argsText = model.settings.claudeLaunchArgs
            notificationsEnabled = model.settings.notificationsEnabled
            reviewPrompt = model.settings.reviewPromptTemplate
            issuePrompt = model.settings.issuePromptTemplate
            defaultAgent = model.settings.defaultAgent
            piPath = model.settings.piPath ?? ""
            piArgsText = model.settings.piLaunchArgs
            piEnvText = model.settings.piEnv
            piReviewPrompt = model.settings.piReviewPromptTemplate
            piIssuePrompt = model.settings.piIssuePromptTemplate
            codexPath = model.settings.codexPath ?? ""
            codexArgsText = model.settings.codexLaunchArgs
            codexEnvText = model.settings.codexEnv
            codexReviewPrompt = model.settings.codexReviewPromptTemplate
            codexIssuePrompt = model.settings.codexIssuePromptTemplate
            agentFailover = model.settings.agentFailover
            failoverAgent = model.settings.failoverAgent
            usageWarningPercent = model.settings.usageWarningPercent
        }
        .onChange(of: editedValues) { _, _ in commit() }
    }

    /// Every field on this tab, as one comparable value.
    ///
    /// One `.onChange` rather than one per field. Three agents' worth of separate modifiers
    /// made the chain too long for the SwiftUI type-checker to solve, and this keeps the
    /// behaviour identical: any edit commits.
    private var editedValues: [String] {
        [
            claudePath, argsText, envText, reviewPrompt, issuePrompt,
            defaultAgent.rawValue,
            piPath, piArgsText, piEnvText, piReviewPrompt, piIssuePrompt,
            codexPath, codexArgsText, codexEnvText, codexReviewPrompt, codexIssuePrompt,
            String(notificationsEnabled),
            agentFailover.rawValue, failoverAgent.rawValue, String(usageWarningPercent),
        ]
    }

    @ViewBuilder
    private func promptEditor(title: String, text: Binding<String>, defaultValue: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer()
                Button("Reset") { text.wrappedValue = defaultValue }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(text.wrappedValue == defaultValue)
            }
            TextEditor(text: text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 68)
                .padding(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.3))
                )
        }
    }

    /// Split out of `body` because one Form with every agent's rows in it exceeds what the
    /// SwiftUI type-checker will solve.
    @ViewBuilder private var piSections: some View {
        Section("pi arguments") {
            TextField("", text: $piArgsText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .labelsHidden()
                .multilineTextAlignment(.leading)
            Text("Appended to the pi command, exactly as typed. Choose the provider and model here, for example --provider anthropic --model '*sonnet*'. Leave empty to use pi's own configured default.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("Extra environment variables for pi") {
            TextField("", text: $piEnvText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .labelsHidden()
                .multilineTextAlignment(.leading)
        }

        Section("pi launch prompts") {
            promptEditor(
                title: "PR review",
                text: $piReviewPrompt,
                defaultValue: Settings.defaultPiReviewPromptTemplate
            )
            promptEditor(
                title: "Issue work",
                text: $piIssuePrompt,
                defaultValue: Settings.defaultPiIssuePromptTemplate
            )
            Text("Separate from the Claude Code prompts because pi has no /review or /start-issue command. Same placeholders apply.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var codexSections: some View {
        Section("codex arguments") {
            TextField("", text: $codexArgsText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .labelsHidden()
                .multilineTextAlignment(.leading)
            Text("Appended to the codex command, exactly as typed. Choose the model here, for example --model gpt-5.5. Use options only: the prompt and the resume subcommand are positional, so a bare word here would be read as one of those.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("Extra environment variables for codex") {
            TextField("", text: $codexEnvText)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .labelsHidden()
                .multilineTextAlignment(.leading)
        }

        Section("codex launch prompts") {
            promptEditor(
                title: "PR review",
                text: $codexReviewPrompt,
                defaultValue: Settings.defaultCodexReviewPromptTemplate
            )
            promptEditor(
                title: "Issue work",
                text: $codexIssuePrompt,
                defaultValue: Settings.defaultCodexIssuePromptTemplate
            )
            Text("codex has no /review or /start-issue command either, so these are prose. codex also refuses to start in a directory its own config does not trust — add a trust_level entry covering your worktree root in ~/.codex/config.toml if a session exits immediately.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func commit() {
        var updated = loaded
        updated.reviewPromptTemplate = reviewPrompt
        updated.issuePromptTemplate = issuePrompt
        updated.claudeEnv = envText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.claudePath = claudePath.isEmpty ? nil : claudePath
        updated.claudeLaunchArgs = argsText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notificationsEnabled = notificationsEnabled
        updated.defaultAgent = defaultAgent
        updated.piPath = piPath.isEmpty ? nil : piPath
        updated.piLaunchArgs = piArgsText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.piEnv = piEnvText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.piReviewPromptTemplate = piReviewPrompt
        updated.piIssuePromptTemplate = piIssuePrompt
        updated.codexPath = codexPath.isEmpty ? nil : codexPath
        updated.codexLaunchArgs = codexArgsText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.codexEnv = codexEnvText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.codexReviewPromptTemplate = codexReviewPrompt
        updated.codexIssuePromptTemplate = codexIssuePrompt
        updated.agentFailover = agentFailover
        updated.failoverAgent = failoverAgent
        updated.usageWarningPercent = usageWarningPercent
        model.saveChanges(updated, since: $loaded)
    }
}


/// Publishes the queue to an iPhone or iPad on the tailnet.
///
/// The listener binds to loopback, so `tailscale serve` is the only thing that can reach it
/// from another device. The token is what authenticates — a proxy header cannot, because any
/// local process can forge one.
private struct CoordinatorSettingsTab: View {
    let model: AppModel

    @State private var loaded = Settings.default
    @State private var auto = false
    @State private var ciFix = ""
    @State private var changesFix = ""
    @State private var conflictFix = ""
    @State private var coordinatorPrompt = ""

    private var edited: [String] { [ciFix, changesFix, conflictFix, coordinatorPrompt] }

    var body: some View {
        Form {
            Section("AUTO mode") {
                Toggle("Start the next step without asking", isOn: $auto)
                Text("Off: PR Pilot tells you and offers the step. On: it starts a review, a fix, or a rebase with a push, one time for each cause. It never merges a PR and never posts a review or a comment. It obeys the live session limit and never stops a running agent.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("On Claude Code, the sessions AUTO starts launch with deny rules for merge, review, comment and GitHub API writes. On pi and codex the limit rests on the prompt alone.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Fix prompts") {
                promptEditor(title: "CI fails", text: $ciFix, defaultValue: Settings.defaultCIFixPromptTemplate)
                promptEditor(title: "Changes requested", text: $changesFix, defaultValue: Settings.defaultChangesFixPromptTemplate)
                promptEditor(title: "Merge conflict", text: $conflictFix, defaultValue: Settings.defaultConflictFixPromptTemplate)
                Text("Placeholders: {url}, {number}, {owner}, {repo}, {title}, {base}, {checks}. Keep the lines that forbid a merge, a review, and a comment: the prompt is the only limit on pi and codex.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Coordinator agent") {
                promptEditor(title: "Launch prompt", text: $coordinatorPrompt, defaultValue: Settings.defaultCoordinatorPromptTemplate)
                Text("The coordinator reads a state file for every ticket and answers your questions. On Claude Code it launches with deny rules for merge, review, comment, GitHub API writes, and git push. On pi and codex the prompt is the only limit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loaded = model.settings
            auto = model.settings.coordinatorAuto
            ciFix = model.settings.ciFixPromptTemplate
            changesFix = model.settings.changesFixPromptTemplate
            conflictFix = model.settings.conflictFixPromptTemplate
            coordinatorPrompt = model.settings.coordinatorPromptTemplate
        }
        .onChange(of: auto) { _, _ in commit() }
        .onChange(of: edited) { _, _ in commit() }
    }

    private func promptEditor(title: String, text: Binding<String>, defaultValue: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer()
                Button("Reset") { text.wrappedValue = defaultValue }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(text.wrappedValue == defaultValue)
            }
            TextEditor(text: text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 68)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
        }
    }

    private func commit() {
        var updated = loaded
        updated.coordinatorAuto = auto
        updated.ciFixPromptTemplate = ciFix
        updated.changesFixPromptTemplate = changesFix
        updated.conflictFixPromptTemplate = conflictFix
        updated.coordinatorPromptTemplate = coordinatorPrompt
        model.saveChanges(updated, since: $loaded)
    }
}

private struct RemoteSettingsTab: View {
    let model: AppModel
    let reconcileGateway: () -> Void

    @State private var loaded = Settings.default
    @State private var enabled = false
    @State private var port = 8776
    @State private var bindScope: GatewayBindScope = .loopback
    @State private var allowPrompts = false
    @State private var allowControl = false
    @State private var mcpEnabled = false
    @State private var revealToken = false
    @State private var token = ""
    @State private var confirmingRegenerate = false

    private var boundAddress: String { TailnetAddress.bindAddress(for: bindScope) }

    private var proxyTarget: String { "http://\(boundAddress):\(port)" }

    private var serveCommand: String { "tailscale serve --bg \(port)" }

    private var mcpCommand: String {
        "claude mcp add --transport http prpilot \(proxyTarget)/mcp --header \"Authorization: Bearer <token>\""
    }

    var body: some View {
        Form {
            Section("Remote access") {
                Toggle("Run the gateway", isOn: $enabled)
                Text("Lets an iPhone or iPad on your tailnet watch the queue and clear "
                     + "blockers. It never listens outside this machine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Port") {
                    TextField("", value: $port, format: .number.grouping(.never))
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                }

                Picker("Listen on", selection: $bindScope) {
                    ForEach(GatewayBindScope.allCases, id: \.self) { scope in
                        Text(scope.displayName).tag(scope)
                    }
                }
                .pickerStyle(.segmented)

                Text(bindScope == .loopback
                     ? "Only this Mac can connect. Use `tailscale serve` to reach it from a phone."
                     : "Any device on your tailnet can connect, so a reverse proxy on another "
                       + "tailnet node can forward to it. Never reachable from the internet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if bindScope == .tailnet && TailnetAddress.current() == nil {
                    Label("Tailscale is not up, so the gateway is on loopback instead.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Driving the agent") {
                Toggle("Allow prompts from the web", isOn: $allowPrompts)
                Text("Lets a web client send prompts and answer an agent's questions. With the "
                     + "switch below on as well, it can type in the live terminal. Your agents "
                     + "launch with permissions skipped, so a prompt can do anything in your "
                     + "worktrees. Without this switch a web client can read the conversation "
                     + "but not reply.")
                    .font(.caption)
                    .foregroundStyle(allowPrompts ? .orange : .secondary)

                Toggle("Allow git and destructive actions from the web", isOn: $allowControl)
                Text("Lets a web client rebase, push, discard local changes, create tasks, run "
                     + "next steps and the coordinator, change most settings, and watch the "
                     + "live terminal.")
                    .font(.caption)
                    .foregroundStyle(allowControl ? .orange : .secondary)
            }

            Section("MCP server") {
                Toggle("Let AI agents drive PR Pilot over MCP", isOn: $mcpEnabled)
                Text("An agent with the pairing token can do everything this app can, including "
                     + "send prompts, push branches and permanently delete uncommitted work. The two "
                     + "switches above do not limit it, except that raw terminal keys also need "
                     + "\"Allow prompts from the web\". It needs the gateway.")
                    .font(.caption)
                    .foregroundStyle(mcpEnabled ? .orange : .secondary)

                if mcpEnabled {
                    LabeledContent("Claude Code") {
                        copyableMonospaced(mcpCommand)
                    }
                }
            }

            Section(bindScope == .tailnet ? "Point your reverse proxy here" : "Publish on your tailnet") {
                if bindScope == .tailnet {
                    LabeledContent("Target") {
                        copyableMonospaced(proxyTarget)
                    }
                    Text("On the proxy host, `proxy_pass` to that address. Turn buffering off "
                         + "for `/api/events` and `/api/terminal/stream`, or the queue and the "
                         + "terminal will appear to hang.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Command") {
                        copyableMonospaced(serveCommand)
                    }
                    Text("Run it once in Terminal. Never use `tailscale funnel` — that publishes "
                         + "the gateway to the whole internet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Pairing token") {
                if revealToken {
                    if let image = qrCode(for: token) {
                        HStack {
                            Spacer()
                            Image(nsImage: image)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 160, height: 160)
                            Spacer()
                        }
                    }
                    Text(token)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                }

                HStack {
                    Button(revealToken ? "Hide" : "Show token") {
                        if !revealToken { token = GatewayToken.loadOrCreate() }
                        revealToken.toggle()
                    }
                    Button("Copy") { copy(GatewayToken.loadOrCreate()) }
                    Spacer()
                    Button("Regenerate…", role: .destructive) { confirmingRegenerate = true }
                }

                Text("Scan the code on the phone, or paste the token once. Anyone holding it "
                     + "can drive your queue.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .confirmationDialog(
                "Regenerate the pairing token?",
                isPresented: $confirmingRegenerate
            ) {
                Button("Regenerate", role: .destructive) {
                    token = GatewayToken.regenerate()
                    revealToken = true
                    reconcileGateway()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every device you have already paired stops working until you pair it again.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loaded = model.settings
            enabled = model.settings.gatewayEnabled
            port = model.settings.gatewayPort
            bindScope = model.settings.gatewayBindScope
            allowPrompts = model.settings.gatewayAllowPrompts
            allowControl = model.settings.gatewayAllowControl
            mcpEnabled = model.settings.gatewayMCPEnabled
        }
        .onChange(of: enabled) { _, _ in commit() }
        .onChange(of: port) { _, _ in commit() }
        .onChange(of: bindScope) { _, _ in commit() }
        .onChange(of: allowPrompts) { _, _ in commit() }
        .onChange(of: allowControl) { _, _ in commit() }
        .onChange(of: mcpEnabled) { _, _ in commit() }
    }

    private func commit() {
        var updated = loaded
        updated.gatewayEnabled = enabled
        updated.gatewayPort = max(1024, min(65535, port))
        updated.gatewayBindScope = bindScope
        updated.gatewayAllowPrompts = allowPrompts
        updated.gatewayAllowControl = allowControl
        updated.gatewayMCPEnabled = mcpEnabled
        let saved = model.saveChanges(updated, since: $loaded)
        Task {
            await saved.value
            reconcileGateway()
        }
    }

    @ViewBuilder
    private func copyableMonospaced(_ string: String) -> some View {
        HStack(spacing: 6) {
            Text(string)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
            Button {
                copy(string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private func qrCode(for token: String) -> NSImage? {
        guard !token.isEmpty,
              let filter = CIFilter(name: "CIQRCodeGenerator")
        else {
            return nil
        }

        filter.setValue(Data(token.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
