import Foundation
import SQLite3

func localizedText(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

func localizedFormat(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}

struct MailboxDatabase {
    let project: URL

    func read<Result>(_ query: (OpaquePointer?) throws -> Result) throws -> Result {
        let path = project.appendingPathComponent(".agent-mail/store.sqlite").path
        var database: OpaquePointer?
        let result = sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(database) }
        try check(result, expecting: SQLITE_OK)
        sqlite3_busy_timeout(database, 250)
        return try query(database)
    }

    func query<Result>(_ sql: String, arguments: [String?], rows: (OpaquePointer?) throws -> Result) throws -> Result {
        try read { database in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            try check(sqlite3_prepare_v2(database, sql, -1, &statement, nil), expecting: SQLITE_OK)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (offset, argument) in arguments.enumerated() {
                let index = Int32(offset + 1)
                let result = argument.map { sqlite3_bind_text(statement, index, $0, -1, transient) } ??
                    sqlite3_bind_null(statement, index)
                try check(result, expecting: SQLITE_OK)
            }
            return try rows(statement)
        }
    }
}

enum WorkspaceError: LocalizedError {
    case database(Int32)
    case missingLauncher
    case invalidLease
    case configCommand(Int32)

    var errorDescription: String? {
        switch self {
        case .database(let code): return "Could not read the local mailbox (SQLite \(code))."
        case .missingLauncher: return "The installed Agent Mail CLI is not available."
        case .invalidLease: return "Enter a positive whole number of seconds within the supported date range."
        case .configCommand(let code): return "Agent Mail could not access the lease setting (exit \(code))."
        }
    }
}

private func check(_ code: Int32, expecting expected: Int32) throws {
    guard code == expected else { throw WorkspaceError.database(code) }
}

struct MailMessage: Identifiable, Equatable {
    let id: String
    let timestamp: String
    let sender: String
    let recipient: String
    let type: String
    let delivery: String
    let threadID: String?
    let taskID: String?
    let preview: String

    func matches(_ search: String) -> Bool {
        search.isEmpty || [id, sender, recipient, type, delivery, threadID ?? "", taskID ?? "", preview].contains {
            $0.localizedStandardContains(search)
        }
    }
}

struct WorkspaceData {
    let database: MailboxDatabase

