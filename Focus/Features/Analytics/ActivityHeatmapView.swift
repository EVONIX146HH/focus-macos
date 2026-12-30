import SwiftUI

struct ActivityHeatmapView: View {
    let heatmap: ActivityHeatmap
    let language: LanguageSettings
    let calendar: Calendar
    let selectedDay: Date?
    let width: CGFloat
    let selectDay: (Date) -> Void

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredDay: ActivityDay?
    private let gutter: CGFloat = 28
    private let top: CGFloat = 19
    private let gap: CGFloat = 2

    private var locale: Locale { Locale(identifier: language.selection.localization) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("analytics.activity"))
                    .font(.subheadline.weight(.semibold))
                Text(heatmap.year.start.formatted(.dateTime.year().locale(locale)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let hoveredDay {
                    Text(hoveredDay.date.formatted(.dateTime.month(.abbreviated).day().locale(locale)))
                        .foregroundStyle(.secondary)
                    Text(language.duration(hoveredDay.duration))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .lineLimit(1)

            GeometryReader { geometry in
                let cell = cellSize(for: geometry.size.width)
                Canvas { context, _ in
                    drawLabels(context, cell: cell)
                    for day in heatmap.days {
                        let rect = CGRect(
                            x: gutter + CGFloat(day.column) * (cell + gap),
                            y: top + CGFloat(day.row) * (cell + gap),
                            width: cell, height: cell
                        )
                        let shape = Path(roundedRect: rect, cornerRadius: min(3, cell / 4))
                        context.fill(shape, with: .color(cellColor(for: day.duration)))
                        if let selectedDay, calendar.isDate(day.date, inSameDayAs: selectedDay) {
                            context.stroke(shape, with: .color(.primary.opacity(0.65)), lineWidth: 1)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    if let day = day(at: value.location, cell: cell) {
                        selectDay(day.date)
                    }
                })
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(point):
                        let next = day(at: point, cell: cell)
                        if hoveredDay?.date != next?.date { hoveredDay = next }
                    case .ended: hoveredDay = nil
                    }
                }
            }
            .frame(height: top + 7 * cellSize(for: width) + 6 * gap)
            .accessibilityLabel(language.text("analytics.heatmap.accessibility"))
            .accessibilityValue(language.duration(heatmap.days.reduce(0) { $0 + $1.duration }))

            HStack(spacing: 5) {
                Spacer()
                Text(language.text("analytics.less"))
                ForEach([0.0, 900, 2700, 5400, 9000], id: \.self) { duration in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(cellColor(for: duration))
                        .frame(width: 11, height: 11)
                        .accessibilityHidden(true)
                }
                Text(language.text("analytics.more"))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .onChange(of: heatmap) { _, _ in hoveredDay = nil }
    }

    private func cellSize(for width: CGFloat) -> CGFloat {
        min(36, max(3, (width - gutter - gap * CGFloat(heatmap.columnCount - 1)) / CGFloat(heatmap.columnCount)))
    }

    private func cellColor(for duration: TimeInterval) -> Color {
        let accent = theme.palette(dark: colorScheme == .dark).focus
        return switch duration {
        case ...0: Color.secondary.opacity(0.13)
        case ...1800: accent.opacity(0.25)
        case ...3600: accent.opacity(0.48)
        case ...7200: accent.opacity(0.72)
        default: accent
        }
    }

    private func day(at point: CGPoint, cell: CGFloat) -> ActivityDay? {
        guard point.x >= gutter, point.y >= top else { return nil }
        let stride = cell + gap
        let column = Int((point.x - gutter) / stride)
        let row = Int((point.y - top) / stride)
        guard row < 7, column < heatmap.columnCount else { return nil }
        let index = column * 7 + row - (heatmap.days.first?.row ?? 0)
        return heatmap.days.indices.contains(index) ? heatmap.days[index] : nil
    }

    private func drawLabels(_ context: GraphicsContext, cell: CGFloat) {
        let stride = cell + gap
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        for row in [0, 2, 4] {
            let weekday = (calendar.firstWeekday - 1 + row) % 7
            let name = formatter.shortWeekdaySymbols[weekday]
            context.draw(
                Text(name).font(.system(size: 8)).foregroundColor(.secondary),
                at: CGPoint(x: 0, y: top + CGFloat(row) * stride + cell / 2),
                anchor: .leading
            )
        }

        var lastPosition: CGFloat = -40
        for day in heatmap.days where calendar.component(.day, from: day.date) == 1 {
            let x = gutter + CGFloat(day.column) * stride
            guard x - lastPosition >= 30 else { continue }
            let name = day.date.formatted(.dateTime.month(.abbreviated).locale(locale))
            context.draw(
                Text(name).font(.system(size: 9)).foregroundColor(.secondary),
                at: CGPoint(x: x, y: 7), anchor: .leading
            )
            lastPosition = x
        }
    }
}
