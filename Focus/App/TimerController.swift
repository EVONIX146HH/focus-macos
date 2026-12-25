import Foundation
import Observation

@MainActor
@Observable
final class TimerController {
    private(set) var snapshot: TimerSnapshot

    @ObservationIgnored private var engine: TimerEngine
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let clock = ContinuousClock()
    @ObservationIgnored private let origin = ContinuousClock.now
    @ObservationIgnored private var displayTimer: Timer?
    @ObservationIgnored private var onSnapshotChange: ((TimerSnapshot) -> Void)?

    private static let checkpointKey = "timer.checkpoint.v1"

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let checkpoint = defaults?.data(forKey: Self.checkpointKey)
            .flatMap { try? JSONDecoder().decode(TimerCheckpoint.self, from: $0) }
        let engine = TimerEngine(checkpoint: checkpoint)
        self.engine = engine
        snapshot = engine.snapshot(at: 0)
    }

    func observeSnapshot(_ observer: @escaping (TimerSnapshot) -> Void) {
        onSnapshotChange = observer
        observer(snapshot)
    }

    func toggle() {
        let now = monotonicTime
        if engine.advanceIfFinished(at: now) {
            stateDidChange(at: now)
            return
        }

        if engine.state == .running {
            engine.pause(at: now)
        } else {
            engine.start(at: now)
        }
        stateDidChange(at: now)
    }

    func reset() {
        let now = monotonicTime
        _ = engine.advanceIfFinished(at: now)
        engine.reset()
        stateDidChange(at: now)
    }

    func skip() {
        let now = monotonicTime
        if !engine.advanceIfFinished(at: now) {
            engine.skip()
        }
        stateDidChange(at: now)
    }

    func selectPhase(_ phase: TimerPhase) {
        let now = monotonicTime
        guard engine.selectPhase(phase) else { return }
        stateDidChange(at: now)
    }

    func pauseForSystemSleep() {
        guard engine.state == .running else { return }
        let now = monotonicTime
        engine.pause(at: now)
        stateDidChange(at: now)
    }

    func refresh() {
        let now = monotonicTime
        if engine.advanceIfFinished(at: now) {
            stateDidChange(at: now)
        } else {
            publish(at: now)
        }
    }

    private var monotonicTime: TimeInterval {
        let elapsed = origin.duration(to: clock.now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    private func stateDidChange(at now: TimeInterval) {
        if let data = try? JSONEncoder().encode(engine.checkpoint(at: now)) {
            defaults?.set(data, forKey: Self.checkpointKey)
        }
        publish(at: now)
        updateDisplayTimer()
    }

    private func publish(at now: TimeInterval) {
        let next = engine.snapshot(at: now)
        guard next != snapshot else { return }

        snapshot = next
        onSnapshotChange?(next)
    }

    private func updateDisplayTimer() {
        if engine.state == .running {
            guard displayTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            displayTimer = timer
        } else {
            displayTimer?.invalidate()
            displayTimer = nil
        }
    }
}
