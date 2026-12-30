import Charts
import SwiftUI

struct AnalyticsChartScale {
    let maximum: TimeInterval
    let ticks: [TimeInterval]

    init(peak: TimeInterval) {
        let target = max(1, peak / 3)
        let steps: [TimeInterval] = [1, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1200, 1800,
                                     3600, 7200, 10800, 14400, 21600, 43200, 86400]
        let step = steps.first { $0 >= target } ?? ceil(target / 86400) * 86400
        let maximum = max(step, ceil(peak / step) * step)
        self.maximum = maximum
        ticks = Array(stride(from: 0.0, through: maximum, by: step))
    }
}

struct AnalyticsInsightsView: View {
    let insights: AnalyticsInsights
    let language: LanguageSettings
    let calendar: Calendar
    let showsGoals: Bool
    let width: CGFloat
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lumaTheme) private var theme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    private var chartHeight: CGFloat { 112 + max(0, height - 510) * 0.65 }
    private var hourTicks: [Int] {
        let plotWidth = (width - 12) / 2 - 80
        let stride = plotWidth >= 600 ? 1 : plotWidth >= 300 ? 2 : 4
        return Array(Swift.stride(from: 0, to: 24, by: stride))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                metric("insights.streak.current", language.text("insights.days", insights.activeStreak.current),
                       icon: "flame", hint: "insights.streak.hint")
                metric("insights.streak.best", language.text("insights.days", insights.activeStreak.best),
                       icon: "trophy", hint: "insights.streak.hint")
                metric("insights.longestSession", language.duration(insights.longestSessionDuration),
                       icon: "clock", hint: "insights.longestSession.hint")
            }
            HStack(alignment: .top, spacing: 12) {
                RhythmChartCard(title: language.text("insights.byHour"), points: hourPoints,
                                ticks: hourTicks, height: chartHeight, language: language)
                RhythmChartCard(title: language.text("insights.byWeekday"), points: weekdayPoints,
                                ticks: Array(0..<7), height: chartHeight, language: language)
            }
            HStack(alignment: .top, spacing: 12) {
                distributionCard(title: language.text("insights.byMode"), rows: modeRows,
                                 footer: language.text("insights.averageSession", language.duration(insights.averageSessionDuration)))
                distributionCard(title: language.text("insights.sessionStatus"), rows: statusRows, footer: nil)
            }
            if showsGoals {
                if let goals = insights.goals { goalCard(goals) }
                else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(language.text("goals.daily"), systemImage: "target")
                            .font(.subheadline.weight(.semibold))
                        Text(language.text("insights.goal.disabled"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(CrystalSurface())
                }
            }
        }
    }

    private func metric(_ key: String, _ value: String, icon: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(language.text(key), systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 23, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CrystalSurface())
        .help(language.text(hint))
    }

    private var hourPoints: [RhythmPoint] {
        insights.hours.enumerated().map { hour, duration in
            RhythmPoint(id: hour, axisLabel: String(hour), label: String(format: "%02d:00", hour), duration: duration)
        }
    }

    private var weekdayPoints: [RhythmPoint] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.selection.localization)
        formatter.calendar = calendar
        return (0..<7).map { offset in
            let index = (calendar.firstWeekday - 1 + offset) % 7
            return RhythmPoint(id: offset, axisLabel: formatter.shortWeekdaySymbols[index],
                               label: formatter.weekdaySymbols[index], duration: insights.weekdays[index])
        }
    }

    private struct DistributionRow: Identifiable {
        let id: String
        let title: String
        let detail: String
        let value: Double
        let color: Color
    }

    private var modeRows: [DistributionRow] {
        insights.modes.map { mode in
            DistributionRow(id: mode.mode.rawValue, title: language.text(mode.mode.localizationKey),
                            detail: language.text("insights.mode.detail", mode.sessionCount, language.duration(mode.duration)),
                            value: mode.duration, color: mode.mode == .pomodoro ? palette.focus : palette.rest)
        }
    }

    private var statusRows: [DistributionRow] {
        let total = max(1, insights.sessionCount)
        return insights.statuses.filter { $0.status != .active || $0.sessionCount > 0 }.map { status in
            let key: String
            let color: Color
            switch status.status {
            case .completed: key = "insights.status.completed"; color = palette.rest
            case .endedEarly: key = "insights.status.endedEarly"; color = palette.focus
            case .active: key = "insights.status.active"; color = .secondary
            }
            let rate = Double(status.sessionCount) / Double(total)
            return DistributionRow(id: status.status.rawValue, title: language.text(key),
                                   detail: language.text("insights.status.detail", status.sessionCount, rate * 100),
                                   value: Double(status.sessionCount), color: color)
        }
    }

    private func distributionCard(title: String, rows: [DistributionRow], footer: String?) -> some View {
        let total = rows.reduce(0) { $0 + $1.value }
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.subheadline.weight(.semibold))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.ink.opacity(0.12))
                    if total > 0 {
                        HStack(spacing: 0) {
                            ForEach(rows.filter { $0.value > 0 }) { row in
                                Rectangle().fill(row.color)
                                    .frame(width: geometry.size.width * row.value / total)
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Circle().fill(row.color).frame(width: 8, height: 8)
                    Text(row.title).lineLimit(1)
                    Spacer(minLength: 3)
                    Text(row.detail)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .font(.caption)
            }
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 110 + max(0, height - 510) * 0.15, alignment: .topLeading)
        .modifier(CrystalSurface())
    }

    private func goalCard(_ goals: AnalyticsGoalInsights) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(language.text("goals.daily"), systemImage: "target")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(language.text("insights.goal.target", language.duration(goals.target)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: goals.completionRate)
                .tint(palette.focus)
                .accessibilityLabel(language.text("insights.goal.rate"))
            HStack(alignment: .top, spacing: 10) {
                goalValue("insights.goal.days", language.text("insights.goal.daysValue", goals.reachedDays, goals.elapsedDays))
                goalValue("insights.goal.rate", language.text("insights.percent", goals.completionRate * 100))
                goalValue("insights.goal.streak", language.text("insights.days", goals.streak.current))
                    .help(language.text("insights.goal.best", goals.streak.best))
            }
            Text(language.text("insights.goal.hint"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .modifier(CrystalSurface())
    }

    private func goalValue(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(language.text(key))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RhythmPoint: Identifiable {
    let id: Int
    let axisLabel: String
    let label: String
    let duration: TimeInterval
}

private struct RhythmChartCard: View {
    let title: String
    let points: [RhythmPoint]
    let ticks: [Int]
    let height: CGFloat
    let language: LanguageSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lumaTheme) private var theme
    @State private var hoveredIndex: Int?
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }
    private var peak: RhythmPoint? { points.filter { $0.duration > 0 }.max { $0.duration < $1.duration } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let hoveredIndex, points.indices.contains(hoveredIndex) {
                    let point = points[hoveredIndex]
                    Text("\(point.label) · \(language.duration(point.duration))")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else if let peak {
                    Text(language.text("insights.peak", peak.label))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        .help(language.duration(peak.duration))
                }
            }
            if let peak {
                chart(maximum: peak.duration)
            } else {
                Text(language.text("analytics.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CrystalSurface())
        .onChange(of: points.map(\.duration)) { _, _ in hoveredIndex = nil }
    }

    private func chart(maximum: TimeInterval) -> some View {
        let scale = AnalyticsChartScale(peak: maximum)
        return Chart(points) { point in
            BarMark(x: .value("Bucket", String(point.id)), y: .value("Focus", point.duration))
                .foregroundStyle(hoveredIndex == point.id ? palette.ink : palette.focus)
                .cornerRadius(2)
                .accessibilityLabel(point.label)
                .accessibilityValue(language.duration(point.duration))
        }
        .chartXScale(domain: points.map { String($0.id) })
        .chartYScale(domain: 0...scale.maximum)
        .chartXAxis {
            AxisMarks(values: points.map { String($0.id) }) { value in
                AxisValueLabel {
                    if let index = value.as(String.self).flatMap(Int.init), points.indices.contains(index), ticks.contains(index) {
                        Text(points[index].axisLabel).font(.caption2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: scale.ticks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let duration = value.as(Double.self) {
                        Text(language.analyticsAxisDuration(duration)).font(.caption2)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let plot = geometry[frame]
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                if plot.contains(location), let value: String = proxy.value(atX: location.x - plot.minX),
                                   let index = Int(value) {
                                    hoveredIndex = points.indices.contains(index) ? index : nil
                                } else { hoveredIndex = nil }
                            case .ended: hoveredIndex = nil
                            }
                        }
                }
            }
        }
        .frame(height: height)
        .accessibilityLabel(title)
    }
}
