import Foundation
import SQLite3
import XCTest

final class AnalyticsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func segment(
        session: UUID = UUID(), project: UUID? = nil, start: Date, duration: TimeInterval
    ) -> AnalyticsSegment {
        AnalyticsSegment(
            sessionID: session, projectID: project, projectName: project == nil ? nil : "Project",
            projectColor: project == nil ? nil : .purple,
            startedAt: start, endedAt: start.addingTimeInterval(duration), actualDuration: duration
        )
    }

    func testAnalyticsExportClipsAndGroupsByTaskAndBucket() throws {
        let now = date(2027, 1, 5, 12)
        let project = UUID(), task = UUID(), session = UUID()
        var crossing = segment(session: session, project: project, start: date(2027, 1, 4, 23, 50), duration: 1200)
        crossing.taskID = task
        crossing.taskName = "Task, \"quoted\""
        var later = segment(session: session, project: project, start: date(2027, 1, 5, 0, 20), duration: 600)
        later.taskID = task
        later.taskName = crossing.taskName
        let other = segment(project: project, start: date(2027, 1, 5, 0, 40), duration: 600)
        let entries = [crossing, later, other]
        let filter = AnalyticsFilter.task(task)
        let report = AnalyticsService.report(segments: entries, period: .day, anchor: now,
                                             filter: filter, calendar: calendar, now: now)
        let export = AnalyticsExport(report: report, segments: entries, filter: filter)
        XCTAssertEqual(report.totalDuration, 1200)
        XCTAssertEqual(export.breakdown.count, 1)
        XCTAssertEqual(export.breakdown[0].duration, 1200)
        XCTAssertEqual(export.breakdown[0].sessions.count, 1)
        XCTAssertEqual(export.buckets[0][0].duration, 1200)
        let data = ExportService.analyticsCSV(export, calendar: calendar)
        let csv = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(csv.contains("Task, \"\"quoted\"\""))
        XCTAssertTrue(csv.contains("2027-01-05T00:00:00Z"))
        XCTAssertTrue(csv.contains("1200.000000"))
    }

    func testHistoryCSVPreservesUnicodeAndEscapesSpreadsheetFormulas() throws {
        let start = date(2027, 1, 5, 10)
        let session = FocusSession(id: UUID(), projectID: UUID(), startedAt: start, plannedDuration: nil,
                                   actualDuration: 42.5, endedAt: start.addingTimeInterval(42.5),
                                   status: .completed, mode: .flow, taskID: UUID())
        let entry = HistoryEntry(session: session, projectName: "=SUM(1,2)", projectColor: .blue,
                                 taskName: "Задача, \"тест\"")
        let data = ExportService.historyCSV([entry], calendar: calendar)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF])
        let csv = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(csv.contains("'=SUM(1,2)"))
        XCTAssertTrue(csv.contains("Задача, \"\"тест\"\""))
        XCTAssertTrue(csv.contains("42.500000"))
        XCTAssertTrue(csv.contains("flow"))
    }

    func testComparisonMatchesElapsedPeriodAndCountsDistinctConfirmedSessions() {
        let now = date(2027, 1, 5, 10)
        let projectID = UUID()
        let sessionID = UUID()
        let entries = [
            segment(session: sessionID, project: projectID, start: date(2026, 12, 28, 9), duration: 1200),
            segment(session: sessionID, project: projectID, start: date(2026, 12, 28, 15), duration: 1800),
            segment(project: projectID, start: date(2026, 12, 29, 9, 50), duration: 1200),
            segment(project: projectID, start: date(2026, 12, 29, 14), duration: 900),
            segment(project: UUID(), start: date(2026, 12, 28, 8), duration: 3600)
        ]
        let previous = AnalyticsService.comparisonInterval(for: .week, anchor: now, calendar: calendar, now: now)
        XCTAssertEqual(previous.start, date(2026, 12, 28))
        XCTAssertEqual(previous.end, date(2026, 12, 29, 10))
        let comparison = AnalyticsService.comparison(segments: entries, period: .week, anchor: now,
                                                      filter: .project(projectID), calendar: calendar, now: now)
        XCTAssertEqual(comparison.totalDuration, 3600)
        XCTAssertEqual(comparison.sessionCount, 2)
        XCTAssertEqual(comparison.averageDuration, 1800)
        let historical = AnalyticsService.comparison(segments: entries, period: .week, anchor: now,
                                                      filter: .project(projectID), calendar: calendar, now: date(2027, 1, 20))
        XCTAssertEqual(historical.totalDuration, 5100)
        XCTAssertEqual(historical.sessionCount, 3)
        XCTAssertEqual(historical.averageDuration, 5100.0 / 7, accuracy: 0.001)
    }

    func testInsightsAggregateLocalHoursWeekdaysModesAndGoals() {
        let now = date(2026, 12, 29, 12)
        let projectID = UUID(), taskID = UUID(), flowSession = UUID()
        var flowPart = segment(session: flowSession, project: projectID, start: date(2026, 12, 28, 9, 50), duration: 1200)
        flowPart.mode = .flow
        flowPart.taskID = taskID
        var flowResume = segment(session: flowSession, project: projectID, start: date(2026, 12, 28, 11), duration: 1800)
        flowResume.mode = .flow
        flowResume.taskID = taskID
        var ended = segment(project: projectID, start: date(2026, 12, 29, 8), duration: 900)
        ended.status = .endedEarly
        let midnight = segment(project: projectID, start: date(2026, 12, 28, 23, 50), duration: 1200)
        var active = segment(project: projectID, start: date(2026, 12, 29, 11), duration: 600)
        active.mode = .flow
        active.status = .active
        let segments = [flowPart, flowResume, ended, midnight, active]
        var totals: [Date: TimeInterval] = [date(2026, 12, 27): 2100]
        for day in 20...23 { totals[date(2026, 12, day)] = 100 }
        for segment in segments {
            AnalyticsService.addDailyActivity(startedAt: segment.startedAt, endedAt: segment.endedAt,
                                              duration: segment.actualDuration, calendar: calendar, totals: &totals)
        }
        let insights = AnalyticsService.insights(segments: segments, period: .week, anchor: now, filter: .all,
                                                  dailyTotals: totals, dailyGoal: 1800, calendar: calendar, now: now)
        XCTAssertEqual(insights.sessionCount, 4)
        XCTAssertEqual(insights.longestSessionDuration, 3000)
        XCTAssertEqual(insights.averageSessionDuration, 1425)
        XCTAssertEqual(insights.hours[9], 600)
        XCTAssertEqual(insights.hours[10], 600)
        XCTAssertEqual(insights.hours[11], 2400)
        XCTAssertEqual(insights.hours[23], 600)
        XCTAssertEqual(insights.hours[0], 600)
        XCTAssertEqual(insights.hours[8], 900)
        XCTAssertEqual(insights.weekdays[1], 3600) // Monday
        XCTAssertEqual(insights.weekdays[2], 2100) // Tuesday
        XCTAssertEqual(insights.modes.first { $0.mode == .flow }?.duration, 3600)
        XCTAssertEqual(insights.modes.first { $0.mode == .flow }?.sessionCount, 2)
        XCTAssertEqual(insights.modes.first { $0.mode == .pomodoro }?.duration, 2100)
        XCTAssertEqual(insights.statuses.first { $0.status == .completed }?.sessionCount, 2)
        XCTAssertEqual(insights.statuses.first { $0.status == .endedEarly }?.sessionCount, 1)
        XCTAssertEqual(insights.statuses.first { $0.status == .active }?.sessionCount, 1)
        XCTAssertEqual(insights.activeStreak, ActivityStreak(current: 3, best: 4))
        XCTAssertEqual(insights.goals?.reachedDays, 2)
        XCTAssertEqual(insights.goals?.elapsedDays, 2)
        XCTAssertEqual(insights.goals?.completionRate, 1)
        XCTAssertEqual(insights.goals?.streak, ActivityStreak(current: 3, best: 3))

        let task = AnalyticsService.insights(segments: segments, period: .week, anchor: now, filter: .task(taskID),
                                              dailyTotals: [date(2026, 12, 28): 3000], dailyGoal: 1800, calendar: calendar, now: now)
        XCTAssertEqual(task.sessionCount, 1)
        XCTAssertEqual(task.averageSessionDuration, 3000)
        XCTAssertEqual(task.activeStreak.current, 1)
        XCTAssertNil(task.goals)
    }

    func testStreakAllowsUnfinishedTodayAndResetsAfterMissedDay() {
        let totals: [Date: TimeInterval] = [date(2026, 12, 27): 120, date(2026, 12, 28): 120]
        let today = date(2026, 12, 29, 10)
        XCTAssertEqual(AnalyticsService.streak(dailyTotals: totals, threshold: 60, calendar: calendar, now: today),
                       ActivityStreak(current: 2, best: 2))
        XCTAssertEqual(AnalyticsService.streak(dailyTotals: totals, threshold: 60, calendar: calendar, now: date(2026, 12, 30)),
                       ActivityStreak(current: 0, best: 2))
    }

    func testConfirmedStatusAndAllTimeDailyTotalsRefreshWhenPausedFlowFinishes() async throws {
        let calendar = calendar
        let start = date(2026, 12, 28, 23, 59)
        let firstDay = date(2026, 12, 28)
        let secondDay = date(2026, 12, 29)
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let timer = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            XCTAssertTrue(timer.createProject(name: "Project", color: .purple))
            let project = try XCTUnwrap(timer.selectedProjectID)
            XCTAssertTrue(timer.createTask(projectID: project, name: "Task"))
            let task = try XCTUnwrap(timer.selectedTaskID)
            timer.selectMode(.flow)
            timer.toggle()
            now = 120
            timer.toggle()
            let interval = DateInterval(start: start, duration: 1000)
            XCTAssertEqual(try store.analyticsSegments(in: interval).first?.status, .active)
            XCTAssertEqual(try store.analyticsSegments(in: interval).first?.mode, .flow)
            let totals = try store.dailyFocusTotals(filter: .task(task), calendar: calendar)
            XCTAssertEqual(totals[firstDay], 60)
            XCTAssertEqual(totals[secondDay], 60)
            XCTAssertTrue(try store.dailyFocusTotals(filter: .unassigned, calendar: calendar).isEmpty)
            XCTAssertEqual(try store.dailyFocusTotals(filter: .project(project), calendar: calendar), totals)
            let revision = timer.analyticsRevision
            timer.finishFlow()
            XCTAssertEqual(timer.analyticsRevision, revision + 1)
            XCTAssertEqual(try store.analyticsSegments(in: interval).first?.status, .completed)
            XCTAssertEqual(try store.dailyFocusTotals(filter: .task(task), calendar: calendar), totals)
        }
    }

    func testCurrentWeekSelectionUsesTodayWhenSwitchingToDay() {
        let now = date(2026, 12, 26, 13)
        var selection = AnalyticsSelection(anchor: date(2026, 12, 21))
        selection.selectPeriod(.day, now: now, calendar: calendar)
        XCTAssertEqual(selection.period, .day)
        XCTAssertEqual(selection.anchor, now)
        let interval = AnalyticsService.interval(for: .day, anchor: selection.anchor, calendar: calendar)
        XCTAssertEqual(interval.start, date(2026, 12, 26))
    }

    func testNavigationReturnsToTodayAndRetainsHistoricalHeatmapSelection() {
        let now = date(2026, 12, 26, 13)
        var selection = AnalyticsSelection(anchor: now)
        selection.navigate(-1, now: now, calendar: calendar)
        XCTAssertEqual(selection.anchor, date(2026, 12, 14))
        selection.navigate(1, now: now, calendar: calendar)
        XCTAssertEqual(selection.anchor, now)
        selection.selectPeriod(.day, now: now, calendar: calendar)
        XCTAssertEqual(selection.anchor, now)

        let historical = date(2026, 12, 9)
        selection.selectDay(historical)
        selection.selectPeriod(.week, now: now, calendar: calendar)
        selection.selectPeriod(.day, now: now, calendar: calendar)
        XCTAssertEqual(selection.anchor, historical)
    }

    func testSplitAtMidnightAndYearBoundary() {
        let start = date(2026, 12, 31, 23, 50)
        let entry = segment(start: start, duration: 1200)
        let first = AnalyticsService.report(
            segments: [entry], period: .day, anchor: start, filter: .all,
            calendar: calendar, now: date(2027, 1, 2)
        )
        let next = AnalyticsService.report(
            segments: [entry], period: .day, anchor: date(2027, 1, 1), filter: .all,
            calendar: calendar, now: date(2027, 1, 2)
        )
        XCTAssertEqual(first.totalDuration, 600, accuracy: 0.001)
        XCTAssertEqual(next.totalDuration, 600, accuracy: 0.001)
        XCTAssertEqual(first.buckets.last?.durations["unassigned"], 600)
        XCTAssertEqual(next.buckets.first?.durations["unassigned"], 600)
        XCTAssertEqual(first.heatmap.days.last?.duration, 600)
        XCTAssertEqual(next.heatmap.days.first?.duration, 600)

        let week = AnalyticsService.report(
            segments: [entry], period: .week, anchor: date(2027, 1, 1), filter: .all,
            calendar: calendar, now: date(2027, 1, 2)
        )
        XCTAssertEqual(week.totalDuration, 1200, accuracy: 0.001)
        XCTAssertEqual(week.sessionCount, 1)
        let source = AnalyticsService.sourceInterval(for: .week, anchor: date(2027, 1, 1), calendar: calendar)
        XCTAssertEqual(source.start, date(2026, 12, 28))
        XCTAssertEqual(source.end, date(2028, 1, 1))
    }

    func testTaskFilterAndBreakdownUseOnlyTimeInsideSelectedPeriod() {
        let projectID = UUID()
        let first = UUID()
        let second = UUID()
        let anchor = date(2026, 12, 31, 23, 50)
        var crossing = segment(project: projectID, start: anchor, duration: 1200)
        crossing.taskID = first
        crossing.taskName = "First"
        var other = segment(project: projectID, start: date(2026, 12, 31, 10), duration: 300)
        other.taskID = second
        other.taskName = "Second"
        let unassigned = segment(project: projectID, start: date(2026, 12, 31, 11), duration: 120)
        let entries = [crossing, other, unassigned]
        let report = AnalyticsService.report(segments: entries, period: .day, anchor: anchor,
                                             filter: .project(projectID), calendar: calendar, now: anchor)
        XCTAssertEqual(report.totalDuration, 1020)
        XCTAssertEqual(report.tasks.first { $0.taskID == first }?.duration, 600)
        XCTAssertEqual(report.tasks.first { $0.taskID == second }?.duration, 300)
        XCTAssertEqual(report.tasks.first { $0.taskID == nil }?.duration, 120)
        let taskReport = AnalyticsService.report(segments: entries, period: .day, anchor: anchor,
                                                 filter: .task(first), calendar: calendar, now: anchor)
        XCTAssertEqual(taskReport.totalDuration, 600)
        XCTAssertEqual(taskReport.sessionCount, 1)
        XCTAssertEqual(taskReport.heatmap.days.last?.duration, 600)
    }

    func testProjectBreakdownFiltersAndDistinctSessions() {
        let project = UUID()
        let other = UUID()
        let session = UUID()
        let entries = [
            segment(session: session, project: project, start: date(2026, 5, 18, 9), duration: 600),
            segment(session: session, project: project, start: date(2026, 5, 18, 11), duration: 900),
            segment(project: other, start: date(2026, 5, 19, 10), duration: 1200),
            segment(start: date(2026, 5, 20, 10), duration: 300)
        ]
        let now = date(2026, 5, 20, 13)
        let report = AnalyticsService.report(
            segments: entries, period: .week, anchor: now, filter: .all, calendar: calendar, now: now
        )
        XCTAssertEqual(report.totalDuration, 3000, accuracy: 0.001)
        XCTAssertEqual(report.sessionCount, 3)
        XCTAssertEqual(report.projects.map(\.duration), [1500, 1200, 300])
        XCTAssertEqual(report.averageDuration, 1000, accuracy: 0.001)
        XCTAssertEqual(report.buckets.flatMap { $0.durations.values }.reduce(0, +), 3000)

        let selected = AnalyticsService.report(
            segments: entries, period: .month, anchor: now, filter: .project(project), calendar: calendar, now: now
        )
        XCTAssertEqual(selected.totalDuration, 1500)
        XCTAssertEqual(selected.sessionCount, 1)
        XCTAssertEqual(selected.heatmap.days.reduce(0) { $0 + $1.duration }, 1500)

        let unassigned = AnalyticsService.report(
            segments: entries, period: .year, anchor: now, filter: .unassigned, calendar: calendar, now: now
        )
        XCTAssertEqual(unassigned.totalDuration, 300)
        XCTAssertEqual(unassigned.projects.first?.projectID, nil)
        XCTAssertEqual(unassigned.buckets.count, 12)
    }

    func testDayAverageAndEmptyLeapYearHeatmap() {
        let now = date(2024, 2, 29, 13)
        let report = AnalyticsService.report(
            segments: [], period: .day, anchor: now, filter: .all, calendar: calendar, now: now
        )
        XCTAssertEqual(report.totalDuration, 0)
        XCTAssertEqual(report.averageDuration, 0)
        XCTAssertEqual(report.buckets.count, 24)
        XCTAssertEqual(report.heatmap.days.count, 366)
        XCTAssertTrue((53...54).contains(report.heatmap.columnCount))
        XCTAssertTrue(report.heatmap.days.allSatisfy { (0...6).contains($0.row) })
    }

    func testActualDurationAcrossDaylightSavingTransitions() throws {
        var calendar = self.calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let spring = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 0)))
        let fall = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0)))
        let springReport = AnalyticsService.report(
            segments: [segment(start: spring, duration: 23 * 3600)], period: .day,
            anchor: spring, filter: .all, calendar: calendar, now: spring
        )
        let fallReport = AnalyticsService.report(
            segments: [segment(start: fall, duration: 25 * 3600)], period: .day,
            anchor: fall, filter: .all, calendar: calendar, now: fall
        )
        XCTAssertEqual(springReport.buckets.count, 23)
        XCTAssertEqual(fallReport.buckets.count, 25)
        XCTAssertEqual(springReport.totalDuration, 23 * 3600)
        XCTAssertEqual(fallReport.totalDuration, 25 * 3600)
        XCTAssertEqual(springReport.buckets.flatMap { $0.durations.values }.reduce(0, +), 23 * 3600)
        var daily: [Date: TimeInterval] = [:]
        AnalyticsService.addDailyActivity(startedAt: spring, endedAt: spring.addingTimeInterval(23 * 3600),
                                          duration: 23 * 3600, calendar: calendar, totals: &daily)
        AnalyticsService.addDailyActivity(startedAt: fall, endedAt: fall.addingTimeInterval(25 * 3600),
                                          duration: 25 * 3600, calendar: calendar, totals: &daily)
        XCTAssertEqual(daily[spring], 23 * 3600)
        XCTAssertEqual(daily[fall], 25 * 3600)
        let springInsights = AnalyticsService.insights(segments: [segment(start: spring, duration: 23 * 3600)],
            period: .day, anchor: spring, filter: .all, dailyTotals: daily, dailyGoal: 3600, calendar: calendar, now: spring)
        let fallInsights = AnalyticsService.insights(segments: [segment(start: fall, duration: 25 * 3600)],
            period: .day, anchor: fall, filter: .all, dailyTotals: daily, dailyGoal: 3600, calendar: calendar, now: fall)
        XCTAssertEqual(springInsights.hours[2], 0)
        XCTAssertEqual(springInsights.hours.reduce(0, +), 23 * 3600)
        XCTAssertEqual(fallInsights.hours[1], 7200)
        XCTAssertEqual(fallInsights.hours.reduce(0, +), 25 * 3600)
    }

    func testSQLiteMigrationPreservesRowsAndQueryIncludesOnlyOverlaps() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("focus-analytics-test-\(UUID()).sqlite3")
        defer { try? FileManager.default.removeItem(at: url) }
        let start = date(2026, 5, 18, 9)
        let project = FocusProject(id: UUID(), name: "Archived", color: .blue, createdAt: start, archivedAt: start)
        let state = StoredTimerState(
            checkpoint: TimerEngine().checkpoint(at: 0), selectedProjectID: nil,
            activeSession: nil, activeSegment: nil
        )
        do {
            let store = try SQLiteStore(path: url.path)
            try store.saveProject(project)
            let session = FocusSession(
                id: UUID(), projectID: project.id, startedAt: start, plannedDuration: 1500,
                actualDuration: 600, endedAt: start.addingTimeInterval(600), status: .endedEarly
            )
            let segment = FocusSegment(
                id: UUID(), sessionID: session.id, startedAt: start,
                endedAt: start.addingTimeInterval(600), actualDuration: 600
            )
            try store.saveTimer(state, session: session, segment: segment)
        }

        // Recreate the v1 index layout with genuine data, then reopen through
        // the production migration path.
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &raw), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(raw, "DROP INDEX sessions_task; ALTER TABLE sessions DROP COLUMN task_id; DROP TABLE tasks; ALTER TABLE sessions DROP COLUMN mode; DROP INDEX segments_ended_at; PRAGMA user_version=1", nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        let migrated = try SQLiteStore(path: url.path)
        let result = try migrated.analyticsSegments(in: DateInterval(start: start.addingTimeInterval(300), duration: 400))
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.projectName, "Archived")
        XCTAssertEqual(result.first?.projectColor, .blue)
        XCTAssertEqual(result.first?.actualDuration, 600)
        XCTAssertTrue(try migrated.analyticsSegments(in: DateInterval(start: start.addingTimeInterval(600), duration: 300)).isEmpty)
        XCTAssertEqual(try migrated.history().count, 1)
        XCTAssertEqual(try migrated.loadTimerState(), state)
    }

    func testConfirmedPausedSegmentsAppearWithoutTickWrites() async throws {
        try await MainActor.run {
            let store = try SQLiteStore()
            var now = 0.0
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let timer = try TimerController(store: store, defaults: nil, now: { now }, date: { start.addingTimeInterval(now) })
            let interval = DateInterval(start: start.addingTimeInterval(-1), duration: 3600)
            timer.toggle()
            let presentation = timer.presentation
            now = 90
            timer.refresh()
            XCTAssertEqual(timer.presentation, presentation)
            XCTAssertEqual(timer.analyticsRevision, 0)
            XCTAssertTrue(try timer.analyticsSegments(in: interval).isEmpty)
            timer.toggle()
            XCTAssertEqual(timer.analyticsRevision, 1)
            XCTAssertEqual(try timer.analyticsSegments(in: interval).first?.actualDuration, 90)
            XCTAssertTrue(try timer.history(limit: 100).isEmpty)
            timer.toggle()
            now = 100
            timer.skip()
            XCTAssertEqual(timer.analyticsRevision, 2)
            XCTAssertEqual(try timer.analyticsSegments(in: interval).reduce(0) { $0 + $1.actualDuration }, 100)
        }
    }
}
