import Foundation
import SQLite3

struct SQLiteStoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private enum SQLValue {
    case text(String)
    case real(Double)
    case data(Data)
    case null

    static func uuid(_ value: UUID?) -> Self {
        value.map { .text($0.uuidString) } ?? .null
    }

    static func date(_ value: Date?) -> Self {
        value.map { .real($0.timeIntervalSince1970) } ?? .null
    }
}

/// One local connection. The app serializes its short queries and transactions
/// through the main-actor controller; no polling or background writer is required.
final class SQLiteStore {
    private let connection: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func applicationStore() throws -> SQLiteStore {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("Focus", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try SQLiteStore(path: directory.appendingPathComponent("focus.sqlite3").path)
    }

    init(path: String = ":memory:") throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(
            path, &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil
        )
        guard result == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open SQLite"
            if let handle { sqlite3_close(handle) }
            throw SQLiteStoreError(message: message)
        }
        connection = handle
        sqlite3_busy_timeout(connection, 1000)
        try execute("PRAGMA foreign_keys = ON")
        try migrate()
    }

    deinit { sqlite3_close_v2(connection) }

    private func migrate() throws {
        let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
        guard (0...4).contains(version) else {
            throw SQLiteStoreError(message: "Unsupported database schema version \(version)")
        }
        if (1...3).contains(version) {
            try transaction {
                if version == 1 {
                    try execute("CREATE INDEX segments_ended_at ON session_segments(ended_at, started_at)")
                }
                if version < 3 {
                    try execute("""
                        ALTER TABLE sessions ADD COLUMN mode TEXT NOT NULL DEFAULT 'pomodoro'
                        CHECK(mode IN ('pomodoro', 'flow'))
                        """)
                }
                try createTasksTable()
                try execute("ALTER TABLE sessions ADD COLUMN task_id TEXT REFERENCES tasks(id)")
                try execute("CREATE INDEX sessions_task ON sessions(task_id)")
                try execute("PRAGMA user_version = 4")
            }
            return
        }
        guard version == 0 else { return }

        try transaction {
            try execute("""
                CREATE TABLE projects (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL CHECK(length(trim(name)) > 0),
                    color TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    archived_at REAL
                )
                """)
            try createTasksTable()
            try execute("""
                CREATE TABLE sessions (
                    id TEXT PRIMARY KEY NOT NULL,
                    project_id TEXT REFERENCES projects(id),
                    started_at REAL NOT NULL,
                    ended_at REAL,
                    planned_duration REAL NOT NULL CHECK(planned_duration > 0),
                    actual_duration REAL NOT NULL CHECK(actual_duration >= 0),
                    status TEXT NOT NULL CHECK(status IN ('active', 'completed', 'endedEarly')),
                    mode TEXT NOT NULL DEFAULT 'pomodoro' CHECK(mode IN ('pomodoro', 'flow')),
                    task_id TEXT REFERENCES tasks(id)
                )
                """)
            try execute("""
                CREATE TABLE session_segments (
                    id TEXT PRIMARY KEY NOT NULL,
                    session_id TEXT NOT NULL REFERENCES sessions(id),
                    started_at REAL NOT NULL,
                    ended_at REAL NOT NULL,
                    actual_duration REAL NOT NULL CHECK(actual_duration > 0)
                )
                """)
            try execute("""
                CREATE TABLE timer_state (
                    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
                    payload BLOB NOT NULL
                )
                """)
            try execute("CREATE INDEX sessions_started_at ON sessions(started_at DESC)")
            try execute("CREATE INDEX sessions_project ON sessions(project_id, started_at)")
            try execute("CREATE INDEX segments_session ON session_segments(session_id, started_at)")
            try execute("CREATE INDEX segments_ended_at ON session_segments(ended_at, started_at)")
            try execute("CREATE INDEX sessions_task ON sessions(task_id)")
            try execute("PRAGMA user_version = 4")
        }
    }

    private func createTasksTable() throws {
        try execute("""
            CREATE TABLE tasks (
                id TEXT PRIMARY KEY NOT NULL,
                project_id TEXT NOT NULL REFERENCES projects(id),
                name TEXT NOT NULL CHECK(length(trim(name)) > 0),
                created_at REAL NOT NULL,
                completed_at REAL
            )
            """)
        try execute("CREATE INDEX tasks_project ON tasks(project_id)")
    }

    func tasks() throws -> [FocusTask] {
        try query("""
            SELECT id, project_id, name, created_at, completed_at FROM tasks
            ORDER BY completed_at IS NOT NULL, name COLLATE NOCASE, created_at
            """) { row in
            FocusTask(
                id: try uuid(row, 0), projectID: try uuid(row, 1), name: try text(row, 2),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 3)), completedAt: date(row, 4)
            )
        }
    }

    func saveTask(_ task: FocusTask, state: StoredTimerState? = nil) throws {
        try transaction {
            try execute("""
                INSERT INTO tasks(id, project_id, name, created_at, completed_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, completed_at = excluded.completed_at
                """, [.uuid(task.id), .uuid(task.projectID), .text(task.name), .date(task.createdAt), .date(task.completedAt)])
            if let state { try writeState(state) }
        }
    }

    private func validateTask(_ taskID: UUID?, for projectID: UUID?) throws {
        guard let taskID else { return }
        let matches = try query("SELECT 1 FROM tasks WHERE id = ? AND project_id = ?",
                                [.uuid(taskID), .uuid(projectID)]) { _ in true }.first ?? false
        guard matches else { throw HistoryEditError.taskProjectMismatch }
    }

    func projects() throws -> [FocusProject] {
        try query("""
            SELECT id, name, color, created_at, archived_at
            FROM projects
            ORDER BY archived_at IS NOT NULL, name COLLATE NOCASE, created_at
            """) { row in
            FocusProject(
                id: try uuid(row, 0),
                name: try text(row, 1),
                color: ProjectColor(rawValue: try text(row, 2)) ?? .purple,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 3)),
                archivedAt: date(row, 4)
            )
        }
    }

    func saveProject(_ project: FocusProject, state: StoredTimerState? = nil) throws {
        try transaction {
            try execute("""
                INSERT INTO projects(id, name, color, created_at, archived_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name, color = excluded.color, archived_at = excluded.archived_at
                """, [
                    .uuid(project.id), .text(project.name), .text(project.color.rawValue),
                    .date(project.createdAt), .date(project.archivedAt)
                ])
            if let state { try writeState(state) }
        }
    }

    func loadTimerState() throws -> StoredTimerState? {
        try query("SELECT payload FROM timer_state WHERE singleton = 1") { row in
            let count = Int(sqlite3_column_bytes(row, 0))
            guard count > 0, let bytes = sqlite3_column_blob(row, 0) else {
                throw SQLiteStoreError(message: "Invalid timer checkpoint")
            }
            return try JSONDecoder().decode(StoredTimerState.self, from: Data(bytes: bytes, count: count))
        }.first
    }

    /// The checkpoint, current session and confirmed segment commit together.
    /// Stable IDs make retries idempotent.
    func saveTimer(
        _ state: StoredTimerState,
        session: FocusSession? = nil,
        segment: FocusSegment? = nil
    ) throws {
        try transaction {
            if let session {
                try validateTask(session.taskID, for: session.projectID)
                // The original schema requires a positive planned_duration. Flow
                // has no plan; its mode marks the legacy column as inapplicable.
                let planned: SQLValue = session.isFlow ? .real(1) : session.plannedDuration.map(SQLValue.real) ?? .null
                try execute("""
                    INSERT INTO sessions(id, project_id, started_at, ended_at, planned_duration, actual_duration, status, mode, task_id)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        ended_at = excluded.ended_at, actual_duration = excluded.actual_duration,
                        status = excluded.status
                    """, [
                        .uuid(session.id), .uuid(session.projectID), .date(session.startedAt),
                        .date(session.endedAt), planned,
                        .real(session.actualDuration), .text(session.status.rawValue), .text((session.mode ?? .pomodoro).rawValue),
                        .uuid(session.taskID)
                    ])
            }
            if let segment {
                try execute("""
                    INSERT INTO session_segments(id, session_id, started_at, ended_at, actual_duration)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO NOTHING
                    """, [
                        .uuid(segment.id), .uuid(segment.sessionID), .date(segment.startedAt),
                        .date(segment.endedAt), .real(segment.actualDuration)
                    ])
            }
            try writeState(state)
        }
    }

    private func writeState(_ state: StoredTimerState) throws {
        try execute("""
            INSERT INTO timer_state(singleton, payload) VALUES (1, ?)
            ON CONFLICT(singleton) DO UPDATE SET payload = excluded.payload
            """, [.data(try JSONEncoder().encode(state))])
    }

    func history(limit: Int? = 100, filter: AnalyticsFilter = .all) throws -> [HistoryEntry] {
        var condition = ""
        var values: [SQLValue] = []
        switch filter {
        case .all: break
        case .unassigned: condition = "AND s.project_id IS NULL"
        case let .project(id):
            condition = "AND s.project_id = ?"
            values.append(.uuid(id))
        case let .task(id):
            condition = "AND s.task_id = ?"
            values.append(.uuid(id))
        }
        if let limit { values.append(.real(Double(max(1, limit)))) }
        return try query("""
            SELECT s.id, s.project_id, s.started_at, s.ended_at, s.planned_duration,
                   s.actual_duration, s.status, p.name, p.color, s.mode, s.task_id, t.name
            FROM sessions AS s
            LEFT JOIN projects AS p ON p.id = s.project_id
            LEFT JOIN tasks AS t ON t.id = s.task_id
            WHERE s.status != 'active' AND s.actual_duration > 0 \(condition)
            ORDER BY s.started_at DESC, s.id DESC
            \(limit == nil ? "" : "LIMIT ?")
            """, values) { row in
            guard let status = FocusSessionStatus(rawValue: try text(row, 6)),
                  let mode = TimerMode(rawValue: try text(row, 9)) else {
                throw SQLiteStoreError(message: "Invalid session status or mode")
            }
            return HistoryEntry(
                session: FocusSession(
                    id: try uuid(row, 0),
                    projectID: try optionalUUID(row, 1),
                    startedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 2)),
                    plannedDuration: mode == .flow ? nil : sqlite3_column_double(row, 4),
                    actualDuration: sqlite3_column_double(row, 5),
                    endedAt: date(row, 3),
                    status: status, mode: mode == .flow ? .flow : nil, taskID: try optionalUUID(row, 10)
                ),
                projectName: optionalText(row, 7),
                projectColor: optionalText(row, 8).flatMap(ProjectColor.init(rawValue:)),
                taskName: optionalText(row, 11)
            )
        }
    }

    func createHistorySession(_ input: HistorySessionInput, now: Date) throws {
        try validateHistoryInput(input)
        let end = input.startedAt.addingTimeInterval(input.duration)
        guard end <= now else { throw HistoryEditError.futureSession }
        let id = UUID()
        try transaction {
            try validateTask(input.taskID, for: input.projectID)
            try execute("""
                INSERT INTO sessions(id, project_id, started_at, ended_at, planned_duration, actual_duration, status, task_id)
                VALUES (?, ?, ?, ?, ?, ?, 'completed', ?)
                """, [
                    .uuid(id), .uuid(input.projectID), .date(input.startedAt), .date(end),
                    .real(input.duration), .real(input.duration), .uuid(input.taskID)
                ])
            try insertHistorySegment(sessionID: id, input: input, end: end)
        }
    }

    func editHistorySession(_ id: UUID, input: HistorySessionInput, now: Date) throws {
        try validateHistoryInput(input)
        try transaction {
            try validateTask(input.taskID, for: input.projectID)
            guard let original = try query("""
                SELECT started_at, ended_at, actual_duration FROM sessions
                WHERE id = ? AND status != 'active' AND actual_duration > 0
                """, [.uuid(id)], map: { row in
                    (start: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                     end: date(row, 1), duration: sqlite3_column_double(row, 2))
                }).first else { throw HistoryEditError.unavailable }

            let delta = input.startedAt.timeIntervalSince(original.start)
            let durationChanged = input.duration != original.duration
            let end: Date?
            if durationChanged {
                end = input.startedAt.addingTimeInterval(input.duration)
            } else {
                end = original.end?.addingTimeInterval(delta)
            }
            if durationChanged || delta != 0 {
                let sessionEnd = end ?? input.startedAt.addingTimeInterval(input.duration)
                guard sessionEnd <= now else { throw HistoryEditError.futureSession }
                if !durationChanged {
                    let segments = try segments(for: id)
                    guard segments.allSatisfy({ $0.endedAt.addingTimeInterval(delta) <= now }) else {
                        throw HistoryEditError.futureSession
                    }
                }
            }
            try execute("""
                UPDATE sessions SET project_id = ?, started_at = ?, ended_at = ?, actual_duration = ?, task_id = ?
                WHERE id = ?
                """, [.uuid(input.projectID), .date(input.startedAt), .date(end), .real(input.duration), .uuid(input.taskID), .uuid(id)])

            if durationChanged, let end {
                // A manual duration correction represents one continuous focus interval.
                try execute("DELETE FROM session_segments WHERE session_id = ?", [.uuid(id)])
                try insertHistorySegment(sessionID: id, input: input, end: end)
            } else if delta != 0 {
                // Moving a session in time preserves each confirmed focus segment and pause.
                try execute("""
                    UPDATE session_segments SET started_at = started_at + ?, ended_at = ended_at + ?
                    WHERE session_id = ?
                    """, [.real(delta), .real(delta), .uuid(id)])
            }
        }
    }

    func deleteHistorySession(_ id: UUID) throws {
        try transaction {
            let available = try query("""
                SELECT 1 FROM sessions WHERE id = ? AND status != 'active' AND actual_duration > 0
                """, [.uuid(id)]) { _ in true }.first ?? false
            guard available else { throw HistoryEditError.unavailable }
            try execute("DELETE FROM session_segments WHERE session_id = ?", [.uuid(id)])
            try execute("DELETE FROM sessions WHERE id = ?", [.uuid(id)])
        }
    }

    private func validateHistoryInput(_ input: HistorySessionInput) throws {
        guard input.duration.isFinite, input.duration > 0,
              input.startedAt.timeIntervalSince1970.isFinite,
              input.startedAt.addingTimeInterval(input.duration).timeIntervalSince1970.isFinite else {
            throw HistoryEditError.invalidDuration
        }
    }

    private func insertHistorySegment(sessionID: UUID, input: HistorySessionInput, end: Date) throws {
        try execute("""
            INSERT INTO session_segments(id, session_id, started_at, ended_at, actual_duration)
            VALUES (?, ?, ?, ?, ?)
            """, [.uuid(UUID()), .uuid(sessionID), .date(input.startedAt), .date(end), .real(input.duration)])
    }

    func analyticsSegments(in interval: DateInterval) throws -> [AnalyticsSegment] {
        try query("""
            SELECT g.session_id, s.project_id, p.name, p.color,
                   g.started_at, g.ended_at, g.actual_duration, s.task_id, t.name, s.mode, s.status
            FROM session_segments AS g
            JOIN sessions AS s ON s.id = g.session_id
            LEFT JOIN projects AS p ON p.id = s.project_id
            LEFT JOIN tasks AS t ON t.id = s.task_id
            WHERE g.ended_at > ? AND g.started_at < ?
            ORDER BY g.started_at, g.id
            """, [.date(interval.start), .date(interval.end)]) { row in
            guard let mode = TimerMode(rawValue: try text(row, 9)),
                  let status = FocusSessionStatus(rawValue: try text(row, 10)) else {
                throw SQLiteStoreError(message: "Invalid analytics session mode or status")
            }
            return AnalyticsSegment(
                sessionID: try uuid(row, 0), projectID: try optionalUUID(row, 1),
                projectName: optionalText(row, 2),
                projectColor: optionalText(row, 3).flatMap(ProjectColor.init(rawValue:)),
                startedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 4)),
                endedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 5)),
                actualDuration: sqlite3_column_double(row, 6),
                taskID: try optionalUUID(row, 7), taskName: optionalText(row, 8), mode: mode, status: status
            )
        }
    }

    func dailyFocusTotals(filter: AnalyticsFilter, calendar: Calendar) throws -> [Date: TimeInterval] {
        let condition: String
        let values: [SQLValue]
        switch filter {
        case .all: (condition, values) = ("1", [])
        case .unassigned: (condition, values) = ("s.project_id IS NULL", [])
        case let .project(id): (condition, values) = ("s.project_id = ?", [.uuid(id)])
        case let .task(id): (condition, values) = ("s.task_id = ?", [.uuid(id)])
        }
        var totals: [Date: TimeInterval] = [:]
        let statement = try prepare("""
            SELECT g.started_at, g.ended_at, g.actual_duration
            FROM session_segments AS g JOIN sessions AS s ON s.id = g.session_id
            WHERE \(condition)
            """, values)
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                AnalyticsService.addDailyActivity(
                    startedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)),
                    endedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                    duration: sqlite3_column_double(statement, 2), calendar: calendar, totals: &totals
                )
            case SQLITE_DONE: return totals
            default: throw failure()
            }
        }
    }

    func segments(for sessionID: UUID) throws -> [FocusSegment] {
        try query("""
            SELECT id, started_at, ended_at, actual_duration
            FROM session_segments WHERE session_id = ? ORDER BY started_at, id
            """, [.uuid(sessionID)]) { row in
            FocusSegment(
                id: try uuid(row, 0), sessionID: sessionID,
                startedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)),
                endedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 2)),
                actualDuration: sqlite3_column_double(row, 3)
            )
        }
    }

    private func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }

    private func query<T>(
        _ sql: String, _ values: [SQLValue] = [],
        map: (OpaquePointer) throws -> T
    ) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try map(statement))
            case SQLITE_DONE: return rows
            default: throw failure()
            }
        }
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &handle, nil) == SQLITE_OK,
              let statement = handle else { throw failure() }
        do {
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let result: Int32
                switch value {
                case let .text(value):
                    result = value.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
                case let .real(value):
                    result = sqlite3_bind_double(statement, index, value)
                case let .data(value):
                    result = value.withUnsafeBytes {
                        sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient)
                    }
                case .null:
                    result = sqlite3_bind_null(statement, index)
                }
                guard result == SQLITE_OK else { throw failure() }
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    private func failure() -> SQLiteStoreError {
        SQLiteStoreError(message: String(cString: sqlite3_errmsg(connection)))
    }

    private func text(_ row: OpaquePointer, _ index: Int32) throws -> String {
        guard let value = optionalText(row, index) else { throw SQLiteStoreError(message: "Invalid text column") }
        return value
    }

    private func optionalText(_ row: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(row, index) != SQLITE_NULL,
              let value = sqlite3_column_text(row, index) else { return nil }
        return String(cString: value)
    }

    private func uuid(_ row: OpaquePointer, _ index: Int32) throws -> UUID {
        guard let value = UUID(uuidString: try text(row, index)) else { throw SQLiteStoreError(message: "Invalid UUID column") }
        return value
    }

    private func optionalUUID(_ row: OpaquePointer, _ index: Int32) throws -> UUID? {
        guard sqlite3_column_type(row, index) != SQLITE_NULL else { return nil }
        return try uuid(row, index)
    }

    private func date(_ row: OpaquePointer, _ index: Int32) -> Date? {
        guard sqlite3_column_type(row, index) != SQLITE_NULL else { return nil }
        return Date(timeIntervalSince1970: sqlite3_column_double(row, index))
    }
}