    func messages(threadID: String? = nil) throws -> [MailMessage] {
        let sql = """
        SELECT m.id, m.ts, m.from_id, m.to_id, m.type, COALESCE(d.status, ''),
               m.thread_id, m.task_id, substr(ltrim(m.body_md, char(9) || char(10) || char(13) || ' '), 1, 180)
        FROM messages AS m
        LEFT JOIN deliveries AS d ON d.message_id = m.id AND d.recipient = m.to_id
        WHERE (m.from_id IN ('codex@local', 'antigravity@local')
           OR m.to_id IN ('codex@local', 'antigravity@local'))
          AND (?1 IS NULL OR m.thread_id = ?1)
        ORDER BY m.ts DESC, m.rowid DESC LIMIT 100
        """
        return try database.query(sql, arguments: [threadID]) { statement in
            var messages: [MailMessage] = []
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                messages.append(MailMessage(
                    id: Self.text(statement, 0), timestamp: Self.text(statement, 1),
                    sender: Self.text(statement, 2), recipient: Self.text(statement, 3),
                    type: Self.text(statement, 4), delivery: Self.text(statement, 5),
                    threadID: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : Self.text(statement, 6),
                    taskID: sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : Self.text(statement, 7),
                    preview: Self.text(statement, 8).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                ))
                result = sqlite3_step(statement)
            }
            try check(result, expecting: SQLITE_DONE)
            return messages
        }
    }

    func submittedTask(threadID: String, recipient: String) throws -> SubmittedTask? {
        let sql = """
        SELECT id, task_id FROM messages
        WHERE thread_id = ?1 AND from_id = 'human@local' AND to_id = ?2
          AND type = 'task' AND effect_level = 'read' AND task_id IS NOT NULL
        LIMIT 1
        """
        return try database.query(sql, arguments: [threadID, recipient]) { statement in
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return nil }
            try check(result, expecting: SQLITE_ROW)
            return SubmittedTask(id: Self.text(statement, 0), taskID: Self.text(statement, 1), threadID: threadID)
        }
    }

    func body(for messageID: String) throws -> String? {
        let sql = """
        SELECT body_md FROM messages WHERE id = ?1
          AND (from_id IN ('codex@local', 'antigravity@local') OR to_id IN ('codex@local', 'antigravity@local'))
        """
        return try database.query(sql, arguments: [messageID]) { statement in
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return nil }
            try check(result, expecting: SQLITE_ROW)
            return Self.text(statement, 0)
        }
    }

    func conversation(for message: MailMessage) throws -> [ConversationMessage] {
        let sql: String
        let args: [String?]
        if let threadID = message.threadID, !threadID.isEmpty {
            sql = """
            SELECT m.id, m.ts, m.from_id, m.to_id, m.type, COALESCE(d.status, ''),
                   m.thread_id, m.task_id, substr(ltrim(m.body_md, char(9) || char(10) || char(13) || ' '), 1, 180),
                   m.body_md
            FROM messages AS m
            LEFT JOIN deliveries AS d ON d.message_id = m.id AND d.recipient = m.to_id
            WHERE m.thread_id = ?1
              AND (m.from_id IN ('codex@local', 'antigravity@local')
                OR m.to_id IN ('codex@local', 'antigravity@local'))
            ORDER BY m.ts ASC, m.rowid ASC LIMIT 100
            """
            args = [threadID]
        } else {
            sql = """
            SELECT m.id, m.ts, m.from_id, m.to_id, m.type, COALESCE(d.status, ''),
                   m.thread_id, m.task_id, substr(ltrim(m.body_md, char(9) || char(10) || char(13) || ' '), 1, 180),
                   m.body_md
            FROM messages AS m
            LEFT JOIN deliveries AS d ON d.message_id = m.id AND d.recipient = m.to_id
            WHERE m.id = ?1
              AND (m.from_id IN ('codex@local', 'antigravity@local')
                OR m.to_id IN ('codex@local', 'antigravity@local'))
            LIMIT 1
            """
            args = [message.id]
        }
        return try database.query(sql, arguments: args) { statement in
            var items: [ConversationMessage] = []
            var result = sqlite3_step(statement)
            while result == SQLITE_ROW {
                let msg = MailMessage(
                    id: Self.text(statement, 0),
                    timestamp: Self.text(statement, 1),
                    sender: Self.text(statement, 2),
                    recipient: Self.text(statement, 3),
                    type: Self.text(statement, 4),
                    delivery: Self.text(statement, 5),
                    threadID: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : Self.text(statement, 6),
                    taskID: sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : Self.text(statement, 7),
                    preview: Self.text(statement, 8).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                )
                items.append(ConversationMessage(message: msg, body: Self.text(statement, 9)))
                result = sqlite3_step(statement)
            }
            try check(result, expecting: SQLITE_DONE)
            return items
        }
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(statement, column) else { return "" }
        let buffer = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        return String(decoding: buffer, as: UTF8.self)
    }
}

struct ConversationMessage: Identifiable, Equatable {
    let message: MailMessage
    let body: String
    var id: String { message.id }
}

struct LeaseSettings {
    let project: URL
    let executable: URL?

    func load() throws -> Int { try run("get", values: []) }

    func save(_ value: String) throws -> Int {
        // The CLI calculates claim expiry using a JavaScript Date.
        guard let seconds = Int(value), seconds > 0,
              (Date().timeIntervalSince1970 + Double(seconds)) * 1_000 <= 8_640_000_000_000_000 else {
            throw WorkspaceError.invalidLease
        }
        return try run("set", values: [String(seconds)])
    }

