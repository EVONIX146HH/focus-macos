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
