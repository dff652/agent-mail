import AppKit
import SwiftUI

struct DesktopAboutView: View {
    let cli: URL?
    @ObservedObject var status: WorkspaceStatus
    let close: () -> Void
    @StateObject private var runtime = RuntimeInfo()

    private final class RuntimeInfo: ObservableObject {
        @Published var cliVersion: String?
        @Published var checking = true
        @Published var showingHistory = false
        @Published var copyResult = CopyResult.idle
    }

    private enum CopyResult {
        case idle, copied, failed

        var label: LocalizedStringKey {
            switch self {
            case .idle: return "Copy diagnostic summary"
            case .copied: return "Diagnostic summary copied"
            case .failed: return "Copy failed. Try again."
            }
        }
    }

    private let bundle = Bundle.main
    private let repository = URL(string: "https://github.com/dff652/agent-mail")!

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 50, height: 50)
                    .background(Color(red: 0.18, green: 0.34, blue: 0.54), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: field("CFBundleDisplayName") ?? "Agent Mail Status")
                        .font(.system(size: 23, weight: .semibold))
                    Text("macOS menu bar and desktop workspace").foregroundColor(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 11) {
                row("Desktop version", value: field("CFBundleShortVersionString"))
                row("Build number", value: field("CFBundleVersion"))
                row("Agent Mail CLI", value: runtime.cliVersion, checking: runtime.checking)
                row("Source revision", value: field("AgentMailSourceRevision"))
                if bundle.object(forInfoDictionaryKey: "AgentMailLocalChanges") as? Bool == true {
                    Text("Built with local source changes").font(.caption).foregroundColor(.secondary)
                }
                if let minimum = field("LSMinimumSystemVersion") {
                    row("Minimum system", value: "macOS \(minimum)")
                }
                row("License", value: "Apache-2.0")
            }
            Divider()
            if let copyright = field("NSHumanReadableCopyright") {
                Text(verbatim: copyright).font(.caption).foregroundColor(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 14) {
                Link("Source code", destination: repository)
                Link("Report an issue", destination: repository.appendingPathComponent("issues"))
                resourceLink("LICENSE", name: "LICENSE")
                resourceLink("NOTICE", name: "NOTICE")
                Spacer()
            }
            HStack(spacing: 10) {
                Button("Version history") { runtime.showingHistory = true }
                Button {
                    let report = DesktopDiagnostics(
                        bundle: bundle, cliVersion: runtime.cliVersion, snapshot: status.snapshot,
                        systemVersion: ProcessInfo.processInfo.operatingSystemVersion
                    )
                    runtime.copyResult = report.copy() ? .copied : .failed
                } label: {
                    Text(runtime.copyResult.label)
                }
                .disabled(runtime.checking || status.snapshot == nil)
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(25)
        .frame(width: 490)
        .sheet(isPresented: $runtime.showingHistory) { VersionHistoryView() }
        .task {
            let cli = cli
            runtime.cliVersion = await Task.detached { Self.readCLIVersion(cli) }.value
            runtime.checking = false
        }
    }

    private func field(_ key: String) -> String? {
        guard let value = bundle.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }

    private func row(_ label: LocalizedStringKey, value: String?, checking: Bool = false) -> some View {
        HStack {
            Text(label).foregroundColor(.secondary)
            Spacer()
            if let value {
                Text(verbatim: value).textSelection(.enabled)
            } else {
                Text(checking ? "Checking version…" : "Unavailable").foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder private func resourceLink(_ label: LocalizedStringKey, name: String) -> some View {
        if let url = bundle.url(forResource: name, withExtension: "txt") {
            Link(label, destination: url)
        }
    }

    nonisolated private static func readCLIVersion(_ cli: URL?) -> String? {
        guard let cli, FileManager.default.isExecutableFile(atPath: cli.path) else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = cli
        process.arguments = ["version"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: deadline)
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        let fields = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard process.terminationStatus == 0, fields.count >= 2, fields[0] == "agent-mail" else { return nil }
        return String(fields[1])
    }
}

private struct VersionHistoryView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Release: Identifiable {
        let id: String
        let notes: [String]
    }

    private let releases: [Release] = {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return contents.components(separatedBy: "\n## ").dropFirst().compactMap { section in
            let lines = section.split(whereSeparator: \.isNewline)
            guard let version = lines.first else { return nil }
            let notes = lines.dropFirst().filter { $0.hasPrefix("- ") }.map { String($0.dropFirst(2)) }
            return Release(id: String(version), notes: notes)
        }
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Version history").font(.title2.weight(.semibold)).padding(.bottom, 14)
            Divider()
            if releases.isEmpty {
                Text("Version history is unavailable.").foregroundColor(.secondary).padding(.vertical, 20)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(releases) { release in
                            VStack(alignment: .leading, spacing: 7) {
                                Text(verbatim: release.id).font(.headline).accessibilityAddTraits(.isHeader)
                                ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("•").accessibilityHidden(true)
                                        Text(verbatim: note).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
                }
            }
            Divider()
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 14)
        }
        .padding(22)
        .frame(width: 500, height: 440)
    }
}
