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
    var mode: TimerMode = .pomodoro
    var status: FocusSessionStatus = .completed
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

struct AnalyticsComparison: Equatable, Sendable {
    let totalDuration: TimeInterval
    let sessionCount: Int
    let averageDuration: TimeInterval
}

struct ActivityStreak: Equatable, Sendable {
    let current: Int
    let best: Int
}

struct AnalyticsModeTotal: Identifiable, Equatable, Sendable {
    let mode: TimerMode
    var duration: TimeInterval = 0
    var sessionCount = 0

    var id: TimerMode { mode }
}

struct AnalyticsStatusTotal: Identifiable, Equatable, Sendable {
    let status: FocusSessionStatus
    var sessionCount = 0

    var id: FocusSessionStatus { status }
}

struct AnalyticsGoalInsights: Equatable, Sendable {
    let target: TimeInterval
    let reachedDays: Int
    let elapsedDays: Int
    let streak: ActivityStreak

    var completionRate: Double {
        elapsedDays > 0 ? Double(reachedDays) / Double(elapsedDays) : 0
    }
}

struct AnalyticsInsights: Equatable, Sendable {
    let hours: [TimeInterval]
    // Calendar weekday numbers, Sunday = 1 through Saturday = 7.
    let weekdays: [TimeInterval]
    let activeStreak: ActivityStreak
    let longestSessionDuration: TimeInterval
    let averageSessionDuration: TimeInterval
    let modes: [AnalyticsModeTotal]
    let statuses: [AnalyticsStatusTotal]
    let goals: AnalyticsGoalInsights?

    var sessionCount: Int { modes.reduce(0) { $0 + $1.sessionCount } }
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

    /// Match the elapsed part of the current period to the corresponding
    /// local time in the previous one; historical periods compare in full.
    static func comparisonInterval(for period: AnalyticsPeriod, anchor: Date, calendar: Calendar, now: Date) -> DateInterval {
        let current = interval(for: period, anchor: anchor, calendar: calendar)
        guard let previousStart = calendar.date(byAdding: period.component, value: -1, to: current.start) else {
            return DateInterval(start: current.start, duration: 0)
        }
        let previous = interval(for: period, anchor: previousStart, calendar: calendar)
        guard current.start <= now, now < current.end,
              let matchedEnd = calendar.date(byAdding: period.component, value: -1, to: now) else { return previous }
        return DateInterval(start: previous.start, end: max(previous.start, min(previous.end, matchedEnd)))
    }

    static func comparison(
        segments: [AnalyticsSegment], period: AnalyticsPeriod, anchor: Date,
        filter: AnalyticsFilter, calendar: Calendar, now: Date
    ) -> AnalyticsComparison {
        let previous = comparisonInterval(for: period, anchor: anchor, calendar: calendar, now: now)
        var sessions: Set<UUID> = []
        var total: TimeInterval = 0
        for segment in segments where filter.includes(segment.projectID, taskID: segment.taskID) {
            let duration = contribution(of: segment, to: previous)
            if duration > 0 {
                total += duration
                sessions.insert(segment.sessionID)
            }
        }
        let fullPrevious = interval(for: period, anchor: previous.start, calendar: calendar)
        let divisor = period == .day ? max(1, sessions.count)
            : max(1, elapsedDayCount(in: fullPrevious, through: previous.end, calendar: calendar))
        return AnalyticsComparison(totalDuration: total, sessionCount: sessions.count, averageDuration: total / Double(divisor))
    }

