import AppKit
import Foundation
import SQLite3
import SwiftUI

private let fileManager = FileManager.default

private struct BridgeIdentity {
    let runner: String
    let title: String

    var recipient: String { "\(runner)@local" }
    var label: String { "org.agent-mail.bridge.\(runner)" }
    var consumerID: String { "wake:\(runner):\(recipient)" }

    static let codex = BridgeIdentity(runner: "codex", title: "Codex")
    static let antigravity = BridgeIdentity(runner: "antigravity", title: "Antigravity")
}

final class WorkspaceStatus: ObservableObject {
    @Published var snapshot: Snapshot?
}

private struct ServiceReport {
    var state = "Unavailable"
    var consumerID: String?
    var recipient: String?
}

private struct StatusReader {
    let project: URL

    func read() -> Snapshot {
        let codex = readService(.codex)
        let antigravity = readService(.antigravity)
        let counters = readCounters(codex, antigravity)
        return Snapshot(
            codex: BridgeStatus(state: codex.state, cursor: counters?.0),
            antigravity: BridgeStatus(state: antigravity.state, cursor: counters?.1),
            pendingApprovals: counters?.2
        )
    }

    private func flag(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private func projectMatches(_ path: String) -> Bool {
        URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath() == project
    }

    private func readService(_ identity: BridgeIdentity) -> ServiceReport {
        let plistURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(identity.label).plist")
        var report = ServiceReport(
            state: "Not loaded",
            consumerID: identity.consumerID,
            recipient: identity.recipient
        )

        if fileManager.fileExists(atPath: plistURL.path) {
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let directory = plist["WorkingDirectory"] as? String,
                  let arguments = plist["ProgramArguments"] as? [String],
                  flag("--runner", in: arguments) == identity.runner,
                  let recipient = flag("--recipient", in: arguments)
            else { return ServiceReport(state: "Invalid config") }
            guard projectMatches(directory),
                  projectMatches(flag("--path", in: arguments) ?? directory)
            else { return ServiceReport(state: "Other project") }
            report.recipient = recipient
            report.consumerID = flag("--consumer-id", in: arguments) ?? "wake:\(identity.runner):\(recipient)"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())/\(identity.label)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return ServiceReport() }
        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: deadline)
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        deadline.cancel()
        if process.terminationStatus == 113 || process.terminationStatus == 3 { return report }
        guard process.terminationStatus == 0, process.terminationReason == .exit else {
            report.state = "Unavailable"
            return report
        }

        func field(_ key: String) -> String? {
            let prefix = "\t\(key) = "
            guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }) else { return nil }
            return String(line.dropFirst(prefix.count))
        }
        if let loadedProject = field("working directory"), !projectMatches(loadedProject) {
            return ServiceReport(state: "Other project")
        }
        if let loadedPlist = field("path"),
           URL(fileURLWithPath: loadedPlist).resolvingSymlinksInPath() != plistURL.resolvingSymlinksInPath() {
            return ServiceReport(state: "Other config")
        }
        let state = field("state")
        report.state = state == "running" ? "Running" : state?.capitalized ?? "Loaded"
        return report
    }

    private func readCounters(_ codex: ServiceReport, _ antigravity: ServiceReport) -> (Int64?, Int64?, Int64)? {
        // One SQLite read snapshot for both cursors and the approval count.
        let sql = """
        SELECT
          CASE WHEN ?1 IS NOT NULL THEN COALESCE((
            SELECT last_sequence FROM outbox_consumers WHERE consumer_id = ?1 AND recipient = ?2
          ), 0) END,
          CASE WHEN ?3 IS NOT NULL THEN COALESCE((
            SELECT last_sequence FROM outbox_consumers WHERE consumer_id = ?3 AND recipient = ?4
          ), 0) END,
          (SELECT COUNT(*) FROM approvals WHERE status = 'pending')
        """
        let arguments = [codex.consumerID, codex.recipient, antigravity.consumerID, antigravity.recipient]
        return try? MailboxDatabase(project: project).query(sql, arguments: arguments) { statement in
            let result = sqlite3_step(statement)
            guard result == SQLITE_ROW else { throw WorkspaceError.database(result) }
            func cursor(_ index: Int32) -> Int64? {
                sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : sqlite3_column_int64(statement, index)
            }
            return (cursor(0), cursor(1), sqlite3_column_int64(statement, 2))
        }
    }
}

