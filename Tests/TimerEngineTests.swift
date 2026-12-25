import XCTest

final class TimerEngineTests: XCTestCase {
    func testStandardTimerStartsReady() {
        let engine = TimerEngine()
        let snapshot = engine.snapshot(at: 0)

        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.state, .ready)
        XCTAssertEqual(snapshot.timeText, "25:00")
        XCTAssertEqual(snapshot.progress, 0)
    }

    func testTimerUsesMonotonicElapsedTimeAndDoesNotNeedTicks() {
        var engine = TimerEngine()
        engine.start(at: 100)

        XCTAssertEqual(engine.snapshot(at: 100.25).remainingSeconds, 1500)
        XCTAssertEqual(engine.snapshot(at: 160.75).timeText, "24:00")
        XCTAssertEqual(engine.snapshot(at: 1599.5).remainingSeconds, 1)
        XCTAssertEqual(engine.snapshot(at: 1600).remainingSeconds, 0)
        XCTAssertTrue(engine.advanceIfFinished(at: 1600))
        XCTAssertEqual(engine.snapshot(at: 1600).timeText, "05:00")
    }

    func testPauseAndResumeDoNotCountPausedTime() {
        var engine = TimerEngine()
        engine.start(at: 10)
        engine.pause(at: 110.25)

        XCTAssertEqual(engine.snapshot(at: 1000).state, .paused)
        XCTAssertEqual(engine.remaining(at: 1000), 1399.75, accuracy: 0.001)

        engine.start(at: 1000)
        XCTAssertEqual(engine.remaining(at: 1050), 1349.75, accuracy: 0.001)
    }

    func testResetRestoresCurrentPhase() {
        var engine = TimerEngine()
        engine.skip()
        engine.start(at: 12)
        engine.reset()

        XCTAssertEqual(engine.snapshot(at: 100).phase, .shortBreak)
        XCTAssertEqual(engine.snapshot(at: 100).state, .ready)
        XCTAssertEqual(engine.remaining(at: 100), 300)
    }

    func testFourCompletedFocusIntervalsLeadToLongBreak() {
        let configuration = TimerConfiguration(
            focusDuration: 10, shortBreakDuration: 5, longBreakDuration: 15
        )
        var engine = TimerEngine(configuration: configuration)
        var now = 0.0

        for session in 1...4 {
            engine.start(at: now)
            now += 10

            XCTAssertTrue(engine.advanceIfFinished(at: now))
            XCTAssertEqual(engine.completedFocusSessions, session)
            XCTAssertFalse(engine.advanceIfFinished(at: now))

            if session < 4 {
                XCTAssertEqual(engine.phase, .shortBreak)
                engine.start(at: now)
                now += 5
                XCTAssertTrue(engine.advanceIfFinished(at: now))
                XCTAssertEqual(engine.phase, .focus)
            }
        }

        XCTAssertEqual(engine.phase, .longBreak)
        XCTAssertEqual(engine.state, .ready)
        engine.start(at: now)
        XCTAssertTrue(engine.advanceIfFinished(at: now + 15))
        XCTAssertEqual(engine.phase, .focus)
        XCTAssertEqual(engine.completedFocusSessions, 0)
    }

    func testSkipDoesNotCountIncompletePomodoro() {
        var engine = TimerEngine()
        engine.start(at: 0)
        engine.skip()

        XCTAssertEqual(engine.phase, .shortBreak)
        XCTAssertEqual(engine.completedFocusSessions, 0)
        XCTAssertEqual(engine.state, .ready)
        engine.skip()
        XCTAssertEqual(engine.phase, .focus)
    }

    func testDelayedWakeUpDoesNotAdvanceMultipleIntervals() {
        var engine = TimerEngine()
        engine.start(at: 0)

        XCTAssertTrue(engine.advanceIfFinished(at: 10_000))
        XCTAssertEqual(engine.phase, .shortBreak)
        XCTAssertEqual(engine.state, .ready)
        XCTAssertEqual(engine.completedFocusSessions, 1)
        XCTAssertEqual(engine.remaining(at: 10_000), 300)
        XCTAssertFalse(engine.advanceIfFinished(at: 10_000))
    }

    func testPauseAfterDeadlineCompletesInterval() {
        var engine = TimerEngine()
        engine.start(at: 0)
        engine.pause(at: 1501)

        XCTAssertEqual(engine.phase, .shortBreak)
        XCTAssertEqual(engine.completedFocusSessions, 1)
        XCTAssertEqual(engine.state, .ready)
    }

    func testCheckpointRestoresPausedInterval() throws {
        var engine = TimerEngine()
        engine.start(at: 0)
        engine.pause(at: 123.5)
        let data = try JSONEncoder().encode(engine.checkpoint(at: 123.5))
        let checkpoint = try JSONDecoder().decode(TimerCheckpoint.self, from: data)
        let restored = TimerEngine(checkpoint: checkpoint)

        XCTAssertEqual(restored.phase, .focus)
        XCTAssertEqual(restored.state, .paused)
        XCTAssertEqual(restored.remaining(at: 20), 1376.5, accuracy: 0.001)
    }

    func testInterruptedRunningSessionRestoresAsPaused() {
        var engine = TimerEngine()
        engine.start(at: 0)
        let restored = TimerEngine(checkpoint: engine.checkpoint(at: 500))

        XCTAssertEqual(restored.state, .paused)
        XCTAssertEqual(restored.remaining(at: 9999), 1000)
    }

    func testInvalidCheckpointFallsBackToReady() {
        let checkpoint = TimerCheckpoint(
            phase: .longBreak, state: .paused, remainingDuration: -4,
            completedFocusSessions: 4
        )
        let engine = TimerEngine(checkpoint: checkpoint)

        XCTAssertEqual(engine.phase, .focus)
        XCTAssertEqual(engine.state, .ready)
        XCTAssertEqual(engine.snapshot(at: 0).timeText, "25:00")
    }

    func testManuallySelectIntervalOnlyWhenReady() {
        var engine = TimerEngine()
        XCTAssertTrue(engine.selectPhase(.longBreak))
        XCTAssertEqual(engine.snapshot(at: 0).timeText, "15:00")
        engine.start(at: 0)
        XCTAssertFalse(engine.selectPhase(.focus))
        engine.pause(at: 10)
        XCTAssertFalse(engine.selectPhase(.focus))
        engine.reset()
        XCTAssertTrue(engine.selectPhase(.focus))
        XCTAssertEqual(engine.snapshot(at: 20).timeText, "25:00")
    }

    func testManualFocusAfterCompletedCycleStartsNewCycle() {
        let configuration = TimerConfiguration(focusDuration: 10, focusSessionsPerCycle: 1)
        var engine = TimerEngine(configuration: configuration)
        engine.start(at: 0)
        XCTAssertTrue(engine.advanceIfFinished(at: 10))
        XCTAssertEqual(engine.phase, .longBreak)
        XCTAssertTrue(engine.selectPhase(.focus))
        XCTAssertEqual(engine.completedFocusSessions, 0)
    }

}