    static func elapsedDayCount(in range: DateInterval, through now: Date, calendar: Calendar) -> Int {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return 0 }
        let end = max(range.start, min(tomorrow, range.end))
        return max(0, calendar.dateComponents([.day], from: range.start, to: end).day ?? 0)
    }

    static func insights(
        segments: [AnalyticsSegment], period: AnalyticsPeriod, anchor: Date, filter: AnalyticsFilter,
        dailyTotals: [Date: TimeInterval], dailyGoal: TimeInterval, calendar: Calendar, now: Date
    ) -> AnalyticsInsights {
        let range = interval(for: period, anchor: anchor, calendar: calendar)
        let hourBuckets = intervals(of: .hour, within: range, calendar: calendar)
        // Precompute local hour and weekday values once per calendar bucket.
        let hourIndices = hourBuckets.map { calendar.component(.hour, from: $0.start) }
        let weekdayIndices = hourBuckets.map { calendar.component(.weekday, from: $0.start) - 1 }
        var hours = Array(repeating: TimeInterval(0), count: 24)
        var weekdays = Array(repeating: TimeInterval(0), count: 7)
        struct SessionTotal {
            let mode: TimerMode
            let status: FocusSessionStatus
            var duration: TimeInterval
        }
        var sessions: [UUID: SessionTotal] = [:]
        for segment in segments where filter.includes(segment.projectID, taskID: segment.taskID) {
            let duration = contribution(of: segment, to: range)
            guard duration > 0 else { continue }
            var session = sessions[segment.sessionID] ?? SessionTotal(mode: segment.mode, status: segment.status, duration: 0)
            session.duration += duration
            sessions[segment.sessionID] = session
            distribute(segment, across: hourBuckets) { index, amount in
                hours[hourIndices[index]] += amount
                weekdays[weekdayIndices[index]] += amount
            }
        }
        var modes = TimerMode.allCases.map { AnalyticsModeTotal(mode: $0) }
        var statuses = [FocusSessionStatus.completed, .endedEarly, .active].map { AnalyticsStatusTotal(status: $0) }
        for session in sessions.values {
            if let index = modes.firstIndex(where: { $0.mode == session.mode }) {
                modes[index].duration += session.duration
                modes[index].sessionCount += 1
            }
            if let index = statuses.firstIndex(where: { $0.status == session.status }) {
                statuses[index].sessionCount += 1
            }
        }
        let total = sessions.values.reduce(0) { $0 + $1.duration }
        let goal = filter == .all && dailyGoal > 0
            ? goalInsights(dailyTotals: dailyTotals, target: dailyGoal, range: range, calendar: calendar, now: now) : nil
        return AnalyticsInsights(
            hours: hours, weekdays: weekdays,
            activeStreak: streak(dailyTotals: dailyTotals, threshold: 0, calendar: calendar, now: now),
            longestSessionDuration: sessions.values.map(\.duration).max() ?? 0,
            averageSessionDuration: total / Double(max(1, sessions.count)),
            modes: modes, statuses: statuses, goals: goal
        )
    }

    /// Accumulate confirmed activity by local calendar day without retaining
    /// the complete segment history in the dashboard. DST days stay calendar-aware.
    static func addDailyActivity(
        startedAt: Date, endedAt: Date, duration: TimeInterval, calendar: Calendar,
        totals: inout [Date: TimeInterval]
    ) {
        let span = endedAt.timeIntervalSince(startedAt)
        guard duration.isFinite, duration > 0, span.isFinite, span > 0 else { return }
        var cursor = startedAt
        while cursor < endedAt, let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor {
            let end = min(endedAt, day.end)
            totals[day.start, default: 0] += duration * min(1, end.timeIntervalSince(cursor) / span)
            cursor = end
        }
    }

    static func streak(dailyTotals: [Date: TimeInterval], threshold: TimeInterval, calendar: Calendar, now: Date) -> ActivityStreak {
        let today = calendar.startOfDay(for: now)
        let activeDays = dailyTotals.filter { date, duration in
            date <= today && duration > 0 && duration >= threshold
        }.keys.sorted()
        var previous: Date?
        var current = 0
        var best = 0
        for date in activeDays {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == date {
                current += 1
            } else {
                current = 1
            }
            best = max(best, current)
            previous = date
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        // Today can still be completed; an unfulfilled day breaks the streak at midnight.
        if previous != today && previous != yesterday { current = 0 }
        return ActivityStreak(current: current, best: best)
    }

    private static func goalInsights(
        dailyTotals: [Date: TimeInterval], target: TimeInterval, range: DateInterval, calendar: Calendar, now: Date
    ) -> AnalyticsGoalInsights {
        let dayCount = elapsedDayCount(in: range, through: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let reached = dailyTotals.filter { date, duration in
            date >= range.start && date < range.end && date <= today && duration >= target
        }.count
        return AnalyticsGoalInsights(target: target, reachedDays: reached, elapsedDays: dayCount,
                                     streak: streak(dailyTotals: dailyTotals, threshold: target, calendar: calendar, now: now))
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

        let divisor = period == .day ? max(1, sessions.count)
            : max(1, elapsedDayCount(in: periodInterval, through: now, calendar: calendar))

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
        guard segment.actualDuration.isFinite, segment.actualDuration > 0, segment.endedAt > segment.startedAt else { return 0 }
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