    private func run(_ command: String, values: [String]) throws -> Int {
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw WorkspaceError.missingLauncher
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = project
        process.arguments = ["config", command, "project.lease_seconds"] + values + ["--json", "--path", project.path]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw WorkspaceError.configCommand(process.terminationStatus) }
        struct Setting: Decodable { let value: Int }
        return try JSONDecoder().decode(Setting.self, from: data).value
    }
}

struct MailboxProjectOption: Identifiable, Equatable {
    let title: String
    let url: URL
    var id: String { url.path }
}

enum MailboxRegistry {
    private static let selectedKey = "selectedMailboxPath"
    private static let customPathsKey = "customMailboxPaths"

    static func standardized(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func validateProject(_ url: URL) -> Bool {
        let store = standardized(url).appendingPathComponent(".agent-mail/store.sqlite")
        return FileManager.default.fileExists(atPath: store.path)
    }

    static func displayTitle(for url: URL, defaultProject: URL) -> String {
        standardized(url).lastPathComponent
    }

    static func options(defaultProject: URL, defaults: UserDefaults = .standard) -> [MailboxProjectOption] {
        let normDefault = standardized(defaultProject)
        let custom = (defaults.stringArray(forKey: customPathsKey) ?? []).map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        var seen = Set<String>()
        var result: [MailboxProjectOption] = []
        for candidate in [normDefault] + custom {
            let norm = standardized(candidate)
            guard !seen.contains(norm.path) else { continue }
            if norm != normDefault && !validateProject(norm) { continue }
            seen.insert(norm.path)
            result.append(MailboxProjectOption(title: displayTitle(for: norm, defaultProject: normDefault), url: norm))
        }
        return result
    }

    static func initialProject(defaultProject: URL, defaults: UserDefaults = .standard) -> URL {
        if let saved = defaults.string(forKey: selectedKey), !saved.isEmpty {
            let url = standardized(URL(fileURLWithPath: saved, isDirectory: true))
            if validateProject(url) { return url }
        }
        return standardized(defaultProject)
    }

    @discardableResult
    static func selectProject(_ url: URL, defaults: UserDefaults = .standard) -> URL {
        let norm = standardized(url)
        defaults.set(norm.path, forKey: selectedKey)
        return norm
    }

    static func registerCustomProject(_ url: URL, defaultProject: URL, defaults: UserDefaults = .standard) -> URL? {
        let norm = standardized(url)
        guard validateProject(norm) else { return nil }
        if norm != standardized(defaultProject) {
            var existing = defaults.stringArray(forKey: customPathsKey) ?? []
            if !existing.contains(where: { standardized(URL(fileURLWithPath: $0, isDirectory: true)) == norm }) {
                existing.append(norm.path)
                defaults.set(existing, forKey: customPathsKey)
            }
        }
        defaults.set(norm.path, forKey: selectedKey)
        return norm
    }
}

enum LinkDirection: Equatable {
    case antigravityToCodex
    case codexToAntigravity
    case idle
}

enum LinkPhase: Equatable {
    case queued
    case processing
    case delivered
    case error
    case approvalBlocked
    case idle
}

enum ThreadProgressStage: Equatable {
    case waitingAccept
    case inProgress
    case waitingReview
    case completed
    case failed
    case approvalBlocked

