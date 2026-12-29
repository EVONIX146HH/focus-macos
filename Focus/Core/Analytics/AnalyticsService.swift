import Foundation

enum AnalyticsPeriod: String, CaseIterable, Hashable, Sendable {
    case day, week, month, year

    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }

    var bucketComponent: Calendar.Component {
        switch self {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        }
    }

    var localizationKey: String { "analytics.period." + rawValue }
}

/// Keep the selected date and period together so a period change reloads one report.
struct AnalyticsSelection: Equatable, Sendable {
    var period: AnalyticsPeriod = .week
    var anchor: Date

    mutating func selectPeriod(_ next: AnalyticsPeriod, now: Date, calendar: Calendar) {
        guard next != period else { return }
        let displayed = AnalyticsService.interval(for: period, anchor: anchor, calendar: calendar)
        // When zooming in from the current period, always focus on today.
        if displayed.start <= now && now < displayed.end { anchor = now }
        period = next
    }

    mutating func navigate(_ direction: Int, now: Date, calendar: Calendar) {
        let displayed = AnalyticsService.interval(for: period, anchor: anchor, calendar: calendar)
        guard let next = calendar.date(byAdding: period.component, value: direction, to: displayed.start) else { return }
        let destination = AnalyticsService.interval(for: period, anchor: next, calendar: calendar)
        anchor = destination.start <= now && now < destination.end ? now : next
    }

    mutating func selectDay(_ date: Date) {
        period = .day
        anchor = date
    }
}

enum AnalyticsFilter: Hashable, Sendable {
    case all
    case unassigned
    case project(UUID)
    case task(UUID)

    func includes(_ projectID: UUID?, taskID: UUID?) -> Bool {
        switch self {
        case .all: true
        case .unassigned: projectID == nil
        case let .project(id): projectID == id
        case let .task(id): taskID == id
        }
    }
}

struct AnalyticsSegment: Equatable, Sendable {
    let sessionID: UUID
    let projectID: UUID?
    let projectName: String?
    let projectColor: ProjectColor?
    let startedAt: Date
    let endedAt: Date
    let actualDuration: TimeInterval
    var taskID: UUID? = nil
    var taskName: String? = nil
}

struct AnalyticsProjectTotal: Identifiable, Equatable, Sendable {
    let projectID: UUID?
    let name: String?
    let color: ProjectColor?
    var duration: TimeInterval

    var id: String { projectID?.uuidString ?? "unassigned" }
}

struct AnalyticsTaskTotal: Identifiable, Equatable, Sendable {
    let taskID: UUID?
    let name: String?
    var duration: TimeInterval

    var id: String { taskID?.uuidString ?? "unassigned" }
}

struct AnalyticsBucket: Identifiable, Equatable, Sendable {
    let interval: DateInterval
    var durations: [String: TimeInterval] = [:]
    var id: Date { interval.start }
}

struct ActivityDay: Identifiable, Equatable, Sendable {
    let date: Date
    let column: Int
    let row: Int
    var duration: TimeInterval
    var id: Date { date }
}

struct ActivityHeatmap: Equatable, Sendable {
    let year: DateInterval
    let columnCount: Int
    let days: [ActivityDay]
}

struct AnalyticsReport: Equatable, Sendable {
    let period: AnalyticsPeriod
    let interval: DateInterval
    let totalDuration: TimeInterval
    let sessionCount: Int
    let averageDuration: TimeInterval
    let buckets: [AnalyticsBucket]
    let projects: [AnalyticsProjectTotal]
    let tasks: [AnalyticsTaskTotal]
    let heatmap: ActivityHeatmap
}

enum AnalyticsService {
    static func interval(
        for period: AnalyticsPeriod, anchor: Date, calendar: Calendar
    ) -> DateInterval {
        calendar.dateInterval(of: period.component, for: anchor)
            ?? DateInterval(start: anchor, duration: 0)
    }

    /// The dashboard and heatmap share one bounded source query, including
    /// adjacent-year dates when a selected week crosses the year boundary.
    static func sourceInterval(
        for period: AnalyticsPeriod, anchor: Date, calendar: Calendar
    ) -> DateInterval {
        let periodInterval = interval(for: period, anchor: anchor, calendar: calendar)
        let year = interval(for: .year, anchor: anchor, calendar: calendar)
        return DateInterval(start: min(periodInterval.start, year.start), end: max(periodInterval.end, year.end))
    }

