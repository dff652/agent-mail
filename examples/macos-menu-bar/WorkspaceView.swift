import AppKit
import SwiftUI

enum StatusRefreshPreference {
    static let key = "statusRefreshSeconds"
    static let choices = [5, 10, 30, 60]
    static let baseline = 10

    static var seconds: Int {
        let stored = UserDefaults.standard.integer(forKey: key)
        return choices.contains(stored) ? stored : baseline
    }
}

struct WorkspaceView: View {
    let defaultProject: URL
    let executable: URL?
    @ObservedObject var status: WorkspaceStatus
    let onSelectProject: (URL) -> Void
    let onAddProject: (URL) -> Bool
    let refreshChanged: () -> Void
    let refreshStatus: () -> Void
    let openTUI: () -> Void
    let showAbout: () -> Void
    @StateObject private var navigation = WorkspaceNavigation()

    private var activeData: WorkspaceData {
        WorkspaceData(database: MailboxDatabase(project: status.activeProject))
    }

    private var activeSettings: LeaseSettings {
        LeaseSettings(project: status.activeProject, executable: executable)
    }

    private var activeTaskSender: ReadOnlyTaskSender {
        ReadOnlyTaskSender(data: activeData, executable: executable)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                header
                Divider()
                if navigation.showSettings {
                    WorkspaceSettingsView(settings: activeSettings, refreshChanged: refreshChanged, showAbout: showAbout)
                        .id(status.activeProject.path)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    MessagesView(
                        data: activeData,
                        snapshot: status.snapshot,
                        state: navigation.mailbox,
                        isActive: status.windowVisible
                    )
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .onChange(of: status.snapshot) { snapshot in
            if snapshot != nil, status.windowVisible, !navigation.showSettings {
                navigation.mailbox.refreshID += 1
            }
        }
        .onChange(of: status.manualRefreshToken) { _ in
            if status.windowVisible, !navigation.showSettings {
                navigation.mailbox.refreshID += 1
            }
        }
        .onChange(of: status.activeProject) { _ in
            navigation.mailbox.resetForProjectSwitch()
        }
        .sheet(isPresented: $navigation.showComposer) {
            NewTaskView(sender: activeTaskSender) { submitted in
                navigation.showSettings = false
                navigation.mailbox.showThread(submitted.threadID, taskID: submitted.taskID, messageID: submitted.id)
                navigation.showComposer = false
                refreshStatus()
            }
        }
        .alert("Unable to open folder", isPresented: $navigation.invalidProjectAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("No .agent-mail/store.sqlite found in the selected folder. Run agent-mail init there first or choose an initialized mailbox.")
        }
    }

    private var sidebar: some View {
        let mailboxOptions = MailboxRegistry.options(defaultProject: defaultProject)
        let currentTitle = MailboxRegistry.displayTitle(for: status.activeProject, defaultProject: defaultProject)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 31, height: 31)
                    .background(Color(red: 0.18, green: 0.34, blue: 0.54), in: RoundedRectangle(cornerRadius: 9))
                Text("Agent Mail").font(.system(size: 15, weight: .semibold))
            }
            .padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 5) {
                Text("Current mailbox")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.62))
                    .padding(.horizontal, 2)
                Menu {
                    ForEach(mailboxOptions) { option in
                        Button {
                            onSelectProject(option.url)
                        } label: {
                            HStack {
                                Text(verbatim: option.title)
                                if MailboxRegistry.standardized(option.url) == MailboxRegistry.standardized(status.activeProject) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Add mailbox folder…") {
                        chooseMailboxDirectory()
                    }
                } label: {
                    Text(verbatim: currentTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .padding(.vertical, 6).padding(.horizontal, 9)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.16)))
            }
            .padding(.bottom, 4)
            navigationButton("Mailbox", icon: "tray", isSettings: false)
            navigationButton("Settings", icon: "gearshape", isSettings: true)
            Spacer(minLength: 16)
            Button(action: openTUI) {
                Label("Open TUI", systemImage: "terminal")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 9).padding(.horizontal, 10)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
        .foregroundColor(.white)
        .colorScheme(.dark)
        .padding(15)
        .frame(width: 178)
        .frame(maxHeight: .infinity)
        .background(Color(red: 0.09, green: 0.14, blue: 0.22))
    }

    private func chooseMailboxDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = localizedText("Select mailbox folder")
        panel.message = localizedText("Select a directory containing .agent-mail/store.sqlite")
        if panel.runModal() == .OK, let selected = panel.url {
            if !onAddProject(selected) {
                navigation.invalidProjectAlert = true
            }
        }
    }

    private func navigationButton(_ title: LocalizedStringKey, icon: String, isSettings: Bool) -> some View {
        let selected = navigation.showSettings == isSettings
        return Button {
            navigation.showSettings = isSettings
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8).padding(.horizontal, 10)
                .background(selected ? Color.white.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var header: some View {
        let flow = WorkspaceData.summarizeCommunication(
            messages: navigation.mailbox.messages,
            selectedThreadKey: navigation.mailbox.selectedThreadKey,
            selectedMessageID: navigation.mailbox.selection,
            snapshot: status.snapshot
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(navigation.showSettings ? "Settings" : "Mailbox")
                    .font(.system(size: 20, weight: .semibold))
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(status.activeProject.path, forType: .string)
                    navigation.copiedPath = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        navigation.copiedPath = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: navigation.copiedPath ? "checkmark" : "folder")
                            .font(.system(size: 10))
                            .foregroundColor(navigation.copiedPath ? .green : .secondary)
                        Text(verbatim: status.activeProject.path)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 360, alignment: .leading)
                .help(navigation.copiedPath ? localizedText("Copied") : "\(status.activeProject.path) — \(localizedText("Copy mailbox path"))")
                Spacer(minLength: 8)
                if !navigation.showSettings {
                    Button {
                        navigation.mailbox.refreshID += 1
                        refreshStatus()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.regular)
                    Button {
                        navigation.showComposer = true
                    } label: {
                        Label("New Read-only Task", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
            }
            if !navigation.showSettings {
                CommunicationChannelView(
                    flow: flow,
                    antigravity: status.snapshot?.antigravity,
                    codex: status.snapshot?.codex,
                    pendingApprovals: status.snapshot?.pendingApprovals,
                    onSelectThread: { threadKey, messageID in
                        navigation.mailbox.focusThread(key: threadKey, messageID: messageID)
                    }
                )
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

private struct CommunicationChannelView: View {
    let flow: CommunicationFlowSnapshot
    let antigravity: BridgeStatus?
    let codex: BridgeStatus?
    let pendingApprovals: Int64?
    let onSelectThread: (String?, String?) -> Void

    private var linkTint: Color {
        switch flow.phase {
        case .queued, .processing: return .accentColor
        case .delivered: return .green
        case .error: return .red
        case .approvalBlocked: return .orange
        case .idle: return .secondary
        }
    }

    private var statusSymbol: String {
        switch flow.phase {
        case .queued: return "paperplane.fill"
        case .processing: return "bolt.horizontal.fill"
        case .delivered: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .approvalBlocked: return "lock.shield.fill"
        case .idle: return "circle.dotted"
        }
    }

    private var isLivePhase: Bool {
        flow.phase == .queued || flow.phase == .processing || flow.phase == .error || flow.phase == .approvalBlocked
    }

    private var antigravityHighlighted: Bool {
        guard isLivePhase else { return false }
        return (flow.direction == .antigravityToCodex && flow.phase == .queued)
            || (flow.direction == .codexToAntigravity && (flow.phase == .processing || flow.phase == .error))
    }

    private var codexHighlighted: Bool {
        guard isLivePhase else { return false }
        return (flow.direction == .antigravityToCodex && (flow.phase == .processing || flow.phase == .queued || flow.phase == .error))
            || (flow.direction == .codexToAntigravity && flow.phase == .queued)
    }

    var body: some View {
        HStack(spacing: 10) {
            agentNodeCard(
                title: "Antigravity",
                symbol: "sparkles",
                gradient: [Color(red: 0.24, green: 0.44, blue: 0.96), Color(red: 0.47, green: 0.32, blue: 0.92)],
                bridge: antigravity,
                highlighted: antigravityHighlighted
            )
            centerLink
            agentNodeCard(
                title: "Codex",
                symbol: "chevron.left.forwardslash.chevron.right",
                gradient: [Color(red: 0.06, green: 0.62, blue: 0.56), Color(red: 0.10, green: 0.48, blue: 0.72)],
                bridge: codex,
                highlighted: codexHighlighted
            )
            Divider()
                .frame(height: 30)
                .padding(.horizontal, 2)
            approvalBadge
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.09)))
    }

    private var approvalBadge: some View {
        let count = pendingApprovals ?? 0
        let active = count > 0
        let tint: Color = active ? .orange : .secondary
        return HStack(spacing: 7) {
            Image(systemName: active ? "exclamationmark.shield.fill" : "checkmark.shield")
                .font(.system(size: 14))
                .foregroundColor(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(active ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Pending approvals")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Text(pendingApprovals.map(String.init) ?? "—")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(active ? .orange : .primary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(minWidth: 112, alignment: .leading)
        .background(active ? Color.orange.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(active ? Color.orange.opacity(0.4) : Color.clear)
        )
        .accessibilityElement(children: .combine)
    }

    private func agentNodeCard(
        title: String,
        symbol: String,
        gradient: [Color],
        bridge: BridgeStatus?,
        highlighted: Bool
    ) -> some View {
        let running = bridge?.state == "Running"
        let cursor = bridge?.cursor.map(String.init) ?? "—"
        let subtitle: String
        if flow.isManualCliMode {
            subtitle = cursor == "—"
                ? localizedText("CLI shared mode")
                : localizedFormat("CLI mode · Cursor %@", cursor)
        } else {
            let stateText = bridge?.state ?? localizedText("Checking…")
            subtitle = "\(stateText) · Cursor \(cursor)"
        }
        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 26, height: 26)
                .background(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Circle()
                        .fill(running ? Color.green : (flow.isManualCliMode ? Color.accentColor : Color.secondary.opacity(0.5)))
                        .frame(width: 6, height: 6)
                }
                Text(verbatim: subtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(minWidth: 152, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(highlighted ? linkTint.opacity(0.75) : Color.primary.opacity(0.09), lineWidth: highlighted ? 1.5 : 1)
        )
    }

    private var centerLink: some View {
        let isAnimating = flow.phase == .queued || flow.phase == .processing
        return ZStack {
            if isAnimating {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                    let raw = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                    let progress = flow.direction == .codexToAntigravity ? (1.0 - raw) : raw
                    linkTrack(pulseProgress: CGFloat(progress))
                }
            } else {
                linkTrack(pulseProgress: nil)
            }

            Button {
                onSelectThread(flow.activeThreadKey, flow.activeMessageID)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 10, weight: .semibold))
                    Text(verbatim: flow.statusLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundColor(flow.phase == .idle ? .secondary : linkTint)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(linkTint.opacity(flow.phase == .idle ? 0.25 : 0.55), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(flow.activeThreadKey == nil && flow.activeMessageID == nil)
            .help(flow.detailLabel)
        }
        .frame(minWidth: 190, maxWidth: .infinity, minHeight: 28, maxHeight: 28)
    }

    private func linkTrack(pulseProgress: CGFloat?) -> some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let y = geometry.size.height / 2
            let leftX: CGFloat = 6
            let rightX = max(leftX + 12, w - 6)
            let dashed = flow.phase == .queued || flow.phase == .error || flow.phase == .approvalBlocked || flow.phase == .idle
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: leftX, y: y))
                    path.addLine(to: CGPoint(x: rightX, y: y))
                }
                .stroke(
                    linkTint.opacity(flow.phase == .idle ? 0.35 : 0.78),
                    style: StrokeStyle(lineWidth: flow.phase == .idle ? 1.5 : 2, dash: dashed ? [5, 4] : [])
                )

                Circle()
                    .fill(linkTint.opacity(flow.phase == .idle ? 0.45 : 0.9))
                    .frame(width: 6, height: 6)
                    .position(x: leftX, y: y)

                Circle()
                    .fill(linkTint.opacity(flow.phase == .idle ? 0.45 : 0.9))
                    .frame(width: 6, height: 6)
                    .position(x: rightX, y: y)

                if flow.direction == .antigravityToCodex {
                    Path { path in
                        path.move(to: CGPoint(x: rightX - 9, y: y - 4.5))
                        path.addLine(to: CGPoint(x: rightX - 2, y: y))
                        path.addLine(to: CGPoint(x: rightX - 9, y: y + 4.5))
                    }
                    .stroke(linkTint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                } else if flow.direction == .codexToAntigravity {
                    Path { path in
                        path.move(to: CGPoint(x: leftX + 9, y: y - 4.5))
                        path.addLine(to: CGPoint(x: leftX + 2, y: y))
                        path.addLine(to: CGPoint(x: leftX + 9, y: y + 4.5))
                    }
                    .stroke(linkTint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                if let pulseProgress {
                    let span = rightX - leftX - 12
                    let px = leftX + 6 + max(0, span) * pulseProgress
                    Circle()
                        .fill(linkTint)
                        .frame(width: 8, height: 8)
                        .shadow(color: linkTint.opacity(0.6), radius: 3)
                        .position(x: px, y: y)
                }
            }
        }
    }
}

private final class WorkspaceNavigation: ObservableObject {
    @Published var showSettings = false
    @Published var showComposer = false
    @Published var invalidProjectAlert = false
    @Published var copiedPath = false
    let mailbox = MailboxState()
}

private enum MessageFilter: String, CaseIterable {
    case all = "All"
    case active = "Active"
    case review = "Review"
    case done = "Done"
    case error = "Errors"

    var label: String { localizedText(rawValue) }

    func includes(_ thread: ConversationThreadSummary) -> Bool {
        switch self {
        case .all: return true
        case .active: return thread.stage.filterBucket == "active"
        case .review: return thread.stage.filterBucket == "review"
        case .done: return thread.stage.filterBucket == "done"
        case .error: return thread.stage.filterBucket == "error"
        }
    }
}

private final class MailboxState: ObservableObject {
    @Published var messages: [MailMessage] = []
    @Published var selectedThreadKey: String?
    @Published var selection: MailMessage.ID?
    @Published var search = ""
    @Published var filter = MessageFilter.all
    @Published var threadID: String?
    @Published var focusedTaskID: String?
    @Published var loadedThreadID: String?
    @Published var conversationState = ConversationLoadState.loading
    @Published var loadedConversationKey: String?
    @Published var listError: String?
    @Published var refreshID = 0
    @Published var loading = true
    @Published var hasLoaded = false
    @Published var copiedMessageID: String?

    func showThread(_ threadID: String, taskID: String?, messageID: String) {
        search = ""
        filter = .all
        self.threadID = nil
        focusedTaskID = taskID
        selectedThreadKey = threadID
        selection = messageID
        refreshID += 1
    }

    func focusThread(key: String?, messageID: String?) {
        search = ""
        filter = .all
        threadID = nil
        focusedTaskID = nil
        if let key { selectedThreadKey = key }
        if let messageID { selection = messageID }
    }

    func resetForProjectSwitch() {
        messages = []
        selectedThreadKey = nil
        selection = nil
        search = ""
        filter = .all
        threadID = nil
        focusedTaskID = nil
        loadedThreadID = nil
        conversationState = .loading
        loadedConversationKey = nil
        listError = nil
        loading = true
        hasLoaded = false
        refreshID += 1
    }
}

private enum ConversationLoadState: Equatable {
    case loading
    case loaded([ConversationMessage])
    case unavailable(String)
}

private struct MessagesView: View {
    let data: WorkspaceData
    let snapshot: Snapshot?
    @ObservedObject var state: MailboxState
    let isActive: Bool

    private struct Query: Equatable {
        let projectPath: String
        let threadID: String?
        let refreshID: Int
    }

    private struct ConversationQuery: Equatable {
        let projectPath: String
        let threadKey: String?
        let refreshID: Int
    }

    private struct PollingKey: Equatable {
        let projectPath: String
        let threadID: String?
        let active: Bool
    }

    private var currentMessages: [MailMessage] {
        state.loadedThreadID == state.threadID ? state.messages : []
    }

    private var allThreads: [ConversationThreadSummary] {
        WorkspaceData.buildThreads(from: currentMessages, snapshot: snapshot)
    }

    private var visibleThreads: [ConversationThreadSummary] {
        let search = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return allThreads.filter { thread in
            guard state.filter.includes(thread) else { return false }
            if search.isEmpty { return true }
            if thread.title.localizedStandardContains(search)
                || thread.latestPreview.localizedStandardContains(search)
                || thread.stageLabel.localizedStandardContains(search)
                || thread.id.localizedStandardContains(search) {
                return true
            }
            return currentMessages.contains {
                WorkspaceData.threadKey(for: $0) == thread.id && $0.matches(search)
            }
        }
    }

    var body: some View {
        let threads = visibleThreads
        let selectedThread = threads.first(where: { $0.id == state.selectedThreadKey })
            ?? allThreads.first(where: { $0.id == state.selectedThreadKey })
        let query = Query(projectPath: data.database.project.path, threadID: state.threadID, refreshID: state.refreshID)
        let convoQuery = ConversationQuery(
            projectPath: query.projectPath,
            threadKey: selectedThread?.id ?? state.selectedThreadKey,
            refreshID: state.refreshID
        )
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                filters(visibleCount: threads.count, totalCount: allThreads.count).padding(13)
                Divider()
                if threads.isEmpty {
                    emptyList
                } else {
                    List(selection: $state.selectedThreadKey) {
                        ForEach(threads) { thread in
                            threadRow(thread).tag(thread.id)
                        }
                    }
                    .listStyle(.plain)
                    .accessibilityLabel("Conversations")
                }
            }
            .frame(width: 316)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            detail(selectedThread)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: query) { await loadMessages(query) }
        .task(id: convoQuery) { await loadConversation(for: selectedThread) }
        .task(id: PollingKey(projectPath: query.projectPath, threadID: query.threadID, active: isActive)) {
            guard isActive else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                if !Task.isCancelled { state.refreshID += 1 }
            }
        }
        .onChange(of: isActive) { active in
            if active { state.refreshID += 1 }
        }
        .onChange(of: state.selectedThreadKey) { nextKey in
            if let nextKey, let matched = allThreads.first(where: { $0.id == nextKey }) {
                state.selection = matched.latestMessage.id
            }
        }
        .onChange(of: state.filter) { _ in clearHiddenSelection() }
        .onChange(of: state.search) { _ in clearHiddenSelection() }
    }

    private func filters(visibleCount: Int, totalCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search conversations, content, or participants", text: $state.search).textFieldStyle(.plain)
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundColor(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(8)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12)))
            Picker("Filter", selection: $state.filter) {
                ForEach(MessageFilter.allCases, id: \.self) { filter in
                    Text(verbatim: filter.label).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Text(verbatim: localizedFormat("%lld threads · %lld shown", Int64(totalCount), Int64(visibleCount)))
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 0)
            }
            if let error = state.listError {
                Text(verbatim: error).font(.caption).foregroundColor(.orange)
            }
        }
    }

    private var emptyList: some View {
        VStack(spacing: 9) {
            if state.loading || state.loadedThreadID != state.threadID {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 23))
                Text(verbatim: state.listError != nil
                     ? localizedText("Conversations unavailable")
                     : allThreads.isEmpty
                     ? localizedText("No conversations yet")
                     : localizedText("No matching conversations"))
            }
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func threadRow(_ thread: ConversationThreadSummary) -> some View {
        let stageTint = stageColor(thread.stage)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if thread.unreadForParticipant {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                }
                Text(verbatim: thread.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: formattedDate(thread.lastTimestamp))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Text(verbatim: "\(thread.latestSpeaker): \(thread.latestPreview)")
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)

            HStack(spacing: 6) {
                Text(verbatim: thread.stageLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(stageTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(stageTint.opacity(0.12), in: Capsule())
                Spacer(minLength: 4)
                Text(verbatim: localizedFormat("%lld msgs", Int64(thread.messageCount)))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 7)
    }

    @ViewBuilder private func detail(_ thread: ConversationThreadSummary?) -> some View {
        if let thread {
            VStack(alignment: .leading, spacing: 0) {
                conversationHeader(thread)
                Divider()
                conversationBody(thread: thread)
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 28))
                Text("Select a conversation on the left").font(.headline)
            }
            .foregroundColor(.secondary)
        }
    }

    private func conversationHeader(_ thread: ConversationThreadSummary) -> some View {
        let stageTint = stageColor(thread.stage)
        let activeMessage = thread.latestMessage
        let selectedItemBody: String? = {
            if case .loaded(let items) = state.conversationState {
                if let selectedID = state.selection, let hit = items.first(where: { $0.id == selectedID }) {
                    return hit.body
                }
                return items.last?.body
            }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: thread.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(thread.title)
                    Text(verbatim: localizedFormat("%lld messages · Updated %@", Int64(thread.messageCount), formattedDate(thread.lastTimestamp)))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Menu {
                    if let threadID = thread.threadID {
                        Button("Copy thread ID") { copy(threadID) }
                    }
                    Button("Copy latest message ID") { copy(activeMessage.id) }
                    if let body = selectedItemBody {
                        Button("Copy selected body") { copy(body) }.disabled(body.isEmpty)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .fixedSize()
                .accessibilityLabel("Session actions")
            }

            HStack(spacing: 8) {
                Text(verbatim: thread.stageLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(stageTint)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 7)
                    .background(stageTint.opacity(0.14), in: Capsule())
                Text(verbatim: thread.nextStepHint)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    ForEach(thread.steps) { step in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(progressDotColor(step.state))
                                .frame(width: 5.5, height: 5.5)
                            Text(verbatim: step.title)
                                .font(.system(size: 10.5, weight: step.state == .active ? .semibold : .regular))
                                .foregroundColor(step.state == .pending ? .secondary : .primary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(stageTint.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stageTint.opacity(0.18)))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private func conversationBody(thread: ConversationThreadSummary) -> some View {
        switch state.conversationState {
        case .loading:
            VStack {
                Spacer()
                ProgressView("Loading conversation…").controlSize(.small)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable(let reason):
            VStack {
                Spacer()
                Text(verbatim: reason).foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let items):
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { item in
                            conversationBubble(item, isSelected: item.id == state.selection)
                                .id(item.id)
                        }
                        if thread.stage != .completed {
                            stageProgressFooter(for: thread)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .accessibilityLabel("Message body")
                .onAppear {
                    if let target = state.selection ?? items.last?.id {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: state.selection) { nextID in
                    if let nextID {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(nextID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func conversationBubble(_ item: ConversationMessage, isSelected: Bool) -> some View {
        let msg = item.message
        let rightAligned = isCodexSide(msg.sender)
        let isCopied = state.copiedMessageID == msg.id
        let bubbleBg: Color = {
            if msg.type == "error" { return Color.red.opacity(0.06) }
            if msg.type == "done" { return Color.green.opacity(0.06) }
            return rightAligned ? Color(red: 0.06, green: 0.56, blue: 0.56).opacity(0.06)
                                : Color.accentColor.opacity(0.06)
        }()
        let borderTint: Color = {
            if isSelected { return .accentColor }
            if msg.type == "error" { return Color.red.opacity(0.35) }
            if msg.type == "done" { return Color.green.opacity(0.32) }
            return Color.primary.opacity(0.11)
        }()

        return HStack(alignment: .top, spacing: 10) {
            if rightAligned {
                Spacer(minLength: 28)
            } else {
                participantAvatar(for: msg.sender)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(verbatim: senderDisplayName(msg.sender))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(senderColor(msg.sender))
                    Text(verbatim: kind(msg.type))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(tint(msg.type))
                        .padding(.vertical, 2)
                        .padding(.horizontal, 6)
                        .background(tint(msg.type).opacity(0.12), in: Capsule())
                    if let deliveryBadge = bubbleDeliveryLabel(for: msg) {
                        Text(verbatim: deliveryBadge)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(verbatim: formattedDate(msg.timestamp))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Button {
                        copy(item.body)
                        state.copiedMessageID = msg.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            if state.copiedMessageID == msg.id {
                                state.copiedMessageID = nil
                            }
                        }
                    } label: {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: isCopied ? .semibold : .regular))
                            .foregroundColor(isCopied ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isCopied ? localizedText("Copied") : localizedText("Copy message body"))
                }

                if item.body.isEmpty {
                    Text("This message has no body.")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                } else {
                    Text(displayBody(item.body))
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            .frame(maxWidth: 720, alignment: .leading)
            .background(bubbleBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(borderTint, lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture {
                if state.selection != msg.id {
                    state.selection = msg.id
                }
            }

            if rightAligned {
                participantAvatar(for: msg.sender)
            } else {
                Spacer(minLength: 28)
            }
        }
    }

    private func stageProgressFooter(for thread: ConversationThreadSummary) -> some View {
        let stageTint = stageColor(thread.stage)
        let rightAligned = isCodexSide(thread.latestMessage.recipient)
        return HStack(spacing: 6) {
            if rightAligned { Spacer() }
            Image(systemName: thread.stage == .failed ? "exclamationmark.triangle.fill" : "clock")
                .font(.system(size: 11))
            Text(verbatim: thread.nextStepHint)
                .font(.system(size: 11, weight: .medium))
            if !rightAligned { Spacer() }
        }
        .foregroundColor(stageTint)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(stageTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func participantAvatar(for sender: String) -> some View {
        let symbolName: String
        let gradient: [Color]
        switch sender {
        case "codex@local":
            symbolName = "chevron.left.forwardslash.chevron.right"
            gradient = [Color(red: 0.06, green: 0.62, blue: 0.56), Color(red: 0.10, green: 0.48, blue: 0.72)]
        case "antigravity@local":
            symbolName = "sparkles"
            gradient = [Color(red: 0.24, green: 0.44, blue: 0.96), Color(red: 0.47, green: 0.32, blue: 0.92)]
        default:
            symbolName = "person.fill"
            gradient = [Color.orange, Color(red: 0.85, green: 0.45, blue: 0.12)]
        }
        return Image(systemName: symbolName)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    private func isCodexSide(_ address: String) -> Bool {
        address == "codex@local"
    }

    private func senderDisplayName(_ address: String) -> String {
        switch address {
        case "codex@local": return "Codex"
        case "antigravity@local": return "Antigravity"
        case "human@local": return "Human"
        default: return address
        }
    }

    private func senderColor(_ address: String) -> Color {
        switch address {
        case "codex@local": return Color(red: 0.06, green: 0.56, blue: 0.52)
        case "antigravity@local": return Color(red: 0.28, green: 0.44, blue: 0.92)
        default: return .orange
        }
    }

    private func stageColor(_ stage: ThreadProgressStage) -> Color {
        switch stage {
        case .waitingAccept, .inProgress: return .accentColor
        case .waitingReview, .approvalBlocked: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }

    private func progressDotColor(_ state: StepState) -> Color {
        switch state {
        case .done: return .green
        case .active: return .accentColor
        case .error: return .red
        case .pending: return .secondary.opacity(0.4)
        }
    }

    private func bubbleDeliveryLabel(for message: MailMessage) -> String? {
        let raw = message.delivery.lowercased()
        switch message.type {
        case "task":
            switch raw {
            case "pending": return localizedText("Pending claim")
            case "claimed": return localizedText("In progress")
            case "acked": return localizedText("Acknowledged")
            default: return nil
            }
        case "done":
            return raw == "acked" ? localizedText("Accepted") : localizedText("Pending review")
        case "error":
            return raw == "acked" ? localizedText("Error acknowledged") : localizedText("Needs attention")
        default:
            return nil
        }
    }

    @MainActor private func clearHiddenSelection() {
        guard state.loadedThreadID == state.threadID, let selectedKey = state.selectedThreadKey else { return }
        if !visibleThreads.contains(where: { $0.id == selectedKey }) {
            state.selectedThreadKey = nil
            state.selection = nil
        }
    }

    @MainActor private func loadMessages(_ query: Query) async {
        if !state.hasLoaded || state.loadedThreadID != query.threadID {
            state.loading = true
        }
        let data = data
        let result = await Task.detached { Result { try data.messages(threadID: query.threadID) } }.value
        guard !Task.isCancelled, state.threadID == query.threadID, state.refreshID == query.refreshID else { return }
        if state.loading { state.loading = false }
        if !state.hasLoaded { state.hasLoaded = true }
        switch result {
        case .success(let loaded):
            if state.listError != nil { state.listError = nil }
            if state.messages != loaded { state.messages = loaded }
            if state.loadedThreadID != query.threadID { state.loadedThreadID = query.threadID }
            clearHiddenSelection()
            if state.selectedThreadKey == nil, let latest = visibleThreads.first {
                state.selectedThreadKey = latest.id
                state.selection = latest.latestMessage.id
            }
        case .failure(let error):
            let message = error.localizedDescription
            if state.listError != message { state.listError = message }
        }
    }

    @MainActor private func loadConversation(for thread: ConversationThreadSummary?) async {
        guard let thread else {
            state.loadedConversationKey = nil
            state.conversationState = .loading
            return
        }
        let convoKey = "\(data.database.project.path)::\(thread.id)"
        if state.loadedConversationKey != convoKey {
            state.conversationState = .loading
        }
        let anchor = thread.latestMessage
        let data = data
        let result = await Task.detached { Result { try data.conversation(for: anchor) } }.value
        guard !Task.isCancelled, state.selectedThreadKey == thread.id else { return }
        state.loadedConversationKey = convoKey
        switch result {
        case .success(let items):
            let next: ConversationLoadState = .loaded(
                items.isEmpty ? [ConversationMessage(message: anchor, body: "")] : items
            )
            if state.conversationState != next {
                state.conversationState = next
            }
        case .failure(let error):
            state.conversationState = .unavailable(error.localizedDescription)
        }
    }

    private func kind(_ type: String) -> String {
        switch type {
        case "task": return localizedText("Task")
        case "done": return localizedText("Receipt")
        case "error": return localizedText("Error report")
        default: return type
        }
    }

    private func symbol(_ type: String) -> String {
        switch type {
        case "task": return "list.bullet.rectangle"
        case "done": return "checkmark"
        case "error": return "exclamationmark.triangle"
        default: return "envelope"
        }
    }

    private func tint(_ type: String) -> Color {
        switch type {
        case "task": return .accentColor
        case "done": return .green
        case "error": return .red
        default: return .secondary
        }
    }

    private func route(_ message: MailMessage) -> String {
        func name(_ address: String) -> String {
            switch address {
            case "codex@local": return "Codex"
            case "antigravity@local": return "Antigravity"
            default: return address
            }
        }
        return "\(name(message.sender)) → \(name(message.recipient))"
    }

    private func deliveryTitle(_ status: String) -> String {
        status == "acked" ? "Acknowledged" : status.capitalized
    }

    private func formattedDate(_ timestamp: String) -> String {
        let date = try? Date(timestamp, strategy: .iso8601)
        return date?.formatted(.dateTime.month(.abbreviated).day().hour().minute()) ?? timestamp
    }

    private func displayBody(_ text: String) -> AttributedString {
        // Keep Markdown styling and strip link attributes so received content cannot launch a URL.
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var styled = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }
        let links = styled.runs.filter { $0.link != nil }.map(\.range)
        for range in links { styled[range].link = nil }
        return styled
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct NewTaskView: View {
    let sender: ReadOnlyTaskSender
    let didSend: (SubmittedTask) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = Draft()

    private final class Draft: ObservableObject {
        let threadID = ReadOnlyTaskSender.newThreadID()
        @Published var recipient = TaskRecipient.codex
        @Published var instructions = ""
        @Published var sending = false
        @Published var error: String?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Read-only Task").font(.system(size: 22, weight: .semibold))
            Picker("Send to", selection: $draft.recipient) {
                ForEach(TaskRecipient.allCases) { recipient in
                    Text(recipient.title).tag(recipient)
                }
            }
            .pickerStyle(.segmented)
            .disabled(draft.sending || draft.error != nil)
            Text("Task instructions").font(.headline)
            TextEditor(text: $draft.instructions)
                .font(.body)
                .frame(minHeight: 130, idealHeight: 160)
                .padding(5)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.18)))
                .accessibilityLabel("Task instructions")
                .disabled(draft.sending || draft.error != nil)
            Text("Sent as human@local. The reply will appear in this task’s conversation.")
                .font(.caption).foregroundColor(.secondary)
            if let error = draft.error {
                Text(verbatim: error).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if draft.sending { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(draft.sending)
                Button(draft.error == nil ? "Send read-only task" : "Retry") { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.sending || draft.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 510)
        .interactiveDismissDisabled(draft.sending)
    }

    @MainActor private func submit() async {
        guard !draft.sending else { return }
        draft.sending = true
        let sender = sender
        let recipient = draft.recipient
        let body = draft.instructions
        let threadID = draft.threadID
        let result = await Task.detached { Result { try sender.send(to: recipient, body: body, threadID: threadID) } }.value
        draft.sending = false
        switch result {
        case .success(let task): didSend(task)
        case .failure(let error): draft.error = error.localizedDescription
        }
    }
}

private struct WorkspaceSettingsView: View {
    let settings: LeaseSettings
    let refreshChanged: () -> Void
    let showAbout: () -> Void
    @AppStorage(StatusRefreshPreference.key) private var refreshSeconds = StatusRefreshPreference.baseline
    @StateObject private var state = SettingsState()

    private final class SettingsState: ObservableObject {
        @Published var savedLease: Int?
        @Published var leaseInput = ""
        @Published var feedback = ""
        @Published var busy = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GroupBox("Menu bar") {
                Picker("Status refresh interval", selection: $refreshSeconds) {
                    ForEach(StatusRefreshPreference.choices, id: \.self) { value in
                        Text(verbatim: localizedFormat("%lld seconds", Int64(value))).tag(value)
                    }
                }
                .fixedSize().onChange(of: refreshSeconds) { _ in refreshChanged() }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("Project") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Claim lease (seconds)")
                        TextField("Claim lease (seconds)", text: $state.leaseInput)
                            .labelsHidden().frame(width: 100).disabled(state.busy || state.savedLease == nil)
                        Button("Save") { Task { await updateLease(saving: true) } }
                            .disabled(state.busy || state.savedLease == nil || state.leaseInput == state.savedLease.map(String.init))
                        Button("Reload") { Task { await updateLease(saving: false) } }.disabled(state.busy)
                    }
                    Text("Applies to future message claims. Execution and approval policies can be managed in Agent Mail TUI.")
                        .font(.caption).foregroundColor(.secondary)
                    if !state.feedback.isEmpty { Text(verbatim: state.feedback).font(.caption) }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("Application") {
                HStack {
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("Desktop version").foregroundColor(.secondary)
                        Text(verbatim: version).monospacedDigit()
                    }
                    Spacer()
                    Button("About Agent Mail", action: showAbout)
                }
                .padding(8)
            }
            Spacer()
        }
        .padding(16)
        .task { if state.savedLease == nil { await updateLease(saving: false) } }
    }

    @MainActor private func updateLease(saving: Bool) async {
        guard !state.busy else { return }
        state.busy = true
        state.feedback = ""
        let settings = settings
        let input = state.leaseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = await Task.detached { Result { try saving ? settings.save(input) : settings.load() } }.value
        state.busy = false
        switch result {
        case .success(let value):
            state.savedLease = value
            state.leaseInput = String(value)
            if saving { state.feedback = localizedText("Saved.") }
        case .failure(let error): state.feedback = error.localizedDescription
        }
    }
}
