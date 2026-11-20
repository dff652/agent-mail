import Foundation
import SQLite3

@main private enum Smoke {
    static func main() throws {
        let project = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let cli = URL(fileURLWithPath: CommandLine.arguments[2])
        let data = WorkspaceData(database: MailboxDatabase(project: project))
        let sender = ReadOnlyTaskSender(data: data, executable: cli)
        let body = "Smoke test preview\n--effect write"

        for recipient in TaskRecipient.allCases {
            let threadID = ReadOnlyTaskSender.newThreadID()
            let task = try sender.send(to: recipient, body: body, threadID: threadID)
            let repeated = try sender.send(to: recipient, body: body, threadID: threadID)
            let stored = try data.submittedTask(threadID: threadID, recipient: recipient.rawValue)
            let initial = try data.messages(threadID: threadID)
            let savedBody = try data.body(for: task.id)
            precondition(stored?.id == task.id && repeated.id == task.id && repeated.taskID == task.taskID)
            precondition(initial.count == 1 && initial[0].sender == "human@local" && initial[0].recipient == recipient.rawValue)
            precondition(initial[0].matches("smoke test") && savedBody == body)

            let reply = recipient == .codex ? "done" : "error"
            try run(cli, ["claim", "--as", recipient.rawValue, "--message-id", task.id], project: project)
            try run(cli, ["send", "--as", recipient.rawValue, "--to", "human@local", "--type", reply,
                          "--task-id", task.taskID, "--thread-id", threadID, "--body", "Simulated receipt"], project: project)
            try run(cli, ["ack", "--as", recipient.rawValue, "--message-id", task.id], project: project)
            let conversation = try data.messages(threadID: threadID)
            precondition(conversation.count == 2)
            precondition(conversation.contains { $0.type == reply && $0.taskID == task.taskID && $0.recipient == "human@local" })
            precondition(conversation.contains { $0.id == task.id && $0.delivery == "acked" })
            print("\(recipient.title): read-only task, retry, and \(reply) receipt passed")
        }

        try data.database.read { connection in
            precondition(sqlite3_db_readonly(connection, "main") == 1)
        }
        let report = DesktopDiagnostics(
            bundle: .main, cliVersion: "1.0.0-alpha.7",
            snapshot: Snapshot(codex: BridgeStatus(state: "Running", cursor: 6),
                               antigravity: BridgeStatus(state: "Unexpected\nprivate-failure-text", cursor: nil),
                               pendingApprovals: 2),
            systemVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 2)
        ).summary
        precondition(report.contains("Agent Mail CLI: 1.0.0-alpha.7"))
        precondition(report.contains("Codex: Running (outbox cursor 6)"))
        precondition(report.contains("Antigravity: Unavailable (outbox cursor Unavailable)"))
        precondition(report.contains("Pending approvals: 2"))
        precondition(!report.contains("private-failure-text") && !report.contains(project.path) && !report.contains(body))
        print("Diagnostics: status fields verified, unexpected text excluded")
    }

    private static func run(_ cli: URL, _ args: [String], project: URL) throws {
        let process = Process()
        process.executableURL = cli
        process.arguments = args + ["--path", project.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "Agent Mail \(args[0]) failed")
    }
}
