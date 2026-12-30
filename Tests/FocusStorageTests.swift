import Foundation
import SQLite3
import XCTest

final class FocusStorageTests: XCTestCase {
    func testWidgetControlsUseTheSameTimerAndRejectOldSnapshot() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("luma-widget-test-\(UUID())")
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("snapshot.json")
            let store = try SQLiteStore()
            var elapsed = 0.0
            let start = Date()
            let timer = try TimerController(store: store, defaults: nil, now: { elapsed }, date: { start.addingTimeInterval(elapsed) })
            let bridge = WidgetBridge(timer: timer, preferences: PreferencesStore(defaults: nil),
                                      language: LanguageSettings(defaults: nil), snapshotURL: url,
                                      schedulesDayRefresh: false, reloadTimeline: { _ in })
            let ready = try XCTUnwrap(WidgetSnapshotStore.read(from: url))
            XCTAssertEqual(ready.timer.state, .ready)
            bridge.perform(.start, token: ready.controlToken)
            XCTAssertEqual(timer.snapshot.state, .running)
            let running = try XCTUnwrap(WidgetSnapshotStore.read(from: url))
            XCTAssertNotEqual(running.controlToken, ready.controlToken)
            bridge.perform(.pause, token: ready.controlToken)
            XCTAssertEqual(timer.snapshot.state, .running)
            elapsed = 40
            // Use the freshly published deadline because the fake monotonic clock
            // advanced independently of the real wall clock used by the widget.
            bridge.publish(force: true)
            let updated = try XCTUnwrap(WidgetSnapshotStore.read(from: url))
            bridge.perform(.pause, token: updated.controlToken)
            let paused = try XCTUnwrap(WidgetSnapshotStore.read(from: url))
            XCTAssertEqual(timer.snapshot.state, .paused)
            XCTAssertEqual(paused.timer.state, .paused)
            XCTAssertEqual(paused.timer.remaining, 1460)
            bridge.perform(.skip, token: paused.controlToken)
            XCTAssertEqual(timer.snapshot.state, .ready)
            XCTAssertEqual(timer.snapshot.phase, .shortBreak)
            XCTAssertEqual(try store.history().first?.session.actualDuration, 40)
        }
    }

    func testHistoryExportCanReadAllMatchingSessionsBeyondPageLimit() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { 0 }, date: { now })
            XCTAssertTrue(timer.createProject(name: "Project", color: .blue))
            let project = try XCTUnwrap(timer.selectedProjectID)
            XCTAssertTrue(timer.createTask(projectID: project, name: "Task"))
            let task = try XCTUnwrap(timer.selectedTaskID)
            for index in 0..<105 {
                try timer.createHistorySession(HistorySessionInput(projectID: project,
                    startedAt: now.addingTimeInterval(-Double(120 + index * 120)), duration: 60, taskID: task))
            }
            try timer.createHistorySession(HistorySessionInput(projectID: nil, startedAt: now.addingTimeInterval(-60), duration: 30))
            XCTAssertEqual(try store.history().count, 100)
            XCTAssertEqual(try store.history(limit: nil).count, 106)
            XCTAssertEqual(try store.history(limit: nil, filter: .task(task)).count, 105)
            XCTAssertEqual(try store.history(limit: 100, filter: .project(project)).count, 100)
            XCTAssertEqual(try store.history(limit: nil, filter: .unassigned).count, 1)
        }
    }

    func testProjectTasksTrackPomodoroAndFlowAndPreserveSelection() async throws {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("luma-tasks-\(UUID()).sqlite3")
            defer { try? FileManager.default.removeItem(at: url) }
            let store = try SQLiteStore(path: url.path)
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now },
                                            date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Development", color: .purple))
            let project = try XCTUnwrap(timer.selectedProjectID)
            XCTAssertFalse(timer.createTask(projectID: project, name: "   "))
            XCTAssertFalse(timer.createTask(projectID: UUID(), name: "Invalid project"))
            XCTAssertTrue(timer.createTask(projectID: project, name: "First"))
            let first = try XCTUnwrap(timer.selectedTaskID)
            XCTAssertTrue(timer.createTask(projectID: project, name: "Second"))
            let second = try XCTUnwrap(timer.selectedTaskID)
            XCTAssertEqual(timer.tasks(for: project).count, 2)
            timer.selectTask(first)
            timer.toggle()
            now = 40
            timer.toggle()
            timer.selectTask(second)
            timer.setTaskCompleted(first, completed: true)
            XCTAssertEqual(timer.selectedTaskID, first)
            XCTAssertFalse(try XCTUnwrap(timer.selectedTask).isCompleted)
            XCTAssertFalse(timer.canCompleteTask(first))

            let restored = try TimerController(store: store, defaults: nil, now: { now },
                                               date: { start.addingTimeInterval(now) })
            XCTAssertEqual(restored.selectedTaskID, first)
            XCTAssertEqual(restored.snapshot.state, .paused)
            now = 100
            restored.toggle()
            now = 120
            restored.skip()
            let firstRecord = try XCTUnwrap(store.history().first)
            XCTAssertEqual(firstRecord.session.taskID, first)
            XCTAssertEqual(firstRecord.taskName, "First")
            XCTAssertEqual(firstRecord.session.actualDuration, 60)
            restored.setTaskCompleted(first, completed: true)
            XCTAssertNil(restored.selectedTaskID)
            XCTAssertTrue(try XCTUnwrap(restored.tasks.first { $0.id == first }).isCompleted)
            restored.selectTask(first)
            XCTAssertNil(restored.selectedTaskID)
            restored.setTaskCompleted(first, completed: false)
            restored.selectTask(second)
            restored.selectMode(.flow)
            restored.toggle()
            now = 150
            restored.finishFlow()
            let records = try store.history()
            XCTAssertEqual(records.count, 2)
            XCTAssertTrue(records[0].session.isFlow)
            XCTAssertEqual(records[0].session.taskID, second)
            XCTAssertEqual(records[0].session.actualDuration, 30)
            XCTAssertTrue(restored.editTask(first, name: "Renamed"))
            XCTAssertEqual(try store.history().first { $0.id == firstRecord.id }?.taskName, "Renamed")

            let reopened = try SQLiteStore(path: url.path)
            let fresh = try TimerController(store: reopened, defaults: nil, now: { now },
                                            date: { start.addingTimeInterval(now) })
            XCTAssertEqual(fresh.selectedTaskID, second)
            XCTAssertEqual(fresh.tasks(for: project).count, 2)
            XCTAssertTrue(fresh.createProject(name: "Other", color: .blue))
            XCTAssertNil(fresh.selectedTaskID)
            fresh.selectTask(second)
            XCTAssertNil(fresh.selectedTaskID)
            fresh.selectProject(project)
            fresh.selectTask(second)
            fresh.setArchived(project, archived: true)
            XCTAssertNil(fresh.selectedProjectID)
            XCTAssertNil(fresh.selectedTaskID)
            XCTAssertEqual(try reopened.history().count, 2)
        }
    }

    func testHistoryTaskAssignmentRejectsOtherProjectsAndUpdatesAnalytics() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let start = now.addingTimeInterval(-3600)
            let timer = try TimerController(store: store, defaults: nil, now: { 0 }, date: { now })
            XCTAssertTrue(timer.createProject(name: "A", color: .blue))
            let project = try XCTUnwrap(timer.selectedProjectID)
            XCTAssertTrue(timer.createTask(projectID: project, name: "Task A"))
            let task = try XCTUnwrap(timer.selectedTaskID)
            XCTAssertTrue(timer.createProject(name: "B", color: .pink))
            let other = try XCTUnwrap(timer.selectedProjectID)
            XCTAssertThrowsError(try timer.createHistorySession(HistorySessionInput(
                projectID: other, startedAt: start, duration: 60, taskID: task
            )))
            XCTAssertTrue(try store.history().isEmpty)
            try timer.createHistorySession(HistorySessionInput(
                projectID: project, startedAt: start, duration: 60, taskID: task
            ))
            let record = try XCTUnwrap(store.history().first)
            XCTAssertThrowsError(try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: other, startedAt: start, duration: 60, taskID: task
            )))
            XCTAssertEqual(try store.history(), [record])
            let range = DateInterval(start: start, duration: 3600)
            let segment = try XCTUnwrap(store.analyticsSegments(in: range).first)
            XCTAssertEqual(segment.taskID, task)
            XCTAssertEqual(segment.taskName, "Task A")
            XCTAssertEqual(segment.actualDuration, 60)
            timer.setTaskCompleted(task, completed: true)
            XCTAssertEqual(try store.history().first?.session.taskID, task)
            try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: other, startedAt: start, duration: 120
            ))
            XCTAssertNil(try store.history().first?.session.taskID)
            XCTAssertNil(try store.analyticsSegments(in: range).first?.taskID)
            XCTAssertEqual(try store.analyticsSegments(in: range).first?.actualDuration, 120)
        }
    }

    func testFlowSessionRecordsElapsedTimeAndPreservesModeInHistory() async throws {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("luma-flow-\(UUID()).sqlite3")
            defer { try? FileManager.default.removeItem(at: url) }
            let store = try SQLiteStore(path: url.path)
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now },
                                            date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Flow project", color: .teal))
            let project = try XCTUnwrap(timer.selectedProjectID)
            var notifications: [TimerPhase] = []
            timer.observeIntervalCompletion { notifications.append($0) }
            timer.selectMode(.flow)
            timer.toggle()
            XCTAssertFalse(timer.canSelectProject)
            let presentation = timer.presentation
            now = 1900
            timer.refresh()
            XCTAssertEqual(timer.snapshot.timeText, "31:40")
            XCTAssertEqual(timer.presentation, presentation)
            XCTAssertEqual(try store.loadTimerState()?.checkpoint.flowElapsedDuration, 0)
            XCTAssertEqual(timer.analyticsRevision, 0)
            timer.toggle()
            XCTAssertEqual(timer.snapshot.state, .paused)
            XCTAssertEqual(try store.loadTimerState()?.checkpoint.flowElapsedDuration, 1900)
            XCTAssertEqual(timer.analyticsRevision, 1)
            XCTAssertTrue(try store.history().isEmpty)
            timer.selectMode(.pomodoro)
            XCTAssertEqual(timer.snapshot.mode, .flow)
            now = 5000
            timer.toggle()
            now = 5100
            timer.skip() // The existing next-interval shortcut finishes Flow.
            XCTAssertEqual(timer.snapshot.mode, .flow)
            XCTAssertEqual(timer.snapshot.state, .ready)
            XCTAssertEqual(timer.snapshot.timeText, "00:00")
            XCTAssertEqual(timer.snapshot.completedFocusSessions, 0)
            XCTAssertTrue(notifications.isEmpty)
            XCTAssertTrue(timer.canSelectProject)

            let saved = try XCTUnwrap(store.history().first)
            XCTAssertTrue(saved.session.isFlow)
            XCTAssertNil(saved.session.plannedDuration)
            XCTAssertEqual(saved.session.projectID, project)
            XCTAssertEqual(saved.session.status, .completed)
            XCTAssertEqual(saved.session.actualDuration, 2000)
            XCTAssertEqual(try store.segments(for: saved.id).map(\.actualDuration), [1900, 100])
            let analytics = try store.analyticsSegments(in: DateInterval(start: start, duration: 6000))
            XCTAssertEqual(analytics.reduce(0) { $0 + $1.actualDuration }, 2000)
            XCTAssertEqual(timer.analyticsRevision, 2)
            XCTAssertEqual(timer.historyRevision, 1)
            timer.finishFlow()
            XCTAssertEqual(try store.history().count, 1)

            let reopened = try SQLiteStore(path: url.path)
            let restored = try TimerController(store: reopened, defaults: nil, now: { now },
                                               date: { start.addingTimeInterval(now) })
            XCTAssertEqual(restored.snapshot.mode, .flow)
            XCTAssertEqual(try reopened.history().first, saved)
            try restored.editHistorySession(saved.id, input: HistorySessionInput(
                projectID: nil, startedAt: start, duration: 1800
            ))
            XCTAssertTrue(try XCTUnwrap(reopened.history().first).session.isFlow)
            XCTAssertNil(try reopened.history().first?.session.plannedDuration)
        }
    }

    func testInterruptedFlowRecoversOnlyConfirmedTimeAndResumesFromPause() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now },
                                            date: { start.addingTimeInterval(now) })
            timer.selectMode(.flow)
            timer.toggle()
            now = 80
            timer.pauseForSystemSleep()
            XCTAssertEqual(timer.snapshot.timeText, "01:20")
            now = 500
            timer.toggle()
            now = 1000
            let restored = try TimerController(store: store, defaults: nil, now: { now },
                                               date: { start.addingTimeInterval(now) })
            XCTAssertEqual(restored.snapshot.mode, .flow)
            XCTAssertEqual(restored.snapshot.state, .paused)
            XCTAssertEqual(restored.snapshot.timeText, "01:20")
            XCTAssertEqual(try store.loadTimerState()?.activeSession?.actualDuration, 80)
            restored.toggle()
            now = 1020
            restored.finishFlow()
            let record = try XCTUnwrap(store.history().first)
            XCTAssertTrue(record.session.isFlow)
            XCTAssertEqual(record.session.actualDuration, 100)
            XCTAssertEqual(try store.segments(for: record.id).map(\.actualDuration), [80, 20])
        }
    }

    func testCompletedFocusSessionIsSavedExactlyOnce() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Development", color: .purple))
            let projectID = try XCTUnwrap(timer.selectedProjectID)
            timer.toggle()
            now = 10
            timer.refresh()
            XCTAssertEqual(timer.snapshot.remainingSeconds, 1490)
            XCTAssertEqual(try store.loadTimerState()?.checkpoint.remainingDuration, 1500)
            XCTAssertEqual(try store.loadTimerState()?.activeSession?.actualDuration, 0)
            now = 1503
            timer.refresh()
            timer.refresh()

            let history = try store.history()
            XCTAssertEqual(history.count, 1)
            let session = try XCTUnwrap(history.first?.session)
            XCTAssertEqual(session.projectID, projectID)
            XCTAssertEqual(session.status, .completed)
            XCTAssertEqual(session.actualDuration, 1500, accuracy: 0.001)
            XCTAssertEqual(session.endedAt, start.addingTimeInterval(1500))
            XCTAssertEqual(try store.segments(for: session.id).count, 1)
            XCTAssertEqual(timer.snapshot.phase, .shortBreak)
            XCTAssertEqual(timer.snapshot.completedFocusSessions, 1)
            XCTAssertNil(try store.loadTimerState()?.activeSession)
        }
    }

    func testPausesAndBreaksExcludedFromHistoryAndProjectLocked() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Study", color: .blue))
            let projectID = try XCTUnwrap(timer.selectedProjectID)
            timer.toggle()

            XCTAssertTrue(timer.createProject(name: "Work", color: .teal))
            let otherID = try XCTUnwrap(timer.activeProjects.first { $0.id != projectID }?.id)
            XCTAssertFalse(timer.canSelectProject)
            timer.selectProject(otherID)
            XCTAssertEqual(timer.selectedProjectID, projectID)

            now = 60
            timer.toggle()
            XCTAssertEqual(timer.snapshot.state, .paused)
            XCTAssertTrue(try store.history().isEmpty)
            now = 500
            timer.toggle()
            now = 530
            timer.skip()

            let record = try XCTUnwrap(store.history().first)
            XCTAssertEqual(record.session.actualDuration, 90, accuracy: 0.001)
            XCTAssertEqual(record.session.status, .endedEarly)
            XCTAssertEqual(record.session.projectID, projectID)
            XCTAssertEqual(record.session.endedAt, start.addingTimeInterval(530))
            let segments = try store.segments(for: record.id)
            XCTAssertEqual(segments.map(\.actualDuration), [60, 30])
            XCTAssertEqual(segments[1].startedAt, start.addingTimeInterval(500))
            XCTAssertEqual(timer.snapshot.completedFocusSessions, 0)
            XCTAssertTrue(timer.canSelectProject)
            timer.selectProject(otherID)
            timer.toggle()
            now = 900
            timer.refresh()
            XCTAssertEqual(try store.history().count, 1)
        }
    }

    func testResetSavesUnassignedFocusTime() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let timer = try TimerController(store: store, defaults: nil, now: { now })
            timer.toggle()
            now = 42.5
            timer.reset()

            let record = try XCTUnwrap(store.history().first)
            XCTAssertNil(record.session.projectID)
            XCTAssertNil(record.projectName)
            XCTAssertEqual(record.session.status, .endedEarly)
            XCTAssertEqual(record.session.actualDuration, 42.5, accuracy: 0.001)
            XCTAssertEqual(timer.snapshot.state, .ready)
            XCTAssertEqual(timer.snapshot.timeText, "25:00")
        }
    }

    func testInterruptedRunningSessionRecoversPausedWithoutInventingTime() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            timer.toggle()
            now = 100
            timer.toggle()
            now = 500
            timer.toggle()
            now = 1000

            let restored = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            XCTAssertEqual(restored.snapshot.state, .paused)
            XCTAssertEqual(restored.snapshot.remainingSeconds, 1400)
            XCTAssertEqual(try store.loadTimerState()?.activeSession?.actualDuration, 100)
            XCTAssertNil(try store.loadTimerState()?.activeSegment)

            restored.toggle()
            now = 1030
            restored.skip()
            let record = try XCTUnwrap(store.history().first)
            XCTAssertEqual(record.session.actualDuration, 130, accuracy: 0.001)
            XCTAssertEqual(try store.segments(for: record.id).map(\.actualDuration), [100, 30])
        }
    }

    func testProjectArchiveAndRenamePreserveHistoricalLinkAfterReopen() async throws {
        try await MainActor.run {
            let path = FileManager.default.temporaryDirectory
                .appendingPathComponent("focus-test-\(UUID().uuidString).sqlite3")
            defer { try? FileManager.default.removeItem(at: path) }
            let store = try SQLiteStore(path: path.path)
            var now = 0.0
            let timer = try TimerController(store: store, defaults: nil, now: { now })
            XCTAssertTrue(timer.createProject(name: "Old name", color: .purple))
            let id = try XCTUnwrap(timer.selectedProjectID)
            timer.toggle()
            XCTAssertFalse(timer.canArchive(id))
            timer.setArchived(id, archived: true)
            XCTAssertFalse(try XCTUnwrap(timer.selectedProject).isArchived)
            now = 120
            timer.skip()

            XCTAssertTrue(timer.editProject(id, name: "New name", color: .pink))
            timer.setArchived(id, archived: true)
            XCTAssertNil(timer.selectedProjectID)
            XCTAssertTrue(timer.activeProjects.isEmpty)

            let reopened = try SQLiteStore(path: path.path)
            let history = try reopened.history()
            XCTAssertEqual(history.first?.projectName, "New name")
            XCTAssertEqual(history.first?.projectColor, .pink)
            XCTAssertEqual(history.first?.session.projectID, id)
            XCTAssertTrue(try XCTUnwrap(reopened.projects().first).isArchived)
            XCTAssertNil(try reopened.loadTimerState()?.selectedProjectID)

            let restored = try TimerController(store: reopened, defaults: nil, now: { now })
            restored.setArchived(id, archived: false)
            XCTAssertEqual(restored.activeProjects.first?.id, id)
        }
    }

    func testHistoryEditsPreservePausesAndUpdateAnalyticsWithoutChangingActiveTimer() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now },
                                            date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Original", color: .purple))
            timer.toggle()
            now = 60
            timer.toggle()
            now = 300
            timer.toggle()
            now = 330
            timer.skip()
            let record = try XCTUnwrap(store.history().first)
            let originalSegments = try store.segments(for: record.id)
            XCTAssertEqual(originalSegments.map(\.actualDuration), [60, 30])
            XCTAssertTrue(timer.createProject(name: "Corrected", color: .teal))
            let correctedProject = try XCTUnwrap(timer.selectedProjectID)
            timer.selectPhase(.focus)
            timer.toggle()
            let activeState = try store.loadTimerState()
            let timerSnapshot = timer.snapshot
            let historyRevision = timer.historyRevision
            let analyticsRevision = timer.analyticsRevision

            try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: correctedProject, startedAt: start, duration: 90
            ))
            XCTAssertEqual(try store.segments(for: record.id), originalSegments)
            XCTAssertEqual(try store.history().first?.session.projectID, correctedProject)
            XCTAssertEqual(timer.historyRevision, historyRevision + 1)
            XCTAssertEqual(timer.analyticsRevision, analyticsRevision + 1)

            let movedStart = start.addingTimeInterval(-86_400)
            try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: nil, startedAt: movedStart, duration: 90
            ))
            let movedSegments = try store.segments(for: record.id)
            XCTAssertEqual(movedSegments.map(\.id), originalSegments.map(\.id))
            XCTAssertEqual(movedSegments.map(\.actualDuration), [60, 30])
            XCTAssertEqual(movedSegments[1].startedAt, movedStart.addingTimeInterval(300))
            XCTAssertEqual(try store.history().first?.session.endedAt, movedStart.addingTimeInterval(330))
            XCTAssertTrue(try store.analyticsSegments(in: DateInterval(start: start, duration: 3600)).isEmpty)

            try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: correctedProject, startedAt: movedStart, duration: 120
            ))
            let edited = try XCTUnwrap(store.history().first?.session)
            XCTAssertEqual(edited.actualDuration, 120)
            XCTAssertEqual(edited.status, .endedEarly)
            XCTAssertEqual(edited.endedAt, movedStart.addingTimeInterval(120))
            let range = DateInterval(start: movedStart, duration: 3600)
            let analytics = try store.analyticsSegments(in: range)
            XCTAssertEqual(analytics.count, 1)
            XCTAssertEqual(analytics.first?.actualDuration, 120)
            XCTAssertEqual(analytics.first?.projectID, correctedProject)

            try timer.deleteHistorySession(record.id)
            XCTAssertTrue(try store.history().isEmpty)
            XCTAssertTrue(try store.segments(for: record.id).isEmpty)
            XCTAssertTrue(try store.analyticsSegments(in: range).isEmpty)
            XCTAssertEqual(try store.loadTimerState(), activeState)
            XCTAssertEqual(timer.snapshot, timerSnapshot)
            XCTAssertEqual(timer.historyRevision, historyRevision + 4)
            XCTAssertEqual(timer.analyticsRevision, analyticsRevision + 4)
        }
    }

    func testManualHistorySessionPersistsAndInvalidChangesRollBack() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { 0 }, date: { now })
            let start = now.addingTimeInterval(-3600)
            let input = HistorySessionInput(projectID: nil, startedAt: start, duration: 1500)
            try timer.createHistorySession(input)
            let record = try XCTUnwrap(store.history().first)
            XCTAssertEqual(record.session.status, .completed)
            XCTAssertEqual(record.session.plannedDuration, 1500)
            XCTAssertEqual(record.session.actualDuration, 1500)
            XCTAssertEqual(record.session.endedAt, start.addingTimeInterval(1500))
            let segments = try store.segments(for: record.id)
            XCTAssertEqual(segments.count, 1)
            XCTAssertEqual(segments.first?.actualDuration, 1500)
            let revision = timer.historyRevision
            XCTAssertThrowsError(try timer.createHistorySession(HistorySessionInput(
                projectID: nil, startedAt: now, duration: 1
            )))
            XCTAssertThrowsError(try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: nil, startedAt: start, duration: 0
            )))
            XCTAssertThrowsError(try timer.editHistorySession(record.id, input: HistorySessionInput(
                projectID: UUID(), startedAt: start, duration: 60
            )))
            XCTAssertEqual(try store.history(), [record])
            XCTAssertEqual(try store.segments(for: record.id), segments)
            XCTAssertEqual(timer.historyRevision, revision)
            timer.toggle()
            let active = try XCTUnwrap(store.loadTimerState()?.activeSession)
            XCTAssertThrowsError(try timer.editHistorySession(active.id, input: input))
            XCTAssertThrowsError(try timer.deleteHistorySession(active.id))
            XCTAssertEqual(try store.loadTimerState()?.activeSession, active)
            XCTAssertEqual(try store.history(), [record])
        }
    }

    func testSQLiteTransactionRollsBackInvalidSessionAndRetriesAreIdempotent() throws {
        let store = try SQLiteStore()
        let engine = TimerEngine()
        let state = StoredTimerState(
            checkpoint: engine.checkpoint(at: 0), selectedProjectID: nil,
            activeSession: nil, activeSegment: nil
        )
        try store.saveTimer(state)
        let date = Date()
        let invalid = FocusSession(
            id: UUID(), projectID: UUID(), startedAt: date, plannedDuration: 100,
            actualDuration: 10, endedAt: date, status: .endedEarly
        )
        XCTAssertThrowsError(try store.saveTimer(state, session: invalid))
        XCTAssertEqual(try store.loadTimerState(), state)
        XCTAssertTrue(try store.history().isEmpty)

        let valid = FocusSession(
            id: UUID(), projectID: nil, startedAt: date, plannedDuration: 100,
            actualDuration: 10, endedAt: date.addingTimeInterval(10), status: .endedEarly
        )
        let segment = FocusSegment(
            id: UUID(), sessionID: valid.id, startedAt: date,
            endedAt: date.addingTimeInterval(10), actualDuration: 10
        )
        try store.saveTimer(state, session: valid, segment: segment)
        try store.saveTimer(state, session: valid, segment: segment)
        XCTAssertEqual(try store.history().count, 1)
        let saved = try store.segments(for: valid.id)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.id, segment.id)
        XCTAssertEqual(saved.first?.actualDuration, segment.actualDuration)
        XCTAssertEqual(try XCTUnwrap(saved.first).startedAt.timeIntervalSince1970,
                       segment.startedAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func testLegacyCheckpointMigratesWithoutRecordingOldElapsedTime() async throws {
        try await MainActor.run {
            let suite = "focus-test-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let checkpoint = TimerCheckpoint(
                phase: .focus, state: .paused, remainingDuration: 1400,
                completedFocusSessions: 0
            )
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: "timer.checkpoint.v1")

            let store = try SQLiteStore()
            var now = 0.0
            let timer = try TimerController(store: store, defaults: defaults, now: { now })
            XCTAssertEqual(timer.snapshot.remainingSeconds, 1400)
            XCTAssertTrue(timer.createProject(name: "New project", color: .teal))
            timer.toggle()
            now = 10
            timer.skip()
            let record = try XCTUnwrap(store.history().first)
            XCTAssertEqual(record.session.actualDuration, 10, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(record.session.plannedDuration), 1400, accuracy: 0.001)
            XCTAssertEqual(record.projectName, "New project")
        }
    }

    func testFailedCheckpointPausesAndRetryDoesNotDuplicateSession() async throws {
        try await MainActor.run {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("focus-lock-test-\(UUID().uuidString).sqlite3")
            defer { try? FileManager.default.removeItem(at: url) }
            let store = try SQLiteStore(path: url.path)
            var now = 0.0
            let timer = try TimerController(store: store, defaults: nil, now: { now })
            timer.toggle()
            var blocker: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &blocker), SQLITE_OK)
            defer { sqlite3_close(blocker) }
            XCTAssertEqual(sqlite3_exec(blocker, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)

            now = 25
            timer.skip()
            XCTAssertTrue(timer.hasPendingSave)
            XCTAssertEqual(timer.snapshot.phase, .shortBreak)
            XCTAssertEqual(timer.snapshot.state, .ready)
            XCTAssertEqual(sqlite3_exec(blocker, "COMMIT", nil, nil, nil), SQLITE_OK)

            timer.retrySave()
            timer.retrySave()
            XCTAssertFalse(timer.hasPendingSave)
            let records = try store.history()
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.session.actualDuration, 25)
            XCTAssertEqual(try store.segments(for: XCTUnwrap(records.first).id).count, 1)
        }
    }

}