private final class MenuBarController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let reader: StatusReader
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let queue = DispatchQueue(label: "org.agent-mail.status.refresh", qos: .utility)
    private let codex = NSMenuItem(title: "Codex · Checking…", action: nil, keyEquivalent: "")
    private let antigravity = NSMenuItem(title: "Antigravity · Checking…", action: nil, keyEquivalent: "")
    private let approvals = NSMenuItem(title: "Pending approvals · —", action: nil, keyEquivalent: "")
    private var refreshInProgress = false
    private var timer: Timer?
    private var workspace: NSWindow?
    private var aboutPanel: NSPanel?
    private let workspaceStatus = WorkspaceStatus()

    init(reader: StatusReader) { self.reader = reader }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = item.button {
            if let envelope = NSImage(systemSymbolName: "envelope", accessibilityDescription: "Agent Mail") {
                envelope.isTemplate = true
                button.image = envelope
                button.imagePosition = .imageLeading
            } else {
                button.title = "AM"
            }
            button.toolTip = "Agent Mail"
            button.setAccessibilityLabel("Agent Mail")
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let name = NSMenuItem(title: reader.project.lastPathComponent, action: nil, keyEquivalent: "")
        name.toolTip = reader.project.path
        for row in [name, codex, antigravity, approvals] {
            row.isEnabled = false
        }
        menu.addItem(name)
        menu.addItem(.separator())
        menu.addItem(codex)
        menu.addItem(antigravity)
        menu.addItem(approvals)
        menu.addItem(.separator())
        for (title, action, key) in [
            ("Open Agent Mail", #selector(openWorkspace), "o"),
            ("Open Agent Mail TUI", #selector(openTUI), "t"),
            ("Refresh", #selector(refresh), "r"),
            (NSLocalizedString("About Agent Mail", comment: "Menu item for version and credits"), #selector(showAbout), ""),
            ("Quit Agent Mail Status", #selector(quit), "q"),
        ] {
            let actionItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
            actionItem.target = self
            menu.addItem(actionItem)
        }
        item.menu = menu
        refresh()
        scheduleRefresh()
        if CommandLine.arguments.contains("--open-window") { openWorkspace() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWorkspace()
        return true
    }

    private func scheduleRefresh() {
        timer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(StatusRefreshPreference.seconds), repeats: true) { [weak self] _ in
            self?.refresh()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    @objc private func refresh() {
        guard !refreshInProgress else { return }
        refreshInProgress = true
        let reader = reader
        queue.async { [weak self] in
            let snapshot = reader.read()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshInProgress = false
                self.workspaceStatus.snapshot = snapshot
                self.codex.title = self.title(.codex, snapshot.codex)
                self.antigravity.title = self.title(.antigravity, snapshot.antigravity)
                let pending = snapshot.pendingApprovals.map(String.init) ?? "—"
                self.approvals.title = "Pending approvals · \(pending)"
                self.item.button?.toolTip = snapshot.pendingApprovals == nil
                    ? "Agent Mail · Mailbox unavailable"
                    : "Agent Mail · \(pending) pending approvals"
                if self.item.button?.image != nil {
                    self.item.button?.title = (snapshot.pendingApprovals ?? 0) > 0 ? pending : ""
                }
            }
        }
    }

    private func title(_ identity: BridgeIdentity, _ status: BridgeStatus) -> String {
        let cursor = status.cursor.map(String.init) ?? "—"
        return "\(identity.title) · \(status.state) · Cursor \(cursor)"
    }

    @objc private func openWorkspace() {
        if workspace == nil {
            let cli = Bundle.main.object(forInfoDictionaryKey: "AgentMailExecutable") as? String
            let executable = cli.map { URL(fileURLWithPath: $0) }
            let data = WorkspaceData(database: MailboxDatabase(project: reader.project))
            let view = WorkspaceView(
                data: data,
                settings: LeaseSettings(project: reader.project, executable: executable),
                taskSender: ReadOnlyTaskSender(data: data, executable: executable),
                status: workspaceStatus,
                refreshChanged: { [weak self] in self?.scheduleRefresh() },
                refreshStatus: { [weak self] in self?.refresh() },
                openTUI: { [weak self] in self?.openTUI() },
                showAbout: { [weak self] in self?.showAbout() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1060, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = "Agent Mail — \(reader.project.lastPathComponent)"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentMinSize = NSSize(width: 900, height: 510)
            window.center()
            workspace = window
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        workspace?.makeKeyAndOrderFront(nil)
    }

    @objc private func showAbout() {
        if let aboutPanel, aboutPanel.isVisible {
            aboutPanel.makeKeyAndOrderFront(nil)
            return
        }
        let executable = Bundle.main.object(forInfoDictionaryKey: "AgentMailExecutable") as? String
        let content = NSHostingView(rootView: DesktopAboutView(
            cli: executable.map { URL(fileURLWithPath: $0) }, status: workspaceStatus,
            close: { [weak self] in self?.aboutPanel?.close() }
        ))
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        panel.title = NSLocalizedString("About Agent Mail", comment: "Window title for version and credits")
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.center()
        aboutPanel = panel
        refresh()
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func openTUI() {
        guard let script = Bundle.main.url(forResource: "Open Agent Mail", withExtension: "command") else {
            showLaunchError("The TUI launcher is missing from the app bundle.")
            return
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: configuration) { [weak self] _, error in
            if let error {
                DispatchQueue.main.async { [weak self] in self?.showLaunchError(error.localizedDescription) }
            }
        }
    }

    private func showLaunchError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Could not open Agent Mail TUI"
        alert.informativeText = text
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

@main private enum AgentMailStatus {
    static func main() throws {
        guard let path = Bundle.main.object(forInfoDictionaryKey: "AgentMailProject") as? String, path.hasPrefix("/") else {
            FileHandle.standardError.write(Data("AgentMailProject must be an absolute path\n".utf8))
            exit(1)
        }
        let reader = StatusReader(project: URL(fileURLWithPath: path, isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath())
        if CommandLine.arguments.dropFirst() == ["--snapshot"] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(reader.read()), as: UTF8.self))
            return
        }
        let application = NSApplication.shared
        let controller = MenuBarController(reader: reader)
        application.setActivationPolicy(.accessory)
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}