    var filterBucket: String {
        switch self {
        case .waitingAccept, .inProgress, .approvalBlocked: return "active"
        case .waitingReview: return "review"
        case .completed: return "done"
        case .failed: return "error"
        }
    }
}

enum StepState: Equatable {
    case done
    case active
    case pending
    case error
}

struct CommunicationStep: Identifiable, Equatable {
    let id: String
    let title: String
    let state: StepState
}

struct ConversationThreadSummary: Identifiable, Equatable {
    let id: String
    let threadID: String?
    let title: String
    let latestMessage: MailMessage
    let latestSpeaker: String
    let latestPreview: String
    let lastTimestamp: String
    let messageCount: Int
    let unreadForParticipant: Bool
    let stage: ThreadProgressStage
    let phase: LinkPhase
    let direction: LinkDirection
    let stageLabel: String
    let nextStepHint: String
    let steps: [CommunicationStep]
}

struct CommunicationFlowSnapshot: Equatable {
    let direction: LinkDirection
    let phase: LinkPhase
    let statusLabel: String
    let detailLabel: String
    let activeMessageID: String?
    let activeThreadID: String?
    let activeThreadKey: String?
    let steps: [CommunicationStep]
    let isManualCliMode: Bool
}

extension WorkspaceData {
    static func threadKey(for message: MailMessage) -> String {
        if let threadID = message.threadID, !threadID.isEmpty {
            return threadID
        }
        return message.id
    }

    static func buildThreads(
        from messages: [MailMessage],
        snapshot: Snapshot?
    ) -> [ConversationThreadSummary] {
        guard !messages.isEmpty else { return [] }
        let pendingApprovals = snapshot?.pendingApprovals ?? 0
        var orderedKeys: [String] = []
        var grouped: [String: [MailMessage]] = [:]
        for message in messages {
            let key = threadKey(for: message)
            if grouped[key] == nil {
                orderedKeys.append(key)
                grouped[key] = [message]
            } else {
                grouped[key]!.append(message)
            }
        }

        return orderedKeys.compactMap { key -> ConversationThreadSummary? in
            guard let items = grouped[key], let latest = items.first else { return nil }
            let firstTask = items.last(where: { $0.type == "task" }) ?? items.last!
            let rawTitle = firstTask.preview
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .drop(while: { $0 == "#" || $0 == " " })
            let cleanedTitle = String(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = cleanedTitle.isEmpty ? "\(participantName(firstTask.sender)) → \(participantName(firstTask.recipient))" : cleanedTitle
            let latestPreview = latest.preview.trimmingCharacters(in: .whitespacesAndNewlines)
            let eval = evaluateThread(items, latest: latest, pendingApprovals: pendingApprovals)
            let unread = latest.delivery.lowercased() == "pending" && latest.type != "task"
            return ConversationThreadSummary(
                id: key,
                threadID: latest.threadID,
                title: title,
                latestMessage: latest,
                latestSpeaker: participantName(latest.sender),
                latestPreview: latestPreview.isEmpty ? typeDisplayName(latest.type) : latestPreview,
                lastTimestamp: latest.timestamp,
                messageCount: items.count,
                unreadForParticipant: unread,
                stage: eval.stage,
                phase: eval.phase,
                direction: directionFor(latest),
                stageLabel: eval.stageLabel,
                nextStepHint: eval.nextStepHint,
                steps: eval.steps
            )
        }
    }

    static func summarizeCommunication(
        messages: [MailMessage],
        selectedThreadKey: String? = nil,
        selectedMessageID: String? = nil,
        snapshot: Snapshot?
    ) -> CommunicationFlowSnapshot {
        let passiveStates: Set<String> = ["Other project", "Not loaded", "Not Running", "Stopped"]
        let isManualCliMode: Bool
        if let snapshot {
            isManualCliMode = passiveStates.contains(snapshot.codex.state)
                && passiveStates.contains(snapshot.antigravity.state)
        } else {
            isManualCliMode = false
        }

        let threads = buildThreads(from: messages, snapshot: snapshot)
        let pendingApprovals = snapshot?.pendingApprovals ?? 0
        if pendingApprovals > 0 && threads.isEmpty {
            return CommunicationFlowSnapshot(
                direction: .idle,
                phase: .approvalBlocked,
                statusLabel: localizedFormat("Pending approvals (%lld)", pendingApprovals),
                detailLabel: localizedText("Waiting for manual approval before continuing delivery."),
                activeMessageID: nil,
                activeThreadID: nil,
                activeThreadKey: nil,
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                    CommunicationStep(id: "claim", title: localizedText("Approval"), state: .active),
                    CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .pending),
                    CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                ],
                isManualCliMode: isManualCliMode
            )
        }

