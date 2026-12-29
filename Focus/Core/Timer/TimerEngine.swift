import Foundation

enum TimerMode: String, Codable, Hashable, CaseIterable, Sendable {
    case pomodoro, flow

    var localizationKey: String { "mode." + rawValue }
}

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
    var mode: TimerMode = .pomodoro
    var elapsedSeconds = 0

    var progress: Double {
        mode == .pomodoro ? 1 - Double(remainingSeconds) / Double(durationSeconds) : 0
    }

    var timeText: String {
        let total = mode == .flow ? elapsedSeconds : remainingSeconds
        if mode == .flow, total >= 3600 {
            return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// State that can change only on an interval or control transition. Views
/// observing it are not invalidated by the one-second countdown changes.
struct TimerPresentation: Equatable, Sendable {
    let mode: TimerMode
    let phase: TimerPhase
    let state: TimerRunState
    let durationSeconds: Int
    let completedFocusSessions: Int
    let focusSessionsPerCycle: Int

    init(_ snapshot: TimerSnapshot) {
        mode = snapshot.mode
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
    // Present only in stopwatch checkpoints. Older checkpoints are Pomodoro timers.
    var flowElapsedDuration: TimeInterval? = nil
}

/// Pure timer state machine. All supplied instants use the same monotonic time scale.
struct TimerEngine {
    private(set) var configuration: TimerConfiguration
    private(set) var mode: TimerMode = .pomodoro
    private(set) var phase: TimerPhase = .focus
    private(set) var state: TimerRunState = .ready
    private(set) var completedFocusSessions = 0

    private var remainingAtAnchor: TimeInterval
    private var flowElapsedAtAnchor: TimeInterval = 0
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
              (0...restoredConfiguration.focusSessionsPerCycle).contains(checkpoint.completedFocusSessions)
        else { return }
        if let elapsed = checkpoint.flowElapsedDuration {
            guard elapsed.isFinite, elapsed >= 0, elapsed < Double(Int.max), checkpoint.phase == .focus,
                  checkpoint.state != .ready || elapsed == 0 else { return }
            mode = .flow
            flowElapsedAtAnchor = elapsed
        } else {
            guard checkpoint.remainingDuration.isFinite, checkpoint.remainingDuration > 0,
                  checkpoint.remainingDuration <= restoredConfiguration.duration(of: checkpoint.phase) else { return }
            remainingAtAnchor = checkpoint.remainingDuration
        }

        self.configuration = restoredConfiguration
        phase = checkpoint.phase
        completedFocusSessions = checkpoint.completedFocusSessions
        // An interrupted process cannot reliably establish how much work happened
        // after its last checkpoint. Restore running sessions as paused.
        state = checkpoint.state == .running ? .paused : checkpoint.state
        if state == .ready { applyConfiguration(configuration) }
    }

    func remaining(at now: TimeInterval) -> TimeInterval {
        guard mode == .pomodoro else { return 0 }
        return max(0, remainingAtAnchor - activeElapsed(at: now))
    }

    func elapsed(at now: TimeInterval) -> TimeInterval {
        if mode == .flow { return flowElapsedAtAnchor + activeElapsed(at: now) }
        return configuration.duration(of: phase) - remaining(at: now)
    }

    private func activeElapsed(at now: TimeInterval) -> TimeInterval {
        startedAt.map { max(0, now - $0) } ?? 0
    }

    func snapshot(at now: TimeInterval) -> TimerSnapshot {
        TimerSnapshot(
            phase: phase,
            state: state,
            remainingSeconds: Int(ceil(remaining(at: now))),
            durationSeconds: mode == .flow ? 0 : Int(ceil(configuration.duration(of: phase))),
            completedFocusSessions: completedFocusSessions,
            focusSessionsPerCycle: configuration.focusSessionsPerCycle,
            mode: mode,
            elapsedSeconds: mode == .flow ? Int(elapsed(at: now).rounded(.down)) : 0
        )
    }

    func checkpoint(at now: TimeInterval) -> TimerCheckpoint {
        TimerCheckpoint(
            phase: phase,
            state: state,
            remainingDuration: remaining(at: now),
            completedFocusSessions: completedFocusSessions,
            configuration: configuration,
            flowElapsedDuration: mode == .flow ? elapsed(at: now) : nil
        )
    }

    /// Settings affect the next ready interval, never elapsed work in a
    /// running or paused session. Re-evaluate the next break after a focus end.
    @discardableResult
    mutating func applyConfiguration(_ next: TimerConfiguration, recalculateBreak: Bool = false) -> Bool {
        guard state == .ready, next.isValid, configuration != next else { return false }
        configuration = next
        completedFocusSessions = min(completedFocusSessions, next.focusSessionsPerCycle)
        if mode == .flow {
            phase = .focus
        } else if recalculateBreak {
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
        if mode == .flow {
            flowElapsedAtAnchor = elapsed(at: now)
        } else {
            remainingAtAnchor = remaining(at: now)
        }
        startedAt = nil
        state = .paused
    }

    mutating func reset() {
        startedAt = nil
        state = .ready
        remainingAtAnchor = configuration.duration(of: phase)
        flowElapsedAtAnchor = 0
    }

    @discardableResult
    mutating func selectMode(_ next: TimerMode) -> Bool {
        guard state == .ready, mode != next else { return false }
        mode = next
        phase = next == .pomodoro && completedFocusSessions >= configuration.focusSessionsPerCycle ? .longBreak : .focus
        reset()
        return true
    }

    /// An interval can be selected manually only before starting a session.
    @discardableResult
    mutating func selectPhase(_ next: TimerPhase) -> Bool {
        guard mode == .pomodoro, state == .ready, phase != next else { return false }
        if next == .focus && completedFocusSessions >= configuration.focusSessionsPerCycle {
            completedFocusSessions = 0
        }
        phase = next
        reset()
        return true
    }

    /// Skipping a focus interval does not count it as a completed Pomodoro.
    mutating func skip() {
        if mode == .flow { reset() }
        else { advance(completed: false) }
    }

    /// Returns true exactly once when the active interval reaches its deadline.
    @discardableResult
    mutating func advanceIfFinished(at now: TimeInterval) -> Bool {
        guard mode == .pomodoro, state == .running, remaining(at: now) == 0 else { return false }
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
