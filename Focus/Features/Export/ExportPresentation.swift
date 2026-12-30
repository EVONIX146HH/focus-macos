import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ExportPresentation {
    static func save(_ data: Data, type: UTType, filename: String, language: LanguageSettings) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = filename
        panel.canCreateDirectories = true
        panel.prompt = language.text("export.save")
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic) }
            catch { showError(language: language) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    static func showError(language: LanguageSettings) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = language.text("export.error")
        alert.addButton(withTitle: language.text("common.dismiss"))
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

@MainActor
struct AnalyticsPDF {
    let export: AnalyticsExport
    let comparison: AnalyticsComparison?
    let insights: AnalyticsInsights
    let title: String
    let rangeLabel: String
    let calendar: Calendar
    let language: LanguageSettings

    private let pageSize = CGSize(width: 595, height: 842)
    private let accent = Color(red: 0.18, green: 0.43, blue: 0.68)
    private var report: AnalyticsReport { export.report }
    private var locale: Locale { Locale(identifier: language.selection.localization) }

    func data() -> Data? {
        let buffer = NSMutableData()
        guard let consumer = CGDataConsumer(data: buffer as CFMutableData) else { return nil }
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        renderPage(number: 1, title: language.text("analytics.section.overview"), content: overview, into: context)
        renderPage(number: 2, title: language.text("analytics.section.insights"), content: insightPage, into: context)
        let rowsPerPage = 20
        for start in stride(from: 0, to: export.breakdown.count, by: rowsPerPage) {
            let end = min(start + rowsPerPage, export.breakdown.count)
            renderPage(number: 3 + start / rowsPerPage, title: language.text("export.breakdown"),
                       content: breakdownPage(Array(export.breakdown[start..<end])), into: context)
        }
        context.closePDF()
        return buffer as Data
    }

    private func renderPage<Content: View>(number: Int, title: String, content: Content, into context: CGContext) {
        let page = VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Luma").font(.system(size: 16, weight: .bold)).foregroundStyle(accent)
                Spacer()
                Text(language.text("export.report")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Divider()
            Text(title).font(.system(size: 26, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text(self.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                Text(rangeLabel).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            content
            Spacer(minLength: 0)
            Divider()
            HStack {
                Text(language.text("export.report")).foregroundStyle(.secondary)
                Spacer()
                Text(String(number)).monospacedDigit()
            }
            .font(.system(size: 10))
        }
        .padding(32)
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .background(Color.white)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: page)
        renderer.proposedSize = ProposedViewSize(pageSize)
        renderer.render { _, draw in
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                metric(language.text("analytics.total"), language.duration(report.totalDuration), previous: comparison.map { language.duration($0.totalDuration) })
                metric(language.text("analytics.sessions"), String(report.sessionCount), previous: comparison.map { String($0.sessionCount) })
                metric(language.text(report.period == .day ? "analytics.averageSession" : "analytics.averageDay"),
                       language.duration(report.averageDuration), previous: comparison.map { language.duration($0.averageDuration) })
            }
            Text(language.text("analytics.comparison.hint")).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(language.text("analytics.focusTime")).font(.system(size: 15, weight: .semibold))
            let points = report.buckets.enumerated().map { index, bucket in
                PDFChartPoint(id: index, label: bucketLabel(bucket.interval.start), duration: bucket.durations.values.reduce(0, +))
            }
            barChart(points, stride: max(1, Int(ceil(Double(points.count) / 8))))
                .frame(height: 235)
            Text(language.text("analytics.byProject")).font(.system(size: 15, weight: .semibold))
            ForEach(report.projects.prefix(5)) { project in
                HStack {
                    Text(project.name ?? language.text("project.none")).lineLimit(1)
                    Spacer()
                    Text(language.duration(project.duration)).monospacedDigit()
                }
                .font(.system(size: 12))
            }
            if report.projects.count > 5 {
                Text(language.text("export.moreBreakdown")).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ label: String, _ value: String, previous: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
            Text(value).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
            if let previous { Text(language.text("export.previous", previous)).font(.system(size: 10)).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var insightPage: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                metric(language.text("insights.streak.current"), language.text("insights.days", insights.activeStreak.current))
                metric(language.text("insights.streak.best"), language.text("insights.days", insights.activeStreak.best))
                metric(language.text("insights.longestSession"), language.duration(insights.longestSessionDuration))
            }
            Text(language.text("insights.streak.hint")).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(language.text("insights.byHour")).font(.system(size: 14, weight: .semibold))
            barChart(insights.hours.enumerated().map { PDFChartPoint(id: $0.offset, label: String($0.offset), duration: $0.element) }, stride: 3)
                .frame(height: 140)
            Text(language.text("insights.byWeekday")).font(.system(size: 14, weight: .semibold))
            let formatter = weekdayFormatter()
            let weekdays = (0..<7).map { offset in
                let index = (calendar.firstWeekday - 1 + offset) % 7
                return PDFChartPoint(id: offset, label: formatter.shortWeekdaySymbols[index], duration: insights.weekdays[index])
            }
            barChart(weekdays, stride: 1).frame(height: 130)
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("insights.byMode")).font(.system(size: 13, weight: .semibold))
                    ForEach(insights.modes) { mode in
                        Text("\(language.text(mode.mode.localizationKey)) · \(language.text("insights.mode.detail", mode.sessionCount, language.duration(mode.duration)))")
                    }
                    Text(language.text("insights.averageSession", language.duration(insights.averageSessionDuration)))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("insights.sessionStatus")).font(.system(size: 13, weight: .semibold))
                    ForEach(insights.statuses) { status in
                        let key = status.status == .completed ? "insights.status.completed" : status.status == .endedEarly ? "insights.status.endedEarly" : "insights.status.active"
                        Text("\(language.text(key)) · \(language.text("insights.status.detail", status.sessionCount, 100 * Double(status.sessionCount) / Double(max(1, insights.sessionCount))))")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11))
            if let goals = insights.goals {
                Text(language.text("goals.daily")).font(.system(size: 13, weight: .semibold))
                Text("\(language.text("insights.goal.target", language.duration(goals.target))) · \(language.text("insights.goal.daysValue", goals.reachedDays, goals.elapsedDays)) · \(language.text("insights.percent", goals.completionRate * 100))")
                    .font(.system(size: 11))
                Text(language.text("insights.goal.hint")).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
    }

    private func breakdownPage(_ rows: [ExportBreakdown]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.text("history.project")).frame(maxWidth: .infinity, alignment: .leading)
                Text(language.text("task.title")).frame(maxWidth: .infinity, alignment: .leading)
                Text(language.text("analytics.sessions")).frame(width: 62, alignment: .trailing)
                Text(language.text("analytics.total")).frame(width: 94, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.vertical, 8)
            Divider()
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Text(row.key.projectName ?? language.text("project.none"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.key.taskName ?? language.text("task.none"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(row.sessions.count)).frame(width: 62, alignment: .trailing)
                    Text(language.duration(row.duration)).frame(width: 94, alignment: .trailing)
                }
                .font(.system(size: 11))
                .lineLimit(2)
                .frame(height: 28)
                Divider()
            }
        }
    }

    private struct PDFChartPoint: Identifiable {
        let id: Int
        let label: String
        let duration: TimeInterval
    }

    private func barChart(_ points: [PDFChartPoint], stride: Int) -> some View {
        let scale = AnalyticsChartScale(peak: points.map(\.duration).max() ?? 0)
        return Chart(points) { point in
            BarMark(x: .value("Bucket", String(point.id)), y: .value("Focus", point.duration))
                .foregroundStyle(accent)
                .cornerRadius(2)
        }
        .chartXScale(domain: points.map { String($0.id) })
        .chartYScale(domain: 0...scale.maximum)
        .chartXAxis {
            AxisMarks(values: points.map { String($0.id) }) { value in
                AxisValueLabel {
                    if let index = value.as(String.self).flatMap(Int.init), points.indices.contains(index), index % stride == 0 {
                        Text(points[index].label).font(.system(size: 9))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: scale.ticks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let duration = value.as(Double.self) {
                        Text(language.analyticsAxisDuration(duration)).font(.system(size: 9))
                    }
                }
            }
        }
    }

    private func weekdayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    private func bucketLabel(_ date: Date) -> String {
        let formatter = weekdayFormatter()
        let template = switch report.period {
        case .day: "HH:mm"
        case .week: "EEE"
        case .month: "d"
        case .year: "MMM"
        }
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