        guard !threads.isEmpty else {
            return CommunicationFlowSnapshot(
                direction: .idle,
                phase: .idle,
                statusLabel: localizedText("Idle · No conversations"),
                detailLabel: isManualCliMode ? localizedText("CLI shared mode · Waiting for messages") : localizedText("No active conversation"),
                activeMessageID: nil,
                activeThreadID: nil,
                activeThreadKey: nil,
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .pending),
                    CommunicationStep(id: "claim", title: localizedText("Claim"), state: .pending),
                    CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .pending),
                    CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                ],
                isManualCliMode: isManualCliMode
            )
        }

        let focusedThread: ConversationThreadSummary
        if let selectedThreadKey, let matched = threads.first(where: { $0.id == selectedThreadKey }) {
            focusedThread = matched
        } else if let selectedMessageID,
                  let selectedMsg = messages.first(where: { $0.id == selectedMessageID }),
                  let matched = threads.first(where: { $0.id == threadKey(for: selectedMsg) }) {
            focusedThread = matched
        } else {
            focusedThread = threads.first(where: {
                [.waitingAccept, .inProgress, .waitingReview, .approvalBlocked].contains($0.stage)
            }) ?? threads[0]
        }

        return CommunicationFlowSnapshot(
            direction: focusedThread.direction,
            phase: focusedThread.phase,
            statusLabel: focusedThread.stageLabel,
            detailLabel: focusedThread.nextStepHint,
            activeMessageID: focusedThread.latestMessage.id,
            activeThreadID: focusedThread.threadID,
            activeThreadKey: focusedThread.id,
            steps: focusedThread.steps,
            isManualCliMode: isManualCliMode
        )
    }

    private struct ThreadEvaluation {
        let stage: ThreadProgressStage
        let phase: LinkPhase
        let stageLabel: String
        let nextStepHint: String
        let steps: [CommunicationStep]
    }

    private static func evaluateThread(
        _ items: [MailMessage],
        latest: MailMessage,
        pendingApprovals: Int64
    ) -> ThreadEvaluation {
        let sender = participantName(latest.sender)
        let receiver = participantName(latest.recipient)
        let delivery = latest.delivery.lowercased()
        let hasDone = items.contains { $0.type == "done" }

        if pendingApprovals > 0 && latest.type == "task" && delivery != "acked" {
            return ThreadEvaluation(
                stage: .approvalBlocked,
                phase: .approvalBlocked,
                stageLabel: localizedFormat("Pending approvals (%lld)", pendingApprovals),
                nextStepHint: localizedFormat("Waiting for approval before handing off to %@.", receiver),
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                    CommunicationStep(id: "claim", title: localizedText("Approval"), state: .active),
                    CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .pending),
                    CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                ]
            )
        }

        if latest.type == "error" {
            return ThreadEvaluation(
                stage: .failed,
                phase: .error,
                stageLabel: localizedText("Failed · Needs attention"),
                nextStepHint: localizedFormat("%@ reported an error; inspect details.", sender),
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                    CommunicationStep(id: "claim", title: localizedText("Claim"), state: .done),
                    CommunicationStep(id: "reply", title: localizedText("Error"), state: .error),
                    CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                ]
            )
        }

        if latest.type == "done" {
            if delivery == "acked" {
                return ThreadEvaluation(
                    stage: .completed,
                    phase: .delivered,
                    stageLabel: localizedText("Completed"),
                    nextStepHint: localizedFormat("%@ delivered the result; %@ acknowledged.", sender, receiver),
                    steps: [
                        CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                        CommunicationStep(id: "claim", title: localizedText("Claim"), state: .done),
                        CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .done),
                        CommunicationStep(id: "ack", title: localizedText("Accepted"), state: .done),
                    ]
                )
            }
            return ThreadEvaluation(
                stage: .waitingReview,
                phase: .delivered,
                stageLabel: localizedFormat("Delivered · Awaiting %@", receiver),
                nextStepHint: localizedFormat("%@ delivered the result; awaiting %@.", sender, receiver),
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                    CommunicationStep(id: "claim", title: localizedText("Claim"), state: .done),
                    CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .done),
                    CommunicationStep(id: "ack", title: localizedFormat("Awaiting %@", receiver), state: .active),
                ]
            )
        }

        if latest.type == "task" {
            if delivery == "acked" && hasDone {
                return ThreadEvaluation(
                    stage: .completed,
                    phase: .delivered,
                    stageLabel: localizedText("Completed"),
                    nextStepHint: localizedText("Task delivered and acknowledged."),
                    steps: [
                        CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                        CommunicationStep(id: "claim", title: localizedText("Claim"), state: .done),
                        CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .done),
                        CommunicationStep(id: "ack", title: localizedText("Accepted"), state: .done),
                    ]
                )
            }
            if delivery == "claimed" {
                return ThreadEvaluation(
                    stage: .inProgress,
                    phase: .processing,
                    stageLabel: localizedFormat("%@ working", receiver),
                    nextStepHint: localizedFormat("%@ claimed the task and is working on it.", receiver),
                    steps: [
                        CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                        CommunicationStep(id: "claim", title: localizedText("Claimed"), state: .done),
                        CommunicationStep(id: "reply", title: localizedFormat("%@ working", receiver), state: .active),
                        CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                    ]
                )
            }
            return ThreadEvaluation(
                stage: .waitingAccept,
                phase: .queued,
                stageLabel: localizedFormat("Waiting for %@", receiver),
                nextStepHint: localizedFormat("%@ sent a task; waiting for %@ to claim.", sender, receiver),
                steps: [
                    CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                    CommunicationStep(id: "claim", title: localizedText("Waiting"), state: .active),
                    CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .pending),
                    CommunicationStep(id: "ack", title: localizedText("Accept"), state: .pending),
                ]
            )
        }

        return ThreadEvaluation(
            stage: .completed,
            phase: .delivered,
            stageLabel: localizedText("Delivered"),
            nextStepHint: routeDetail(for: latest),
            steps: [
                CommunicationStep(id: "send", title: localizedText("Dispatch"), state: .done),
                CommunicationStep(id: "claim", title: localizedText("Claim"), state: .done),
                CommunicationStep(id: "reply", title: localizedText("Deliver"), state: .done),
                CommunicationStep(id: "ack", title: localizedText("Delivered"), state: .done),
            ]
        )
    }

    private static func typeDisplayName(_ type: String) -> String {
        switch type {
        case "task": return localizedText("Task")
        case "done": return localizedText("Receipt")
        case "error": return localizedText("Error")
        default: return type
        }
    }

    private static func directionFor(_ message: MailMessage) -> LinkDirection {
        switch (message.sender, message.recipient) {
        case ("antigravity@local", "codex@local"), ("human@local", "codex@local"):
            return .antigravityToCodex
        case ("codex@local", "antigravity@local"), ("human@local", "antigravity@local"):
            return .codexToAntigravity
        case (_, "codex@local"), ("antigravity@local", _):
            return .antigravityToCodex
        case (_, "antigravity@local"), ("codex@local", _):
            return .codexToAntigravity
        default:
            return .idle
        }
    }

    private static func participantName(_ id: String) -> String {
        switch id {
        case "codex@local": return "Codex"
        case "antigravity@local": return "Antigravity"
        case "human@local": return "Human"
        default: return id
        }
    }

    private static func routeDetail(for message: MailMessage) -> String {
        let route = "\(participantName(message.sender)) → \(participantName(message.recipient))"
        let preview = message.preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if preview.isEmpty { return route }
        return "\(route) · \(preview)"
    }
}