    static func report(
        segments: [AnalyticsSegment], period: AnalyticsPeriod, anchor: Date,
        filter: AnalyticsFilter, calendar: Calendar, now: Date
    ) -> AnalyticsReport {
        let periodInterval = interval(for: period, anchor: anchor, calendar: calendar)
        let year = interval(for: .year, anchor: anchor, calendar: calendar)
        var buckets = intervals(of: period.bucketComponent, within: periodInterval, calendar: calendar)
            .map { AnalyticsBucket(interval: $0) }
        let days = intervals(of: .day, within: year, calendar: calendar)
        let firstDayOffset = max(0, (calendar.component(.weekday, from: year.start) - calendar.firstWeekday + 7) % 7)
        var heatmapDays = days.enumerated().map { index, day in
            let offset = index + firstDayOffset
            return ActivityDay(date: day.start, column: offset / 7, row: offset % 7, duration: 0)
        }

        let bucketIntervals = buckets.map(\.interval)
        var projects: [String: AnalyticsProjectTotal] = [:]
        var tasks: [String: AnalyticsTaskTotal] = [:]
        var sessions: Set<UUID> = []
        var total: TimeInterval = 0

        for segment in segments where filter.includes(segment.projectID, taskID: segment.taskID) {
            guard segment.actualDuration.isFinite, segment.actualDuration > 0,
                  segment.endedAt > segment.startedAt else { continue }
            let projectKey = segment.projectID?.uuidString ?? "unassigned"
            let periodDuration = contribution(of: segment, to: periodInterval)
            if periodDuration > 0 {
                total += periodDuration
                sessions.insert(segment.sessionID)
                var project = projects[projectKey] ?? AnalyticsProjectTotal(
                    projectID: segment.projectID, name: segment.projectName,
                    color: segment.projectColor, duration: 0
                )
                project.duration += periodDuration
                projects[projectKey] = project
                let taskKey = segment.taskID?.uuidString ?? "unassigned"
                var task = tasks[taskKey] ?? AnalyticsTaskTotal(taskID: segment.taskID, name: segment.taskName, duration: 0)
                task.duration += periodDuration
                tasks[taskKey] = task

                distribute(segment, across: bucketIntervals) { index, contribution in
                    buckets[index].durations[projectKey, default: 0] += contribution
                }
            }

            distribute(segment, across: days) { index, contribution in
                heatmapDays[index].duration += contribution
            }
        }

        let elapsedDays: Int
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            let end = max(periodInterval.start, min(tomorrow, periodInterval.end))
            elapsedDays = max(1, calendar.dateComponents([.day], from: periodInterval.start, to: end).day ?? 1)
        } else {
            elapsedDays = 1
        }
        let divisor = period == .day ? max(1, sessions.count) : elapsedDays

        return AnalyticsReport(
            period: period,
            interval: periodInterval,
            totalDuration: total,
            sessionCount: sessions.count,
            averageDuration: total / Double(divisor),
            buckets: buckets,
            projects: projects.values.sorted {
                if $0.duration == $1.duration { return $0.id < $1.id }
                return $0.duration > $1.duration
            },
            tasks: tasks.values.sorted {
                if $0.duration == $1.duration { return $0.id < $1.id }
                return $0.duration > $1.duration
            },
            heatmap: ActivityHeatmap(
                year: year,
                columnCount: heatmapDays.last.map { $0.column + 1 } ?? 53,
                days: heatmapDays
            )
        )
    }

    private static func intervals(
        of component: Calendar.Component, within range: DateInterval, calendar: Calendar
    ) -> [DateInterval] {
        var result: [DateInterval] = []
        var cursor = range.start
        while cursor < range.end,
              let next = calendar.date(byAdding: component, value: 1, to: cursor),
              next > cursor {
            let end = min(range.end, next)
            result.append(DateInterval(start: cursor, end: end))
            cursor = end
        }
        return result
    }

    private static func contribution(of segment: AnalyticsSegment, to range: DateInterval) -> TimeInterval {
        let overlap = min(segment.endedAt, range.end).timeIntervalSince(max(segment.startedAt, range.start))
        guard overlap > 0 else { return 0 }
        // Persisted segment timestamps define its period; actual duration
        // remains monotonic even if wall-clock precision differs slightly.
        return segment.actualDuration * min(1, overlap / segment.endedAt.timeIntervalSince(segment.startedAt))
    }

    private static func distribute(
        _ segment: AnalyticsSegment, across intervals: [DateInterval],
        add: (Int, TimeInterval) -> Void
    ) {
        // Find the first bucket that could overlap instead of scanning an
        // entire year for every short focus segment.
        var lower = 0
        var upper = intervals.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if intervals[middle].end <= segment.startedAt { lower = middle + 1 }
            else { upper = middle }
        }
        var index = lower
        while index < intervals.count, intervals[index].start < segment.endedAt {
            let duration = contribution(of: segment, to: intervals[index])
            if duration > 0 { add(index, duration) }
            index += 1
        }
    }
}
