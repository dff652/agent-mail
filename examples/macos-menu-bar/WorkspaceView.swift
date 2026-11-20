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
    let data: WorkspaceData
    let settings: LeaseSettings
    let taskSender: ReadOnlyTaskSender
    @ObservedObject var status: WorkspaceStatus
    let refreshChanged: () -> Void
    let refreshStatus: () -> Void
    let openTUI: () -> Void
    let showAbout: () -> Void
    @StateObject private var navigation = WorkspaceNavigation()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                header
                Divider()
                if navigation.showSettings {
                    WorkspaceSettingsView(settings: settings, refreshChanged: refreshChanged, showAbout: showAbout)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    MessagesView(data: data, state: navigation.mailbox)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(isPresented: $navigation.showComposer) {
            NewTaskView(sender: taskSender) { submitted in
                navigation.showSettings = false
                navigation.mailbox.showThread(submitted.threadID, taskID: submitted.taskID, messageID: submitted.id)
                navigation.showComposer = false
                refreshStatus()
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 31, height: 31)
                    .background(Color(red: 0.18, green: 0.34, blue: 0.54), in: RoundedRectangle(cornerRadius: 9))
                Text("Agent Mail").font(.system(size: 15, weight: .semibold))
            }
            .padding(.bottom, 13)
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
        .padding(15)
        .frame(width: 170)
        .frame(maxHeight: .infinity)
        .background(Color(red: 0.09, green: 0.14, blue: 0.22))
    }

    private func navigationButton(_ title: String, icon: String, isSettings: Bool) -> some View {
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
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(navigation.showSettings ? "Settings" : "Mailbox")
                        .font(.system(size: 27, weight: .semibold))
                    Text(verbatim: data.database.project.path)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer()
                if !navigation.showSettings {
                    Button {
                        navigation.mailbox.refreshID += 1
                        refreshStatus()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.large)
                    Button {
                        navigation.showComposer = true
                    } label: {
                        Label("New Read-only Task", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            if !navigation.showSettings {
                HStack(spacing: 10) {
                    bridgeCard("Codex", state: status.snapshot?.codex)
                    bridgeCard("Antigravity", state: status.snapshot?.antigravity)
                    statusCard("Pending approvals", symbol: "checkmark.shield", tint: .orange,
                               summary: status.snapshot?.pendingApprovals.map(String.init) ?? "—")
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 17)
    }

    private func bridgeCard(_ title: String, state: BridgeStatus?) -> some View {
        let running = state?.state == "Running"
        let cursor = state?.cursor.map(String.init) ?? "—"
        return statusCard(
            title, symbol: running ? "checkmark.circle.fill" : "circle.dashed", tint: running ? .green : .secondary,
            summary: "\(state?.state ?? "Checking…") · Cursor \(cursor)"
        )
    }

    private func statusCard(_ title: String, symbol: String, tint: Color, summary: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundColor(tint)
                .frame(width: 31, height: 31)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(verbatim: summary).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.09)))
        .accessibilityElement(children: .combine)
    }
}

private final class WorkspaceNavigation: ObservableObject {
    @Published var showSettings = false
    @Published var showComposer = false
    let mailbox = MailboxState()
}

private enum MessageFilter: String, CaseIterable {
    case all = "All"
    case tasks = "Tasks"
    case replies = "Receipts"
    case errors = "Errors"

    func includes(_ type: String) -> Bool {
        switch self {
        case .all: return true
        case .tasks: return type == "task"
        case .replies: return type == "done"
        case .errors: return type == "error"
        }
    }
}

private final class MailboxState: ObservableObject {
    @Published var messages: [MailMessage] = []
    @Published var selection: MailMessage.ID?
    @Published var search = ""
    @Published var filter = MessageFilter.all
    @Published var threadID: String?
    @Published var focusedTaskID: String?
    @Published var loadedThreadID: String?
    @Published var bodyState = MessageBody.loading
    @Published var loadedBodyID: MailMessage.ID?
    @Published var listError: String?
    @Published var refreshID = 0
    @Published var loading = true

    func showThread(_ threadID: String, taskID: String?, messageID: String) {
        search = ""
        filter = .all
        self.threadID = threadID
        focusedTaskID = taskID
        selection = messageID
        refreshID += 1
    }
}

private enum MessageBody {
    case loading, text(String), unavailable(String)
}

private struct MessagesView: View {
    let data: WorkspaceData
    @ObservedObject var state: MailboxState

    private struct Query: Equatable {
        let threadID: String?
        let refreshID: Int
    }

    private var currentMessages: [MailMessage] {
        state.loadedThreadID == state.threadID ? state.messages : []
    }

    private var visibleMessages: [MailMessage] {
        let search = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return currentMessages.filter {
            state.filter.includes($0.type) && $0.matches(search)
        }
    }

