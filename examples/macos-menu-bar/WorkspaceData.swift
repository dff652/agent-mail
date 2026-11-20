import Foundation
import SQLite3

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

struct MailMessage: Identifiable {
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
        ORDER BY m.ts DESC, m.id DESC LIMIT 100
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

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(statement, column) else { return "" }
        let buffer = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        return String(decoding: buffer, as: UTF8.self)
    }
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
