import Foundation
import XCTest

final class PreferencesTests: XCTestCase {
    func testPreferencesPersistAndNormalize() async throws {
        try await MainActor.run {
            let suite = "focus-settings-test-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = PreferencesStore(defaults: defaults)
            XCTAssertEqual(preferences.value.intervals, IntervalPreferences())
            XCTAssertFalse(preferences.value.notifications.enabled)
            XCTAssertTrue(preferences.value.shortcuts.isEmpty)
            XCTAssertEqual(preferences.value.dailyGoalMinutes, 0)
            XCTAssertEqual(preferences.value.weeklyGoalMinutes, 0)

            let shortcut = KeyShortcut(keyCode: 49, modifiers: [.control, .command], keyLabel: "Space")
            preferences.update {
                $0.dailyGoalMinutes = 150
                $0.weeklyGoalMinutes = 20000
                $0.intervals.focusMinutes = 90
                $0.intervals.shortBreakMinutes = 0
                $0.intervals.sessionsPerCycle = 30
                $0.notifications.enabled = true
                $0.notifications.sound = false
                $0.shortcuts[.toggle] = shortcut
                $0.shortcuts[.analytics] = KeyShortcut(
                    keyCode: 49, modifiers: [.control, .command], keyLabel: "␣"
                )
            }
            let restored = PreferencesStore(defaults: defaults)
            XCTAssertEqual(restored.value.dailyGoalMinutes, 150)
            XCTAssertEqual(restored.value.weeklyGoalMinutes, 10080)
            XCTAssertEqual(restored.value.intervals.focusMinutes, 90)
            XCTAssertEqual(restored.value.intervals.shortBreakMinutes, 1)
            XCTAssertEqual(restored.value.intervals.sessionsPerCycle, 20)
            XCTAssertTrue(restored.value.notifications.enabled)
            XCTAssertFalse(restored.value.notifications.sound)
            XCTAssertEqual(restored.value.shortcuts[.toggle], shortcut)
            XCTAssertNil(restored.value.shortcuts[.analytics])
        }
    }

