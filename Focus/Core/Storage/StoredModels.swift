import Foundation

enum ProjectColor: String, Codable, CaseIterable, Sendable {
    case purple, teal, blue, orange, pink, slate
}

struct FocusProject: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var color: ProjectColor
    let createdAt: Date
    var archivedAt: Date?

    var isArchived: Bool { archivedAt != nil }
}

struct FocusTask: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let projectID: UUID
    var name: String
    let createdAt: Date
    var completedAt: Date?

    var isCompleted: Bool { completedAt != nil }
}

enum FocusSessionStatus: String, Codable, Sendable {
    case active
    case completed
    case endedEarly
}

struct FocusSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let projectID: UUID?
    let startedAt: Date
    let plannedDuration: TimeInterval?
    var actualDuration: TimeInterval
    var endedAt: Date?
    var status: FocusSessionStatus
    // Missing in older checkpoints and ordinary Pomodoro records.
    var mode: TimerMode? = nil
    var taskID: UUID? = nil

    var isFlow: Bool { mode == .flow }
}

/// The currently running portion of a session. Its start is checkpointed;
/// only confirmed elapsed time is written to the segment history.
struct ActiveFocusSegment: Codable, Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let elapsedAtStart: TimeInterval

    init(id: UUID, startedAt: Date, elapsedAtStart: TimeInterval) {
        self.id = id
        self.startedAt = startedAt
        self.elapsedAtStart = elapsedAtStart
    }

    private enum CodingKeys: String, CodingKey { case id, startedAt, elapsedAtStart }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        // Pre-Flow checkpoints stored remainingAtStart. Interrupted open segments
        // are always discarded on recovery, so only their identity needs decoding.
        elapsedAtStart = try values.decodeIfPresent(TimeInterval.self, forKey: .elapsedAtStart) ?? 0
    }
}

struct FocusSegment: Identifiable, Equatable, Sendable {
    let id: UUID
    let sessionID: UUID
    let startedAt: Date
    let endedAt: Date
    let actualDuration: TimeInterval
}

struct StoredTimerState: Codable, Equatable, Sendable {
    let checkpoint: TimerCheckpoint
    let selectedProjectID: UUID?
    let activeSession: FocusSession?
    let activeSegment: ActiveFocusSegment?
    var selectedTaskID: UUID? = nil
}

struct HistoryEntry: Identifiable, Equatable, Sendable {
    let session: FocusSession
    let projectName: String?
    let projectColor: ProjectColor?
    var taskName: String? = nil

    var id: UUID { session.id }
}

struct HistorySessionInput: Equatable, Sendable {
    let projectID: UUID?
    let startedAt: Date
    let duration: TimeInterval
    var taskID: UUID? = nil
}

enum HistoryEditError: Error {
    case invalidDuration
    case futureSession
    case unavailable
    case pendingSave
    case taskProjectMismatch

    var localizationKey: String {
        switch self {
        case .invalidDuration: "history.error.duration"
        case .futureSession: "history.error.future"
        case .unavailable: "history.error.unavailable"
        case .pendingSave: "storage.pending"
        case .taskProjectMismatch: "task.error.project"
        }
    }
}
