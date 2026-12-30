import Charts
import SwiftUI
import UniformTypeIdentifiers

struct CrystalSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lumaTheme) private var theme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    func body(content: Content) -> some View {
        content
            .padding(15)
            .background {
                RoundedRectangle(cornerRadius: 13)
                    .fill(palette.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(palette.border, lineWidth: 1)
                    }
            }
    }
}

struct AnalyticsView: View {
    let timer: TimerController
    let language: LanguageSettings
    let preferences: PreferencesStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lumaTheme) private var theme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }
    private enum Section: String, CaseIterable, Hashable {
        case overview, insights
        var localizationKey: String { "analytics.section." + rawValue }
    }

    private struct DailyTotalsCache {
        let filter: AnalyticsFilter
        let revision: Int
        let totals: [Date: TimeInterval]
    }

    @State private var section: Section = .overview
    @State private var hoveredBucket: Int?
    @State private var selection = AnalyticsSelection(anchor: Date())
    @State private var filter: AnalyticsFilter = .all
    @State private var cachedSegments: [AnalyticsSegment] = []
    @State private var loadedInterval: DateInterval?
    @State private var report: AnalyticsReport?
    @State private var comparison: AnalyticsComparison?
    @State private var insights: AnalyticsInsights?
    @State private var dailyTotalsCache: DailyTotalsCache?
    @State private var loadFailed = false
    @State private var insightsLoadFailed = false
    @State private var calendar = Calendar.current

    private var period: AnalyticsPeriod { selection.period }
    private var anchor: Date { selection.anchor }
    private var locale: Locale { Locale(identifier: language.selection.localization) }
    private var range: DateInterval { AnalyticsService.interval(for: period, anchor: anchor, calendar: calendar) }
    private var title: String {
        switch filter {
        case .all: language.text("analytics.title")
        case .unassigned: language.text("project.none")
        case let .project(id): timer.projects.first { $0.id == id }?.name ?? language.text("analytics.title")
        case let .task(id): timer.tasks.first { $0.id == id }?.name ?? language.text("analytics.title")
        }
    }

    private var expandedProjectID: UUID? {
        switch filter {
        case let .project(id): id
        case let .task(id): timer.tasks.first { $0.id == id }?.projectID
        case .all, .unassigned: nil
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                toolbar
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 15)
                GeometryReader { viewport in
                    ScrollView {
                        content(width: viewport.size.width - 40, height: viewport.size.height)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 20)
                    }
                }
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .background {
            LinearGradient(
                colors: [palette.background, palette.sidebar],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--benchmark-analytics") && arguments.contains("--benchmark-insights-view") {
                section = .insights
            }
            reload(force: true)
        }
        .onChange(of: selection) { _, _ in reload() }
        .onChange(of: filter) { _, _ in reload() }
        .onChange(of: timer.analyticsRevision) { _, _ in reload(force: true) }
        .onChange(of: section) { _, next in
            if next == .insights { reloadInsights() }
        }
        .onChange(of: preferences.value.dailyGoalMinutes) { _, _ in
            if section == .insights { reloadInsights() }
        }
    }

    @ViewBuilder
    private func content(width: CGFloat, height: CGFloat) -> some View {
        if loadFailed {
            ContentUnavailableView {
                Label(language.text("storage.error"), systemImage: "exclamationmark.triangle")
            } actions: {
                Button(language.text("storage.retry")) { reload(force: true) }
            }
        } else if section == .insights {
            if insightsLoadFailed {
                ContentUnavailableView {
                    Label(language.text("storage.error"), systemImage: "exclamationmark.triangle")
                } actions: {
                    Button(language.text("storage.retry")) { reloadInsights() }
                }
            } else if let insights {
                AnalyticsInsightsView(insights: insights, language: language, calendar: calendar,
                                      showsGoals: filter == .all, width: width, height: height)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 180)
            }
        } else if let report {
            overview(report, width: width, height: height)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 180)
        }
    }

    private func overview(_ report: AnalyticsReport, width: CGFloat, height: CGFloat) -> some View {
        let chartHeight = 148 + max(0, height - 460) * 0.55
        let breakdownWidth = max(218, min(420, width * 0.26))
        return VStack(alignment: .leading, spacing: 15) {
            metricCards(report)
            if filter == .all, let goal = goalDuration(for: report.period) {
                goalCard(duration: report.totalDuration, goal: goal, period: report.period)
            }
            HStack(alignment: .top, spacing: 12) {
                chart(report, height: chartHeight).frame(maxWidth: .infinity)
                projectBreakdown(report, height: chartHeight).frame(width: breakdownWidth)
            }
            ActivityHeatmapView(heatmap: report.heatmap, language: language, calendar: calendar,
                                selectedDay: period == .day ? anchor : nil, width: width - 30) { date in
                selection.selectDay(date)
            }
            .modifier(CrystalSurface())
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.text("analytics.projects"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .padding(.horizontal, 9)
                .padding(.bottom, 5)

            ScrollView {
                VStack(spacing: 3) {
                    filterButton(language.text("analytics.allProjects"), color: nil, value: .all)
                    filterButton(language.text("project.none"), color: .secondary, value: .unassigned)
                    ForEach(timer.projects) { project in
                        filterButton(project.name, color: project.color.swatch, value: .project(project.id))
                        if expandedProjectID == project.id {
                            ForEach(timer.tasks(for: project.id)) { task in
                                filterButton(task.name, color: nil, value: .task(task.id),
                                             symbol: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .padding(.leading, 14)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .padding(.top, 8)
        .frame(width: 155)
        .frame(maxHeight: .infinity)
        .background(palette.sidebar)
    }

    private func filterButton(_ name: String, color: Color?, value: AnalyticsFilter, symbol: String? = nil) -> some View {
        Button {
            filter = value
        } label: {
            HStack(spacing: 7) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(.secondary)
                    } else if let color {
                        Circle().fill(color).frame(width: 8, height: 8)
                    } else {
                        Image(systemName: "square.grid.2x2").font(.system(size: 11))
                    }
                }
                .frame(width: 12, height: 12)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .background(filter == value ? palette.focus.opacity(0.17) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    private var toolbar: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
            GridRow {
                Text(title)
                    .font(.system(size: 23, weight: .semibold))
                    .lineLimit(1)
                    .gridCellUnsizedAxes(.horizontal)
                Spacer(minLength: 4)
                    .gridCellUnsizedAxes(.vertical)
                segmentedControl(AnalyticsPeriod.allCases, selection: period,
                                 label: { language.text($0.localizationKey) }) { item in
                    selection.selectPeriod(item, now: Date(), calendar: calendar)
                }
                .accessibilityLabel(language.text("analytics.period"))
                .gridCellUnsizedAxes(.horizontal)
            }
            GridRow {
                periodNavigation
                Spacer(minLength: 4)
                    .gridCellUnsizedAxes(.vertical)
                analyticsActions
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.regular)
    }

    private var periodNavigation: some View {
        HStack(spacing: 8) {
            Button { navigate(-1) } label: {
                WorkspaceControlIcon(symbol: "chevron.left")
            }
            .help(language.text("analytics.previous"))
            .accessibilityLabel(language.text("analytics.previous"))

            Text(rangeLabel(range))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 195)

            Button { navigate(1) } label: {
                WorkspaceControlIcon(symbol: "chevron.right")
            }
            .disabled(range.end > Date())
            .help(language.text("analytics.next"))
            .accessibilityLabel(language.text("analytics.next"))
        }
        .buttonStyle(.bordered)
    }

    private var analyticsActions: some View {
        HStack(spacing: 8) {
            segmentedControl(Section.allCases, selection: section,
                             label: { language.text($0.localizationKey) }) { section = $0 }
                .frame(width: 166)
                .accessibilityLabel(language.text("analytics.section"))
            Button(language.text("analytics.current")) { selection.anchor = Date() }
                .buttonStyle(.bordered)
            Menu {
                Button(language.text("export.analyticsCSV")) { exportAnalytics(pdf: false) }
                Button(language.text("export.analyticsPDF")) { exportAnalytics(pdf: true) }
            } label: {
                WorkspaceControlIcon(symbol: "square.and.arrow.up")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(language.text("export.title"))
            .accessibilityLabel(language.text("export.title"))
            .disabled(report == nil || loadFailed)
        }
    }

    private func segmentedControl<Value: Hashable>(
        _ values: [Value], selection: Value, label: @escaping (Value) -> String,
        select: @escaping (Value) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                Button { select(value) } label: {
                    Text(label(value))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selection == value ? (colorScheme == .dark ? Color.black : Color.white) : palette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(selection == value ? palette.focus : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .background(palette.ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .contain)
    }

    private func rangeLabel(_ interval: DateInterval) -> String {
        switch period {
        case .day:
            return interval.start.formatted(.dateTime.day().month(.wide).year().locale(locale))
        case .month:
            return interval.start.formatted(.dateTime.month(.wide).year().locale(locale))
        case .year:
            return interval.start.formatted(.dateTime.year().locale(locale))
        case .week:
            let formatter = DateIntervalFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.dateTemplate = "d MMM y"
            let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
            return formatter.string(from: interval.start, to: lastDay)
        }
    }

    private func navigate(_ direction: Int) {
        selection.navigate(direction, now: Date(), calendar: calendar)
    }

    private func goalDuration(for period: AnalyticsPeriod) -> TimeInterval? {
        let minutes: Int
        switch period {
        case .day: minutes = preferences.value.dailyGoalMinutes
        case .week: minutes = preferences.value.weeklyGoalMinutes
        case .month, .year: return nil
        }
        return minutes > 0 ? TimeInterval(minutes * 60) : nil
    }

    private func goalCard(duration: TimeInterval, goal: TimeInterval, period: AnalyticsPeriod) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(language.text(period == .day ? "goals.daily" : "goals.weekly"),
                      systemImage: duration >= goal ? "checkmark.circle.fill" : "target")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(language.text("goals.progress", language.duration(duration), language.duration(goal)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(duration, goal), total: goal)
                .tint(palette.focus)
                .accessibilityLabel(language.text(period == .day ? "goals.daily" : "goals.weekly"))
        }
        .modifier(CrystalSurface())
    }

    private func metricCards(_ report: AnalyticsReport) -> some View {
        HStack(spacing: 10) {
            metric(language.text("analytics.total"), language.duration(report.totalDuration), icon: "hourglass",
                   current: report.totalDuration, previous: comparison?.totalDuration)
            metric(language.text("analytics.sessions"), String(report.sessionCount), icon: "checkmark.circle",
                   current: Double(report.sessionCount), previous: comparison.map { Double($0.sessionCount) })
            metric(
                language.text(period == .day ? "analytics.averageSession" : "analytics.averageDay"),
                language.duration(report.averageDuration), icon: "chart.line.uptrend.xyaxis",
                current: report.averageDuration, previous: comparison?.averageDuration
            )
        }
    }

    private func metric(_ label: String, _ value: String, icon: String, current: Double, previous: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 23, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let previous { comparisonIndicator(current: current, previous: previous) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CrystalSurface())
    }

    private func comparisonIndicator(current: Double, previous: Double) -> some View {
        Group {
            if previous > 0 {
                let percent = ((current - previous) / previous * 100).rounded()
                HStack(spacing: 4) {
                    Image(systemName: percent > 0 ? "arrow.up.right" : percent < 0 ? "arrow.down.right" : "minus")
                    Text(language.text("analytics.comparison.change", abs(percent)))
                }
                .foregroundStyle(percent > 0 ? palette.rest : Color.secondary)
            } else {
                Text(language.text("analytics.comparison.noPrevious"))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption2.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .help(language.text("analytics.comparison.hint"))
    }

    private struct ChartPoint: Identifiable {
        let bucket: Int
        let projectID: String
        let duration: TimeInterval
        var id: String { "\(bucket):\(projectID)" }
    }

    private func chart(_ report: AnalyticsReport, height: CGFloat) -> some View {
        let points = report.buckets.enumerated().flatMap { index, bucket in
            report.projects.compactMap { project -> ChartPoint? in
                guard let duration = bucket.durations[project.id], duration > 0 else { return nil }
                return ChartPoint(bucket: index, projectID: project.id, duration: duration)
            }
        }
        let peak = report.buckets.map { $0.durations.values.reduce(0, +) }.max() ?? 0
        let scale = AnalyticsChartScale(peak: peak)
        let tickStride = max(1, Int(ceil(Double(report.buckets.count) / 7)))
        let ticks = Swift.stride(from: 0, to: report.buckets.count, by: tickStride).map(String.init)

        return VStack(alignment: .leading, spacing: 12) {
            Text(language.text("analytics.focusTime"))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if points.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 24))
                    Text(language.text("analytics.empty"))
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: height)
            } else {
                Chart(points) { point in
                    BarMark(
                        x: .value("Time", String(point.bucket)),
                        y: .value("Focus", point.duration)
                    )
                    .foregroundStyle(by: .value("Project", point.projectID))
                    .cornerRadius(2)
                }
                .chartForegroundStyleScale(
                    domain: report.projects.map(\.id),
                    range: report.projects.map { $0.color?.swatch ?? Color.secondary }
                )
                .chartLegend(.hidden)
                .chartXScale(domain: report.buckets.indices.map(String.init))
                .chartYScale(domain: 0...scale.maximum)
                .chartXAxis {
                    AxisMarks(values: ticks) { value in
                        AxisValueLabel {
                            if let index = value.as(String.self).flatMap(Int.init), report.buckets.indices.contains(index) {
                                Text(bucketLabel(report.buckets[index].interval.start))
                                    .font(.caption2)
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
                        if let plotFrame = proxy.plotFrame {
                            let plot = geometry[plotFrame]
                            Color.clear
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let location):
                                        guard plot.contains(location),
                                              let value: String = proxy.value(atX: location.x - plot.minX),
                                              let index = Int(value) else {
                                            hoveredBucket = nil
                                            return
                                        }
                                        hoveredBucket = report.buckets.indices.contains(index) ? index : nil
                                    case .ended: hoveredBucket = nil
                                    }
                                }
                            if let index = hoveredBucket, report.buckets.indices.contains(index),
                               let position = proxy.position(forX: String(index)) {
                                let bucket = report.buckets[index]
                                let duration = bucket.durations.values.reduce(0, +)
                                VStack(spacing: 3) {
                                    Text(bucketLabel(bucket.interval.start))
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Text(language.duration(duration))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                }
                                .padding(8)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                                .position(x: min(max(plot.minX + position, 55), geometry.size.width - 55),
                                          y: plot.minY + 22)
                                .allowsHitTesting(false)
                            }
                        }
                    }
                }
                .frame(height: height)
                .accessibilityLabel(language.text("analytics.focusTime"))
            }
        }
        .modifier(CrystalSurface())
    }

    private func bucketLabel(_ date: Date) -> String {
        switch period {
        case .day: date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).locale(locale))
        case .week: date.formatted(.dateTime.weekday(.abbreviated).locale(locale))
        case .month: date.formatted(.dateTime.day().locale(locale))
        case .year: date.formatted(.dateTime.month(.abbreviated).locale(locale))
        }
    }

    private struct BreakdownItem: Identifiable {
        let id: String
        let name: String
        let color: Color
        let duration: TimeInterval
        let taskID: UUID?
    }

    private func projectBreakdown(_ report: AnalyticsReport, height: CGFloat) -> some View {
        let title: String
        let items: [BreakdownItem]
        if case let .project(projectID) = filter {
            title = language.text("analytics.byTask")
            let color = timer.projects.first { $0.id == projectID }?.color.swatch ?? .secondary
            let durations = Dictionary(uniqueKeysWithValues: report.tasks.map { ($0.id, $0.duration) })
            var taskItems = timer.tasks(for: projectID).map { task in
                BreakdownItem(id: task.id.uuidString, name: task.name, color: color,
                              duration: durations[task.id.uuidString, default: 0], taskID: task.id)
            }
            if let unassigned = report.tasks.first(where: { $0.taskID == nil }) {
                taskItems.append(BreakdownItem(id: unassigned.id, name: language.text("task.none"),
                                               color: .secondary, duration: unassigned.duration, taskID: nil))
            }
            items = taskItems.sorted { $0.duration > $1.duration }
        } else {
            title = language.text("analytics.byProject")
            items = report.projects.map {
                BreakdownItem(id: $0.id, name: $0.name ?? language.text("project.none"),
                              color: $0.color?.swatch ?? .secondary, duration: $0.duration, taskID: nil)
            }
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if items.isEmpty {
                Text(language.text("analytics.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: height, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { item in
                            if let taskID = item.taskID {
                                Button { filter = .task(taskID) } label: { breakdownRow(item, total: report.totalDuration) }
                                    .buttonStyle(.plain)
                                    .help(item.name)
                            } else {
                                breakdownRow(item, total: report.totalDuration)
                            }
                        }
                    }
                }
                .frame(height: height)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CrystalSurface())
    }

    private func breakdownRow(_ item: BreakdownItem, total: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(item.color).frame(width: 7, height: 7)
                Text(item.name).lineLimit(1)
                Spacer(minLength: 2)
                Text(language.duration(item.duration))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.caption)
            GeometryReader { geometry in
                Capsule().fill(.secondary.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(item.color)
                            .frame(width: geometry.size.width * item.duration / max(1, total))
                    }
            }
            .frame(height: 4)
        }
        .contentShape(Rectangle())
    }

    private func exportAnalytics(pdf: Bool) {
        // Refresh the saved data for the exact selection before taking the snapshot.
        reload(force: true)
        guard let report, !loadFailed else {
            ExportPresentation.showError(language: language)
            return
        }
        let export = AnalyticsExport(report: report, segments: cachedSegments, filter: filter)
        let date = DateFormatter()
        date.calendar = calendar
        date.timeZone = calendar.timeZone
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let filename = "Luma-analytics-" + report.period.rawValue + "-" + date.string(from: report.interval.start)
        if pdf {
            reloadInsights()
            guard let insights, !insightsLoadFailed,
                  let data = AnalyticsPDF(export: export, comparison: comparison, insights: insights,
                                          title: filter == .all ? language.text("analytics.allProjects") : title,
                                          rangeLabel: rangeLabel(report.interval), calendar: calendar,
                                          language: language).data() else {
                ExportPresentation.showError(language: language)
                return
            }
            ExportPresentation.save(data, type: .pdf, filename: filename + ".pdf", language: language)
        } else {
            ExportPresentation.save(ExportService.analyticsCSV(export, calendar: calendar), type: .commaSeparatedText,
                                    filename: filename + ".csv", language: language)
        }
    }

    private func reload(force: Bool = false) {
        hoveredBucket = nil
        let now = Date()
        let source = AnalyticsService.sourceInterval(for: period, anchor: anchor, calendar: calendar)
        let previous = AnalyticsService.comparisonInterval(for: period, anchor: anchor, calendar: calendar, now: now)
        let interval = DateInterval(start: min(source.start, previous.start), end: max(source.end, previous.end))
        do {
            let coversInterval = loadedInterval.map { $0.start <= interval.start && $0.end >= interval.end } ?? false
            if force || !coversInterval {
                cachedSegments = try timer.analyticsSegments(in: interval)
                loadedInterval = interval
            }
            report = AnalyticsService.report(
                segments: cachedSegments, period: period, anchor: anchor, filter: filter,
                calendar: calendar, now: now
            )
            comparison = AnalyticsService.comparison(
                segments: cachedSegments, period: period, anchor: anchor, filter: filter,
                calendar: calendar, now: now
            )
            loadFailed = false
            if section == .insights { reloadInsights(now: now) }
        } catch {
            report = nil
            comparison = nil
            insights = nil
            loadFailed = true
            loadedInterval = nil
        }
    }

    private func reloadInsights(now: Date = Date()) {
        guard report != nil else { return }
        do {
            if dailyTotalsCache?.filter != filter || dailyTotalsCache?.revision != timer.analyticsRevision {
                dailyTotalsCache = DailyTotalsCache(filter: filter, revision: timer.analyticsRevision,
                                                    totals: try timer.dailyFocusTotals(filter: filter, calendar: calendar))
            }
            insights = AnalyticsService.insights(
                segments: cachedSegments, period: period, anchor: anchor, filter: filter,
                dailyTotals: dailyTotalsCache?.totals ?? [:], dailyGoal: Double(preferences.value.dailyGoalMinutes * 60),
                calendar: calendar, now: now
            )
            insightsLoadFailed = false
        } catch {
            insights = nil
            dailyTotalsCache = nil
            insightsLoadFailed = true
        }
    }
}
