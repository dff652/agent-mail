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
            let repeatedInitial = try data.messages(threadID: threadID)
            let savedBody = try data.body(for: task.id)
            precondition(stored?.id == task.id && repeated.id == task.id && repeated.taskID == task.taskID)
            precondition(initial == repeatedInitial)
            precondition(initial.count == 1 && initial[0].sender == "human@local" && initial[0].recipient == recipient.rawValue)
            precondition(initial[0].matches("smoke test") && savedBody == body)

            let reply = recipient == .codex ? "done" : "error"
            try run(cli, ["claim", "--as", recipient.rawValue, "--message-id", task.id], project: project)
            try run(cli, ["send", "--as", recipient.rawValue, "--to", "human@local", "--type", reply,
                          "--task-id", task.taskID, "--thread-id", threadID, "--body", "Simulated receipt"], project: project)
            try run(cli, ["ack", "--as", recipient.rawValue, "--message-id", task.id], project: project)
            let conversation = try data.messages(threadID: threadID)
            precondition(conversation != initial)
            precondition(conversation.count == 2)
            precondition(conversation.contains { $0.type == reply && $0.taskID == task.taskID && $0.recipient == "human@local" })
            precondition(conversation.contains { $0.id == task.id && $0.delivery == "acked" })
            let threadStream = try data.conversation(for: conversation[0])
            precondition(threadStream.count == 2)
            precondition(threadStream[0].message.id == task.id && threadStream[0].body == body)
            precondition(threadStream[1].message.type == reply && threadStream[1].body == "Simulated receipt")
            print("\(recipient.title): read-only task, retry, and \(reply) receipt passed")
        }

        let snapshotA = Snapshot(
            codex: BridgeStatus(state: "Running", cursor: 6),
            antigravity: BridgeStatus(state: "Running", cursor: 12),
            pendingApprovals: 0
        )
        let snapshotB = Snapshot(
            codex: BridgeStatus(state: "Running", cursor: 6),
            antigravity: BridgeStatus(state: "Running", cursor: 12),
            pendingApprovals: 0
        )
        let snapshotC = Snapshot(
            codex: BridgeStatus(state: "Running", cursor: 7),
            antigravity: BridgeStatus(state: "Running", cursor: 12),
            pendingApprovals: 0
        )
        precondition(snapshotA == snapshotB && snapshotA != snapshotC)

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

        // Verify communication flow summarization across all 6 phases & directions.
        let cliSnapshot = Snapshot(
            codex: BridgeStatus(state: "Other project", cursor: nil),
            antigravity: BridgeStatus(state: "Other project", cursor: nil),
            pendingApprovals: 0
        )
        let idleFlow = WorkspaceData.summarizeCommunication(messages: [], selectedMessageID: nil, snapshot: cliSnapshot)
        precondition(idleFlow.phase == .idle && idleFlow.direction == .idle && idleFlow.isManualCliMode)

        let queuedMsg = MailMessage(
            id: "m-queued", timestamp: "2026-12-02T07:50:00Z", sender: "antigravity@local",
            recipient: "codex@local", type: "task", delivery: "pending", threadID: "thr-1",
            taskID: "tsk-1", preview: "Run convergence fix"
        )
        let queuedFlow = WorkspaceData.summarizeCommunication(messages: [queuedMsg], selectedMessageID: nil, snapshot: cliSnapshot)
        precondition(queuedFlow.phase == .queued && queuedFlow.direction == .antigravityToCodex && queuedFlow.activeMessageID == "m-queued")
        precondition(queuedFlow.steps.map(\.state) == [.done, .active, .pending, .pending])

        let claimedMsg = MailMessage(
            id: "m-queued", timestamp: "2026-12-02T07:50:00Z", sender: "antigravity@local",
            recipient: "codex@local", type: "task", delivery: "claimed", threadID: "thr-1",
            taskID: "tsk-1", preview: "Run convergence fix"
        )
        let processingFlow = WorkspaceData.summarizeCommunication(messages: [claimedMsg], selectedMessageID: nil, snapshot: snapshotA)
        precondition(processingFlow.phase == .processing && processingFlow.direction == .antigravityToCodex && !processingFlow.isManualCliMode)
        precondition(processingFlow.steps.map(\.state) == [.done, .done, .active, .pending])

        let doneReply = MailMessage(
            id: "m-done", timestamp: "2026-12-02T07:55:00Z", sender: "codex@local",
            recipient: "antigravity@local", type: "done", delivery: "pending", threadID: "thr-1",
            taskID: "tsk-1", preview: "Completed fix"
        )
        let deliveredFlow = WorkspaceData.summarizeCommunication(messages: [doneReply, claimedMsg], selectedMessageID: nil, snapshot: snapshotA)
        precondition(deliveredFlow.phase == .delivered && deliveredFlow.direction == .codexToAntigravity && deliveredFlow.activeMessageID == "m-done")
        precondition(deliveredFlow.steps.map(\.state) == [.done, .done, .done, .active])
        precondition(deliveredFlow.statusLabel.contains("Awaiting Antigravity"))

        let ackedDoneReply = MailMessage(
            id: "m-done-acked", timestamp: "2026-12-02T07:55:30Z", sender: "codex@local",
            recipient: "antigravity@local", type: "done", delivery: "acked", threadID: "thr-1",
            taskID: "tsk-1", preview: "Completed fix"
        )
        let groupedThreads = WorkspaceData.buildThreads(from: [ackedDoneReply, claimedMsg], snapshot: snapshotA)
        precondition(groupedThreads.count == 1)
        precondition(groupedThreads[0].id == "thr-1" && groupedThreads[0].messageCount == 2)
        precondition(groupedThreads[0].stage == .completed && groupedThreads[0].stageLabel == "Completed")
        precondition(groupedThreads[0].steps.map(\.state) == [.done, .done, .done, .done])

        let errorReply = MailMessage(
            id: "m-err", timestamp: "2026-12-02T07:56:00Z", sender: "codex@local",
            recipient: "antigravity@local", type: "error", delivery: "pending", threadID: "thr-2",
            taskID: "tsk-2", preview: "Test failed"
        )
        let errorFlow = WorkspaceData.summarizeCommunication(messages: [errorReply], selectedMessageID: nil, snapshot: snapshotA)
        precondition(errorFlow.phase == .error && errorFlow.direction == .codexToAntigravity && errorFlow.steps.map(\.state) == [.done, .done, .error, .pending])

        let blockedSnapshot = Snapshot(codex: snapshotA.codex, antigravity: snapshotA.antigravity, pendingApprovals: 1)
        let blockedFlow = WorkspaceData.summarizeCommunication(messages: [claimedMsg], selectedMessageID: nil, snapshot: blockedSnapshot)
        precondition(blockedFlow.phase == .approvalBlocked && blockedFlow.steps.map(\.state) == [.done, .active, .pending, .pending])

        // Verify MailboxRegistry deduplication and validation using an isolated UserDefaults suite.
        let suiteName = "agent-mail-smoke-\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        precondition(MailboxRegistry.registerCustomProject(project, defaultProject: project, defaults: testDefaults) != nil)
        let opts = MailboxRegistry.options(defaultProject: project, defaults: testDefaults)
        precondition(opts.filter { MailboxRegistry.standardized($0.url) == MailboxRegistry.standardized(project) }.count == 1)
        print("Communication visualization & mailbox registry tests passed")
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
