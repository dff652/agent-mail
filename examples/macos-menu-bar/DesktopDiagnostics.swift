import AppKit

struct BridgeStatus: Encodable, Equatable {
    let state: String
    let cursor: Int64?
}

struct Snapshot: Encodable, Equatable {
    let codex: BridgeStatus
    let antigravity: BridgeStatus
    let pendingApprovals: Int64?
}

struct DesktopDiagnostics {
    let bundle: Bundle
    let cliVersion: String?
    let snapshot: Snapshot?
    let systemVersion: OperatingSystemVersion

    var summary: String {
        let desktop = version(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = version(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let source = token(bundle.object(forInfoDictionaryKey: "AgentMailSourceRevision") as? String,
                           pattern: "^[a-fA-F0-9]{7,64}$")
        let localChanges = bundle.object(forInfoDictionaryKey: "AgentMailLocalChanges") as? Bool == true
        let os = "\(systemVersion.majorVersion).\(systemVersion.minorVersion).\(systemVersion.patchVersion)"

        // Construct a fixed report from version metadata and the body-free status snapshot.
        return [
            "Agent Mail Status diagnostics",
            "Desktop version: \(desktop) (build \(build))",
            "Agent Mail CLI: \(version(cliVersion))",
            "Source revision: \(source)\(localChanges ? " (local changes)" : "")",
            "System: macOS \(os) (\(architecture))",
            bridgeLine("Codex", snapshot?.codex),
            bridgeLine("Antigravity", snapshot?.antigravity),
            "Pending approvals: \(snapshot?.pendingApprovals.map(String.init) ?? "Unavailable")",
        ].joined(separator: "\n")
    }

    @MainActor func copy(to pasteboard: NSPasteboard = .general) -> Bool {
        let text = summary
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    private func bridgeLine(_ bridge: String, _ status: BridgeStatus?) -> String {
        let safeStates: Set<String> = [
            "Running", "Not loaded", "Invalid config", "Other project", "Other config",
            "Loaded", "Waiting", "Spawn Scheduled", "Exited", "Stopped", "Not Running",
        ]
        let state = status.map(\.state).flatMap { safeStates.contains($0) ? $0 : nil } ?? "Unavailable"
        let cursor = status?.cursor.map(String.init) ?? "Unavailable"
        return "\(bridge): \(state) (outbox cursor \(cursor))"
    }

    private func version(_ value: String?) -> String {
        token(value, pattern: "^[0-9]+(?:\\.[0-9]+)*(?:[-+][0-9A-Za-z.-]+)*$")
    }

    private func token(_ value: String?, pattern: String) -> String {
        guard let value, value.utf8.count <= 64,
              value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex else {
            return "Unavailable"
        }
        return value
    }

    private var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown architecture"
        #endif
    }
}