    var body: some View {
        let visible = visibleMessages
        let query = Query(threadID: state.threadID, refreshID: state.refreshID)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                filters(count: visible.count).padding(13)
                Divider()
                if visible.isEmpty {
                    emptyList
                } else {
                    List(selection: $state.selection) {
                        ForEach(visible) { message in
                            row(message).tag(message.id)
                        }
                    }
                    .listStyle(.plain)
                    .accessibilityLabel("Messages")
                }
            }
            .frame(width: 316)
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            detail(visible.first(where: { $0.id == state.selection }))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: query) { await loadMessages(query) }
        .task(id: state.selection) { await loadBody(state.selection) }
        .task(id: query.threadID) {
            guard query.threadID != nil else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                if !Task.isCancelled { state.refreshID += 1 }
            }
        }
        .onChange(of: state.filter) { _ in clearHiddenSelection() }
        .onChange(of: state.search) { _ in clearHiddenSelection() }
    }

    private func filters(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search messages", text: $state.search).textFieldStyle(.plain)
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundColor(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(8)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12)))
            Picker("Message type", selection: $state.filter) {
                ForEach(MessageFilter.allCases, id: \.self) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack {
                Text("\(count) of \(currentMessages.count) \(state.threadID == nil ? "recent messages" : "thread messages")")
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 0)
                if state.threadID != nil {
                    Button("Clear thread") {
                        state.threadID = nil
                        state.focusedTaskID = nil
                    }.controlSize(.small)
                }
            }
            threadStatus
            if let error = state.listError {
                Text(verbatim: error).font(.caption).foregroundColor(.orange)
            }
        }
    }

    @ViewBuilder private var threadStatus: some View {
        if state.threadID != nil, let taskID = state.focusedTaskID {
            let receipt = currentMessages.first { $0.taskID == taskID && ["done", "error"].contains($0.type) }
            HStack {
                if let receipt {
                    Label(receipt.type == "error" ? "Error receipt" : "Receipt received",
                          systemImage: receipt.type == "error" ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundColor(receipt.type == "error" ? .orange : .green)
                    Spacer(minLength: 0)
                    Button("Open receipt") {
                        state.search = ""
                        state.filter = .all
                        state.selection = receipt.id
                    }.controlSize(.small)
                } else {
                    Label("Waiting for receipt", systemImage: "clock").foregroundColor(.secondary)
                }
            }
            .font(.caption)
        }
    }

    private var emptyList: some View {
        VStack(spacing: 9) {
            if state.loading || state.loadedThreadID != state.threadID {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "tray").font(.system(size: 23))
                Text(state.listError != nil ? "Messages unavailable" : currentMessages.isEmpty ? "No messages" : "No matches")
            }
        }
        .foregroundColor(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ message: MailMessage) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol(message.type))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint(message.type))
                .frame(width: 28, height: 28)
                .background(tint(message.type).opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: message.preview.isEmpty ? kind(message.type) : message.preview)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(verbatim: route(message)).font(.caption).foregroundColor(.secondary).lineLimit(1)
                Text(verbatim: formattedDate(message.timestamp))
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 7)
    }

    @ViewBuilder private func detail(_ message: MailMessage?) -> some View {
        if let message {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(kind(message.type), systemImage: symbol(message.type))
                            .font(.system(size: 11, weight: .semibold)).foregroundColor(tint(message.type))
                            .padding(.vertical, 4).padding(.horizontal, 8)
                            .background(tint(message.type).opacity(0.12), in: Capsule())
                        if !message.delivery.isEmpty {
                            Text(verbatim: deliveryTitle(message.delivery)).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button("Copy message ID") { copy(message.id) }
                            if state.loadedBodyID == message.id, case .text(let text) = state.bodyState {
                                Button("Copy body") { copy(text) }.disabled(text.isEmpty)
                            }
                            if let threadID = message.threadID {
                                Button("Show related messages") {
                                    state.showThread(threadID, taskID: message.taskID, messageID: message.id)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .fixedSize()
                        .accessibilityLabel("Message actions")
                    }
                    Text(verbatim: route(message)).font(.system(size: 22, weight: .semibold))
                    Text(verbatim: formattedDate(message.timestamp)).font(.caption).foregroundColor(.secondary)
                }
                .padding(22)
                Divider()
                ScrollView {
                    bodyContent(message.id)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22)
                }
                .id(message.id)
                .accessibilityLabel("Message body")
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            VStack(spacing: 10) {
                Image(systemName: "envelope.open").font(.system(size: 28))
                Text("Select a message").font(.headline)
            }
            .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private func bodyContent(_ id: MailMessage.ID) -> some View {
        switch state.loadedBodyID == id ? state.bodyState : .loading {
        case .loading: ProgressView().controlSize(.small)
        case .text(let text):
            if text.isEmpty {
                Text("This message has no body.").foregroundColor(.secondary)
            } else {
                Text(displayBody(text)).font(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
            }
        case .unavailable(let reason): Text(verbatim: reason).foregroundColor(.secondary)
        }
    }

    @MainActor private func clearHiddenSelection() {
        guard state.loadedThreadID == state.threadID, let selected = state.selection else { return }
        if !visibleMessages.contains(where: { $0.id == selected }) { state.selection = nil }
    }

    @MainActor private func loadMessages(_ query: Query) async {
        state.loading = true
        let data = data
        let result = await Task.detached { Result { try data.messages(threadID: query.threadID) } }.value
        guard !Task.isCancelled, state.threadID == query.threadID, state.refreshID == query.refreshID else { return }
        state.loading = false
        switch result {
        case .success(let loaded):
            state.listError = nil
            state.messages = loaded
            state.loadedThreadID = query.threadID
            clearHiddenSelection()
        case .failure(let error): state.listError = error.localizedDescription
        }
    }

    @MainActor private func loadBody(_ id: MailMessage.ID?) async {
        state.bodyState = .loading
        guard let id else { return }
        let data = data
        let result = await Task.detached { Result { try data.body(for: id) } }.value
        guard !Task.isCancelled, id == state.selection else { return }
        state.loadedBodyID = id
        switch result {
        case .success(let text):
            state.bodyState = text.map(MessageBody.text) ?? .unavailable("This message is no longer available.")
        case .failure(let error): state.bodyState = .unavailable(error.localizedDescription)
        }
    }

    private func kind(_ type: String) -> String {
        type == "done" ? "Receipt" : type.capitalized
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
                        Text("\(value) seconds").tag(value)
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
            if saving { state.feedback = "Saved." }
        case .failure(let error): state.feedback = error.localizedDescription
        }
    }
}
