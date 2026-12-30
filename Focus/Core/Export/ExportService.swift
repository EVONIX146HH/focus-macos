import Foundation

struct ExportBreakdownKey: Hashable {
    let projectID: UUID?
    let projectName: String?
    let taskID: UUID?
    let taskName: String?
}

struct ExportBreakdown {
    let key: ExportBreakdownKey
    var duration: TimeInterval = 0
    var sessions: Set<UUID> = []
}

struct AnalyticsExport {
    let report: AnalyticsReport
    let buckets: [[ExportBreakdown]]
    let breakdown: [ExportBreakdown]

    init(report: AnalyticsReport, segments: [AnalyticsSegment], filter: AnalyticsFilter) {
        self.report = report
        let intervals = report.buckets.map(\.interval)
        var groups = Array(repeating: [ExportBreakdownKey: ExportBreakdown](), count: intervals.count)
        var totals: [ExportBreakdownKey: ExportBreakdown] = [:]
        for segment in segments where filter.includes(segment.projectID, taskID: segment.taskID) {
            let key = ExportBreakdownKey(projectID: segment.projectID, projectName: segment.projectName,
                                         taskID: segment.taskID, taskName: segment.taskName)
            AnalyticsService.distribute(segment, across: intervals) { index, duration in
                groups[index][key, default: ExportBreakdown(key: key)].duration += duration
                groups[index][key, default: ExportBreakdown(key: key)].sessions.insert(segment.sessionID)
                totals[key, default: ExportBreakdown(key: key)].duration += duration
                totals[key, default: ExportBreakdown(key: key)].sessions.insert(segment.sessionID)
            }
        }
        func sorted(_ values: [ExportBreakdownKey: ExportBreakdown]) -> [ExportBreakdown] {
            values.values.sorted {
                let left = [$0.key.projectName ?? "", $0.key.taskName ?? "", $0.key.projectID?.uuidString ?? "", $0.key.taskID?.uuidString ?? ""]
                let right = [$1.key.projectName ?? "", $1.key.taskName ?? "", $1.key.projectID?.uuidString ?? "", $1.key.taskID?.uuidString ?? ""]
                return left.lexicographicallyPrecedes(right)
            }
        }
        buckets = groups.map(sorted)
        breakdown = sorted(totals)
    }
}

enum ExportService {
    static func historyCSV(_ history: [HistoryEntry], calendar: Calendar) -> Data {
        let formatter = dateFormatter(calendar: calendar)
        let header = ["session_id", "started_at", "ended_at", "project_id", "project", "task_id", "task",
                      "mode", "status", "planned_seconds", "focus_seconds"]
        let rows = history.map { entry in
            let session = entry.session
            return [session.id.uuidString, formatter.string(from: session.startedAt),
                    session.endedAt.map(formatter.string(from:)) ?? "",
                    session.projectID?.uuidString ?? "", spreadsheetText(entry.projectName),
                    session.taskID?.uuidString ?? "", spreadsheetText(entry.taskName),
                    (session.mode ?? .pomodoro).rawValue, session.status.rawValue,
                    session.plannedDuration.map(number) ?? "", number(session.actualDuration)]
        }
        return csv([header] + rows)
    }

    static func analyticsCSV(_ export: AnalyticsExport, calendar: Calendar) -> Data {
        let formatter = dateFormatter(calendar: calendar)
        let report = export.report
        let period = [formatter.string(from: report.interval.start), formatter.string(from: report.interval.end)]
        var rows = [["row_type", "period_start", "period_end", "bucket_start", "bucket_end", "project_id", "project",
                     "task_id", "task", "focus_seconds", "session_count", "average_seconds"]]
        rows.append(["total"] + period + ["", "", "", "", "", "", number(report.totalDuration),
                                         String(report.sessionCount), number(report.averageDuration)])
        for (index, bucket) in report.buckets.enumerated() {
            let prefix = ["bucket"] + period + [formatter.string(from: bucket.interval.start), formatter.string(from: bucket.interval.end)]
            if export.buckets[index].isEmpty {
                rows.append(prefix + ["", "", "", "", "0", "0", ""])
            }
            for group in export.buckets[index] {
                rows.append(prefix + [group.key.projectID?.uuidString ?? "", spreadsheetText(group.key.projectName),
                                      group.key.taskID?.uuidString ?? "", spreadsheetText(group.key.taskName),
                                      number(group.duration), String(group.sessions.count), ""])
            }
        }
        return csv(rows)
    }

    private static func dateFormatter(calendar: Calendar) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // Prevent project and task names from being interpreted as spreadsheet formulas.
    private static func spreadsheetText(_ text: String?) -> String {
        guard let text else { return "" }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first, "=+-@".contains(first) { return "'" + text }
        if text.first == "\t" || text.first == "\r" || text.first == "\n" { return "'" + text }
        return text
    }

    private static func csv(_ rows: [[String]]) -> Data {
        let contents = rows.map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }.joined(separator: "\r\n")
        return Data(("\u{FEFF}" + contents + "\r\n").utf8)
    }
}