    func testThemeMigrationAndPersistence() async throws {
        try await MainActor.run {
            let suite = "luma-theme-test-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            // Legacy preferences predate both appearance fields.
            let original = FocusPreferences()
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
            object.removeValue(forKey: "theme")
            object.removeValue(forKey: "appearance")
            object.removeValue(forKey: "dailyGoalMinutes")
            object.removeValue(forKey: "weeklyGoalMinutes")
            object["intervals"] = ["focusMinutes": 50, "shortBreakMinutes": 5, "longBreakMinutes": 15, "sessionsPerCycle": 4]
            defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: "focus.preferences.v1")
            let preferences = PreferencesStore(defaults: defaults)
            XCTAssertEqual(preferences.value.theme, .solar)
            XCTAssertEqual(preferences.value.appearance, .system)
            XCTAssertEqual(preferences.value.dailyGoalMinutes, 0)
            XCTAssertEqual(preferences.value.weeklyGoalMinutes, 0)
            XCTAssertEqual(preferences.value.intervals.focusMinutes, 50)
            for theme in LumaTheme.allCases {
                preferences.update { $0.theme = theme; $0.appearance = .dark }
                let restored = PreferencesStore(defaults: defaults)
                XCTAssertEqual(restored.value.theme, theme)
                XCTAssertEqual(restored.value.appearance, .dark)
                XCTAssertEqual(restored.value.intervals.focusMinutes, 50)
            }
        }
    }

    func testReadyConfigurationChangesImmediatelyAndSurvivesReopening() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            let timer = try TimerController(store: store, defaults: nil, now: { 0 })
            let config = TimerConfiguration(focusDuration: 75 * 60, shortBreakDuration: 8 * 60, longBreakDuration: 20 * 60, focusSessionsPerCycle: 6)
            timer.updateConfiguration(config)
            XCTAssertEqual(timer.snapshot.timeText, "75:00")
            XCTAssertEqual(timer.presentation.focusSessionsPerCycle, 6)
            XCTAssertEqual(try store.loadTimerState()?.checkpoint.configuration, config)

            let restored = try TimerController(store: store, defaults: nil, configuration: config, now: { 10 })
            XCTAssertEqual(restored.snapshot.timeText, "75:00")
            restored.selectPhase(.shortBreak)
            XCTAssertEqual(restored.snapshot.timeText, "08:00")
        }
    }

    func testConfigurationChangeDuringFocusPreservesSessionAndUsesNewBreakLength() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let previous = TimerConfiguration(focusDuration: 60, shortBreakDuration: 30, longBreakDuration: 90, focusSessionsPerCycle: 3)
            let next = TimerConfiguration(focusDuration: 120, shortBreakDuration: 10, longBreakDuration: 40, focusSessionsPerCycle: 1)
            let timer = try TimerController(store: store, defaults: nil, configuration: previous, now: { now })
            var finished: [TimerPhase] = []
            timer.observeIntervalCompletion { finished.append($0) }

            timer.toggle()
            now = 20
            timer.updateConfiguration(next)
            timer.refresh()
            XCTAssertEqual(timer.snapshot.remainingSeconds, 40)
            XCTAssertEqual(timer.snapshot.durationSeconds, 60)
            XCTAssertEqual(try store.loadTimerState()?.checkpoint.configuration, previous)

            now = 60
            timer.refresh()
            timer.refresh()
            XCTAssertEqual(timer.snapshot.phase, .longBreak)
            XCTAssertEqual(timer.snapshot.durationSeconds, 40)
            XCTAssertEqual(timer.snapshot.focusSessionsPerCycle, 1)
            XCTAssertEqual(finished, [.focus])
            let record = try XCTUnwrap(store.history().first)
            XCTAssertEqual(record.session.plannedDuration, 60)
            XCTAssertEqual(record.session.actualDuration, 60, accuracy: 0.001)

            timer.toggle()
            now = 100
            timer.refresh()
            XCTAssertEqual(timer.snapshot.phase, .focus)
            XCTAssertEqual(timer.snapshot.durationSeconds, 120)
            XCTAssertEqual(finished, [.focus, .longBreak])
            timer.toggle()
            now = 110
            timer.skip()
            XCTAssertEqual(finished, [.focus, .longBreak])
        }
    }

    func testPausedSessionRestoresOriginalConfigurationWithNewPreferences() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let previous = TimerConfiguration(focusDuration: 60, shortBreakDuration: 30)
            let next = TimerConfiguration(focusDuration: 180, shortBreakDuration: 10)
            let timer = try TimerController(store: store, defaults: nil, configuration: previous, now: { now })
            timer.toggle()
            now = 20
            timer.toggle()
            timer.updateConfiguration(next)

            now = 100
            let restored = try TimerController(store: store, defaults: nil, configuration: next, now: { now })
            XCTAssertEqual(restored.snapshot.state, .paused)
            XCTAssertEqual(restored.snapshot.remainingSeconds, 40)
            XCTAssertEqual(restored.snapshot.durationSeconds, 60)
            restored.toggle()
            now = 140
            restored.refresh()
            XCTAssertEqual(restored.snapshot.phase, .shortBreak)
            XCTAssertEqual(restored.snapshot.durationSeconds, 10)
            XCTAssertEqual(try store.history().first?.session.actualDuration, 60)
        }
    }

    func testOldCheckpointWithoutConfigurationPreservesFixedDuration() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            let checkpoint = TimerCheckpoint(
                phase: .focus, state: .paused, remainingDuration: 1200, completedFocusSessions: 0
            )
            let state = StoredTimerState(checkpoint: checkpoint, selectedProjectID: nil, activeSession: nil, activeSegment: nil)
            try store.saveTimer(state)
            let next = TimerConfiguration(focusDuration: 60, shortBreakDuration: 10)
            let timer = try TimerController(store: store, defaults: nil, configuration: next, now: { 0 })
            XCTAssertEqual(timer.snapshot.state, .paused)
            XCTAssertEqual(timer.snapshot.remainingSeconds, 1200)
            XCTAssertEqual(timer.snapshot.durationSeconds, 1500)
            timer.reset()
            XCTAssertEqual(timer.snapshot.durationSeconds, 60)
        }
    }

    func testNotificationPreferencesFilterPhase() {
        var preferences = NotificationPreferences()
        XCTAssertFalse(preferences.includes(.focus))
        preferences.enabled = true
        preferences.breakFinished = false
        XCTAssertTrue(preferences.includes(.focus))
        XCTAssertFalse(preferences.includes(.shortBreak))
        XCTAssertFalse(preferences.includes(.longBreak))
    }

    func testShortcutValidationAndConflictWithoutRegisteringSystemKeys() async {
        await MainActor.run {
            let manager = GlobalHotKeys(canConfigure: false)
            let preferences = PreferencesStore(defaults: nil)
            let shortcut = KeyShortcut(keyCode: 49, modifiers: [.control, .command], keyLabel: "Space")
            XCTAssertEqual(manager.assign(shortcut, to: .toggle, preferences: preferences), .success)
            XCTAssertEqual(manager.assign(shortcut, to: .analytics, preferences: preferences), .duplicate)
            let invalid = KeyShortcut(keyCode: 0, modifiers: [.shift], keyLabel: "A")
            XCTAssertEqual(manager.assign(invalid, to: .skip, preferences: preferences), .invalid)
            XCTAssertEqual(manager.assign(nil, to: .toggle, preferences: preferences), .success)
            XCTAssertTrue(preferences.value.shortcuts.isEmpty)
        }
    }
}
