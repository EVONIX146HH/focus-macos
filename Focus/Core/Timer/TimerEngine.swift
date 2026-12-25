import Foundation

enum TimerPhase: String, Codable, Hashable, Sendable {
    case focus
    case shortBreak
    case longBreak
}

enum TimerRunState: String, Codable, Equatable, Sendable {
    case ready
    case running
    case paused
}

struct TimerConfiguration: Codable, Equatable, Sendable {
    let focusDuration: TimeInterval
    let shortBreakDuration: TimeInterval
    let longBreakDuration: TimeInterval
    let focusSessionsPerCycle: Int

    static let standard = TimerConfiguration()

    init(
        focusDuration: TimeInterval = 25 * 60,
        shortBreakDuration: TimeInterval = 5 * 60,
        longBreakDuration: TimeInterval = 15 * 60,
        focusSessionsPerCycle: Int = 4
    ) {
        precondition(focusDuration.isFinite && focusDuration > 0)
        precondition(shortBreakDuration.isFinite && shortBreakDuration > 0)
        precondition(longBreakDuration.isFinite && longBreakDuration > 0)
        precondition(focusSessionsPerCycle > 0)

        self.focusDuration = focusDuration
        self.shortBreakDuration = shortBreakDuration
        self.longBreakDuration = longBreakDuration
        self.focusSessionsPerCycle = focusSessionsPerCycle
    }

    var isValid: Bool {
        [focusDuration, shortBreakDuration, longBreakDuration].allSatisfy {
            $0.isFinite && $0 > 0 && $0 <= 24 * 60 * 60
        } && (1...100).contains(focusSessionsPerCycle)
    }

    func duration(of phase: TimerPhase) -> TimeInterval {
        switch phase {
        case .focus: focusDuration
        case .shortBreak: shortBreakDuration
        case .longBreak: longBreakDuration
        }
    }
}

struct TimerSnapshot: Equatable, Sendable {
    let phase: TimerPhase
    let state: TimerRunState
    let remainingSeconds: Int
    let durationSeconds: Int
    let completedFocusSessions: Int
    let focusSessionsPerCycle: Int

    var progress: Double {
        1 - Double(remainingSeconds) / Double(durationSeconds)
    }

