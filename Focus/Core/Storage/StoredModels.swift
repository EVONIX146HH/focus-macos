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

enum FocusSessionStatus: String, Codable, Sendable {
    case active
    case completed
    case endedEarly
}

struct FocusSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let projectID: UUID?
    let startedAt: Date
    let plannedDuration: TimeInterval
    var actualDuration: TimeInterval
    var endedAt: Date?
    var status: FocusSessionStatus
}

/// The currently running portion of a session. Its start is checkpointed;
/// only confirmed elapsed time is written to the segment history.
struct ActiveFocusSegment: Codable, Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let remainingAtStart: TimeInterval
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
}

struct HistoryEntry: Identifiable, Equatable, Sendable {
    let session: FocusSession
    let projectName: String?
    let projectColor: ProjectColor?

    var id: UUID { session.id }
}

struct HistorySessionInput: Equatable, Sendable {
    let projectID: UUID?
    let startedAt: Date
    let duration: TimeInterval
}

enum HistoryEditError: Error {
    case invalidDuration
    case futureSession
    case unavailable
    case pendingSave

    var localizationKey: String {
        switch self {
        case .invalidDuration: "history.error.duration"
        case .futureSession: "history.error.future"
        case .unavailable: "history.error.unavailable"
        case .pendingSave: "storage.pending"
        }
    }
}
