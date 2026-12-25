import Foundation

/// Tracks actual active work separately from the Pomodoro cycle. Pauses,
/// breaks and unconfirmed elapsed time after an interruption never count.
struct FocusSessionTracker {
    private(set) var session: FocusSession?
    private(set) var activeSegment: ActiveFocusSegment?

    init(restoring session: FocusSession? = nil) {
        self.session = session
        // A running checkpoint only confirms the previous closed segments.
        activeSegment = nil
    }

    mutating func begin(projectID: UUID?, remaining: TimeInterval, at now: Date) {
        if session == nil {
            session = FocusSession(
                id: UUID(), projectID: projectID, startedAt: now,
                plannedDuration: remaining, actualDuration: 0,
                endedAt: nil, status: .active
            )
        }
        activeSegment = ActiveFocusSegment(
            id: UUID(), startedAt: now, remainingAtStart: remaining
        )
    }

    mutating func pause(remaining: TimeInterval) -> FocusSegment? {
        guard let activeSegment, var session else { return nil }
        self.activeSegment = nil
        let actual = min(activeSegment.remainingAtStart, max(0, activeSegment.remainingAtStart - remaining))
        guard actual > 0 else { return nil }

        session.actualDuration += actual
        self.session = session
        return FocusSegment(
            id: activeSegment.id, sessionID: session.id,
            startedAt: activeSegment.startedAt,
            endedAt: activeSegment.startedAt.addingTimeInterval(actual),
            actualDuration: actual
        )
    }

    mutating func finish(
        remaining: TimeInterval, at now: Date, completed: Bool
    ) -> (session: FocusSession?, segment: FocusSegment?) {
        let segment = pause(remaining: remaining)
        guard var session else { return (nil, segment) }
        session.status = completed ? .completed : .endedEarly
        let lastActiveEnd = segment?.endedAt ?? session.startedAt
        session.endedAt = completed ? max(session.startedAt, segment?.endedAt ?? now) : max(lastActiveEnd, now)
        self.session = nil
        return (session, segment)
    }
}