    var timeText: String {
        let minutes = remainingSeconds / 60
        let seconds = remainingSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// State that can change only on an interval or control transition. Views
/// observing it are not invalidated by the one-second countdown changes.
struct TimerPresentation: Equatable, Sendable {
    let phase: TimerPhase
    let state: TimerRunState
    let durationSeconds: Int
    let completedFocusSessions: Int
    let focusSessionsPerCycle: Int

    init(_ snapshot: TimerSnapshot) {
        phase = snapshot.phase
        state = snapshot.state
        durationSeconds = snapshot.durationSeconds
        completedFocusSessions = snapshot.completedFocusSessions
        focusSessionsPerCycle = snapshot.focusSessionsPerCycle
    }
}

/// A checkpoint is saved only when a session changes state, never on a display tick.
struct TimerCheckpoint: Codable, Equatable, Sendable {
    let phase: TimerPhase
    let state: TimerRunState
    let remainingDuration: TimeInterval
    let completedFocusSessions: Int
    // Optional for checkpoints written by versions before configurable timers.
    var configuration: TimerConfiguration? = nil
}

/// Pure timer state machine. All supplied instants use the same monotonic time scale.
struct TimerEngine {
    private(set) var configuration: TimerConfiguration
    private(set) var phase: TimerPhase = .focus
    private(set) var state: TimerRunState = .ready
    private(set) var completedFocusSessions = 0

    private var remainingAtAnchor: TimeInterval
    private var startedAt: TimeInterval?

    init(
        configuration: TimerConfiguration = .standard,
        checkpoint: TimerCheckpoint? = nil
    ) {
        self.configuration = configuration
        remainingAtAnchor = configuration.focusDuration

        guard let checkpoint else { return }
        let restoredConfiguration = checkpoint.configuration ?? configuration
        guard restoredConfiguration.isValid,
              checkpoint.remainingDuration.isFinite,
              checkpoint.remainingDuration > 0,
              checkpoint.remainingDuration <= restoredConfiguration.duration(of: checkpoint.phase),
              (0...restoredConfiguration.focusSessionsPerCycle).contains(checkpoint.completedFocusSessions)
        else { return }

        self.configuration = restoredConfiguration
        phase = checkpoint.phase
        remainingAtAnchor = checkpoint.remainingDuration
        completedFocusSessions = checkpoint.completedFocusSessions
        // An interrupted process cannot reliably establish how much work happened
        // after its last checkpoint. Restore running sessions as paused.
        state = checkpoint.state == .running ? .paused : checkpoint.state
        if state == .ready { applyConfiguration(configuration) }
    }

    func remaining(at now: TimeInterval) -> TimeInterval {
        guard let startedAt else { return remainingAtAnchor }
        return max(0, remainingAtAnchor - max(0, now - startedAt))
    }

    func snapshot(at now: TimeInterval) -> TimerSnapshot {
        TimerSnapshot(
            phase: phase,
            state: state,
            remainingSeconds: Int(ceil(remaining(at: now))),
            durationSeconds: Int(ceil(configuration.duration(of: phase))),
            completedFocusSessions: completedFocusSessions,
            focusSessionsPerCycle: configuration.focusSessionsPerCycle
        )
    }

    func checkpoint(at now: TimeInterval) -> TimerCheckpoint {
        TimerCheckpoint(
            phase: phase,
            state: state,
            remainingDuration: remaining(at: now),
            completedFocusSessions: completedFocusSessions,
            configuration: configuration
        )
    }

    /// Settings affect the next ready interval, never elapsed work in a
    /// running or paused session. Re-evaluate the next break after a focus end.
    @discardableResult
    mutating func applyConfiguration(_ next: TimerConfiguration, recalculateBreak: Bool = false) -> Bool {
        guard state == .ready, next.isValid, configuration != next else { return false }
        configuration = next
        completedFocusSessions = min(completedFocusSessions, next.focusSessionsPerCycle)
        if recalculateBreak {
            phase = completedFocusSessions >= next.focusSessionsPerCycle ? .longBreak : .shortBreak
        } else if phase != .longBreak && completedFocusSessions >= next.focusSessionsPerCycle {
            phase = .longBreak
        }
        reset()
        return true
    }

    mutating func start(at now: TimeInterval) {
        guard state != .running else { return }
        startedAt = now
        state = .running
    }

    mutating func pause(at now: TimeInterval) {
        guard state == .running else { return }
        if advanceIfFinished(at: now) { return }
        remainingAtAnchor = remaining(at: now)
        startedAt = nil
        state = .paused
    }

    mutating func reset() {
        startedAt = nil
        state = .ready
        remainingAtAnchor = configuration.duration(of: phase)
    }

    /// An interval can be selected manually only before starting a session.
    @discardableResult
    mutating func selectPhase(_ next: TimerPhase) -> Bool {
        guard state == .ready, phase != next else { return false }
        if next == .focus && completedFocusSessions >= configuration.focusSessionsPerCycle {
            completedFocusSessions = 0
        }
        phase = next
        reset()
        return true
    }

    /// Skipping a focus interval does not count it as a completed Pomodoro.
    mutating func skip() {
        advance(completed: false)
    }

    /// Returns true exactly once when the active interval reaches its deadline.
    @discardableResult
    mutating func advanceIfFinished(at now: TimeInterval) -> Bool {
        guard state == .running, remaining(at: now) == 0 else { return false }
        advance(completed: true)
        return true
    }

    private mutating func advance(completed: Bool) {
        switch phase {
        case .focus:
            if completed { completedFocusSessions += 1 }
            phase = completedFocusSessions >= configuration.focusSessionsPerCycle
                ? .longBreak
                : .shortBreak
        case .shortBreak:
            if completedFocusSessions >= configuration.focusSessionsPerCycle {
                completedFocusSessions = 0
            }
            phase = .focus
        case .longBreak:
            completedFocusSessions = 0
            phase = .focus
        }
        reset()
    }
}
