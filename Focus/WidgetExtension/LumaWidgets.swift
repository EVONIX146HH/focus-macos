import SwiftUI
import WidgetKit

private struct LumaTimeline: TimelineProvider {
    func placeholder(in context: Context) -> LumaEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (LumaEntry) -> Void) {
        let data = WidgetSnapshotStore.read()
        completion(data == nil && context.isPreview ? .sample() : LumaEntry(date: Date(), snapshot: data))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LumaEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshotStore.read()
        var entries = [LumaEntry(date: now, snapshot: snapshot)]
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let refreshAt = min(midnight, now.addingTimeInterval(30 * 60))
        if let end = snapshot?.timer.countdownEnd, end > now {
            entries.append(LumaEntry(date: end, snapshot: snapshot))
        }
        if !entries.contains(where: { $0.date == midnight }) {
            entries.append(LumaEntry(date: midnight, snapshot: snapshot))
        }
        completion(Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .after(refreshAt)))
    }
}

private struct LumaTimerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Luma.Timer", provider: LumaTimeline()) { entry in TimerWidgetView(entry: entry) }
            .configurationDisplayName(Text("widget.timerTitle"))
            .description(Text("widget.timerDescription"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct LumaProductivityWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Luma.Productivity", provider: LumaTimeline()) { entry in ProductivityWidgetView(entry: entry) }
            .configurationDisplayName(Text("widget.productivityTitle"))
            .description(Text("widget.productivityDescription"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct LumaWidgets: WidgetBundle {
    var body: some Widget {
        LumaTimerWidget()
        LumaProductivityWidget()
    }
}
