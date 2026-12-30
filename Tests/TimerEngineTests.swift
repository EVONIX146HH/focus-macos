import XCTest

final class TimerEngineTests: XCTestCase {
    func testWidgetCountdownAndFlowProjectWithoutDisplayTicks() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let timer = WidgetTimerState(mode: .pomodoro, phase: .focus, state: .running, anchor: now,
                                     remaining: 600, elapsed: 900, duration: 1500,
                                     project: "Luma", task: "Widget", canControl: true)
        XCTAssertEqual(timer.countdownEnd, now.addingTimeInterval(600))
        XCTAssertEqual(timer.seconds(at: now.addingTimeInterval(20)), 580)
        XCTAssertEqual(timer.progress(at: now), 0.6, accuracy: 0.0001)
        XCTAssertTrue(timer.permits(.pause, at: now))
        XCTAssertFalse(timer.permits(.start, at: now))
        XCTAssertFalse(timer.permits(.pause, at: now.addingTimeInterval(600)))
        let flow = WidgetTimerState(mode: .flow, phase: .focus, state: .running, anchor: now,
                                    remaining: 0, elapsed: 100, duration: 0,
                                    project: nil, task: nil, canControl: true)
        XCTAssertEqual(flow.flowStart, now.addingTimeInterval(-100))
        XCTAssertEqual(flow.seconds(at: now.addingTimeInterval(20)), 120)
        XCTAssertTrue(flow.permits(.finish, at: now))
        XCTAssertFalse(flow.permits(.skip, at: now))
    }

    func testWidgetControlRoutesRejectMalformedAndStaleState() throws {
        let token = UUID()
        let route = WidgetRoute.control(.pause, token)
        XCTAssertEqual(WidgetRoute(url: route.url), route)
        XCTAssertEqual(WidgetRoute(url: WidgetRoute.timer.url), .timer)
        XCTAssertNil(WidgetRoute(url: try XCTUnwrap(URL(string: "luma-focus-widget://control/pause?token=invalid"))))
        XCTAssertNil(WidgetRoute(url: try XCTUnwrap(URL(string: "luma-focus-widget://control/pause?token=\(token)&extra=1"))))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let original = WidgetTimerState(mode: .pomodoro, phase: .focus, state: .running, anchor: now,
                                        remaining: 600, elapsed: 900, duration: 1500, project: "A", task: nil, canControl: true)
        let later = WidgetTimerState(mode: .pomodoro, phase: .focus, state: .running, anchor: now.addingTimeInterval(30),
                                     remaining: 570, elapsed: 930, duration: 1500, project: "A", task: nil, canControl: true)
        let paused = WidgetTimerState(mode: .pomodoro, phase: .focus, state: .paused, anchor: now.addingTimeInterval(30),
                                      remaining: 570, elapsed: 930, duration: 1500, project: "A", task: nil, canControl: true)
        XCTAssertTrue(original.matchesControlState(later))
        XCTAssertFalse(original.matchesControlState(paused))
    }

    func testWidgetProductivityRollsOverWithoutAppRunning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        let dayAfter = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: today))
        let productivity = WidgetProductivity(day: today, days: [WidgetActivityDay(date: today, duration: 600)],
                                               sessionCount: 1, currentStreak: 3, lastActiveDay: today)
        XCTAssertEqual(productivity.duration(at: today, calendar: calendar), 600)
        XCTAssertEqual(productivity.sessionCount(at: tomorrow, calendar: calendar), 0)
        XCTAssertEqual(productivity.streak(at: tomorrow, calendar: calendar), 3)
        XCTAssertEqual(productivity.streak(at: dayAfter, calendar: calendar), 0)
        let recent = productivity.recentDays(at: tomorrow, calendar: calendar)
        XCTAssertEqual(recent.count, 7)
        XCTAssertEqual(recent[5].duration, 600)
        XCTAssertEqual(recent[6].duration, 0)
    }

    func testStandardTimerStartsReady() {
        let engine = TimerEngine()
        let snapshot = engine.snapshot(at: 0)

        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.state, .ready)
        XCTAssertEqual(snapshot.timeText, "25:00")
        XCTAssertEqual(snapshot.progress, 0)
    }

    func testFlowCountsUpWithoutDeadlineAndExcludesPausedTime() throws {
        var engine = TimerEngine()
        XCTAssertTrue(engine.selectMode(.flow))
        XCTAssertEqual(engine.snapshot(at: 0).timeText, "00:00")
        XCTAssertEqual(engine.snapshot(at: 0).mode, .flow)
        XCTAssertEqual(engine.snapshot(at: 0).durationSeconds, 0)
        engine.start(at: 10)
        XCTAssertEqual(engine.snapshot(at: 71.9).timeText, "01:01")
        XCTAssertFalse(engine.advanceIfFinished(at: 3810))
        XCTAssertEqual(engine.snapshot(at: 3810).timeText, "01:03:20")
        XCTAssertFalse(engine.selectPhase(.shortBreak))
        XCTAssertFalse(engine.selectMode(.pomodoro))
        engine.pause(at: 3810.5)
        XCTAssertEqual(engine.elapsed(at: 5000), 3800.5, accuracy: 0.001)
        let data = try JSONEncoder().encode(engine.checkpoint(at: 5000))
        let checkpoint = try JSONDecoder().decode(TimerCheckpoint.self, from: data)
        var restored = TimerEngine(checkpoint: checkpoint)
        XCTAssertEqual(restored.mode, .flow)
        XCTAssertEqual(restored.state, .paused)
        restored.start(at: 100)
        XCTAssertEqual(restored.elapsed(at: 110), 3810.5, accuracy: 0.001)
        restored.reset()
        XCTAssertEqual(restored.snapshot(at: 120).timeText, "00:00")
        XCTAssertEqual(restored.snapshot(at: 120).mode, .flow)
        XCTAssertTrue(restored.selectMode(.pomodoro))
        XCTAssertEqual(restored.snapshot(at: 120).timeText, "25:00")
    }

    func testFlowDoesNotChangePomodoroCycleOrUseIntervalConfiguration() {
        var engine = TimerEngine(configuration: TimerConfiguration(focusDuration: 10))
        engine.start(at: 0)
        XCTAssertTrue(engine.advanceIfFinished(at: 10))
        XCTAssertEqual(engine.completedFocusSessions, 1)
        XCTAssertTrue(engine.selectMode(.flow))
        engine.start(at: 20)
        XCTAssertFalse(engine.applyConfiguration(TimerConfiguration(focusDuration: 20)))
        XCTAssertFalse(engine.advanceIfFinished(at: 2000))
        engine.skip()
        XCTAssertEqual(engine.mode, .flow)
        XCTAssertEqual(engine.completedFocusSessions, 1)
        XCTAssertTrue(engine.applyConfiguration(TimerConfiguration(focusDuration: 20)))
        XCTAssertEqual(engine.snapshot(at: 2000).timeText, "00:00")
        XCTAssertTrue(engine.selectMode(.pomodoro))
        XCTAssertEqual(engine.snapshot(at: 2000).timeText, "00:20")
        XCTAssertEqual(engine.completedFocusSessions, 1)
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
