import Darwin
import Foundation

enum TaskRecipient: String, CaseIterable, Identifiable {
    case codex = "codex@local"
    case antigravity = "antigravity@local"

    var id: String { rawValue }
    var title: String { self == .codex ? "Codex" : "Antigravity" }
}

struct SubmittedTask: Decodable {
    let id: String
    let taskID: String
    let threadID: String

    enum CodingKeys: String, CodingKey {
        case id
        case taskID = "task_id"
        case threadID = "thread_id"
    }
}

struct ReadOnlyTaskSender {
    let data: WorkspaceData
    let executable: URL?

    static func newThreadID() -> String {
        "thr_\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: ""))"
    }

    func send(to recipient: TaskRecipient, body: String, threadID: String) throws -> SubmittedTask {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TaskSendError.emptyBody }
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw WorkspaceError.missingLauncher
        }
        func existingTask() throws -> SubmittedTask? {
            try data.submittedTask(threadID: threadID, recipient: recipient.rawValue)
        }
        // The draft retains this thread ID across retries so an interrupted response can be recovered.
        if let existing = try existingTask() { return existing }
        do {
            return try submit(executable, to: recipient, body: body, threadID: threadID)
        } catch {
            if let existing = try? existingTask() { return existing }
            throw error
        }
    }

    private func submit(_ executable: URL, to recipient: TaskRecipient, body: String, threadID: String) throws -> SubmittedTask {
        let project = data.database.project
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        // A CLI exit between handshake and send should surface as a write error.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = executable
        process.currentDirectoryURL = project
        process.arguments = ["mcp"]
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("AGENT_MAIL_") }
        environment["AGENT_MAIL_HOME"] = project.appendingPathComponent(".agent-mail").path
        environment["AGENT_MAIL_ID"] = "human@local"
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: deadline)
        defer {
            deadline.cancel()
            try? writer.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        func write(_ fields: [String: Any]) throws {
            var fields = fields
            fields["jsonrpc"] = "2.0"
            var bytes = try JSONSerialization.data(withJSONObject: fields)
            bytes.append(0x0a)
            try writer.write(contentsOf: bytes)
        }

        var buffered = Data()
        func response(id: Int) throws -> [String: Any] {
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                while let newline = buffered.firstIndex(of: 0x0a) {
                    let line = buffered[..<newline]
                    buffered.removeSubrange(...newline)
                    let reply = try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
                    guard reply?["id"] as? Int == id else { continue }
                    guard let result = reply?["result"] as? [String: Any] else { throw TaskSendError.noResponse }
                    return result
                }
                guard buffered.count < 65_536 else { throw TaskSendError.noResponse }
                let length = chunk.withUnsafeMutableBytes { Darwin.read(reader.fileDescriptor, $0.baseAddress, $0.count) }
                if length < 0, errno == EINTR { continue }
                guard length > 0 else { throw TaskSendError.noResponse }
                buffered.append(contentsOf: chunk.prefix(length))
            }
        }

        try write([
            "id": 1, "method": "initialize", "params": [
                "protocolVersion": "2024-11-05", "capabilities": [:],
                "clientInfo": [
                    "name": "agent-mail-status",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
                ],
            ],
        ])
        _ = try response(id: 1)
        try write(["method": "notifications/initialized"])
        try write([
            "id": 2, "method": "tools/call", "params": ["name": "comm_send", "arguments": [
                "to": recipient.rawValue, "type": "task", "body": body, "effect": "read", "thread_id": threadID,
            ]],
        ])
        let reply = try response(id: 2)
        guard let text = (reply["content"] as? [[String: Any]])?.first?["text"] as? String else {
            throw TaskSendError.noResponse
        }
        let payload = Data(text.utf8)
        if reply["isError"] as? Bool == true {
            let fields = try JSONSerialization.jsonObject(with: payload) as? [String: Any]
            if fields?["exit_code"] as? Int == 6 { throw TaskSendError.policyDenied }
            throw TaskSendError.requestFailed
        }
        let result = try JSONDecoder().decode(SubmittedTask.self, from: payload)
        guard result.threadID == threadID else { throw TaskSendError.noResponse }
        return result
    }
}

enum TaskSendError: LocalizedError {
    case emptyBody, noResponse, policyDenied, requestFailed

    var errorDescription: String? {
        switch self {
        case .emptyBody: return "Enter the instructions for this read-only task."
        case .noResponse: return "Agent Mail did not confirm the task. Retrying will check the same thread first."
        case .policyDenied: return "This project's Agent Mail policy declined the task."
        case .requestFailed: return "Agent Mail could not send the task. Check the project's mailbox and agent roster."
        }
    }
}
