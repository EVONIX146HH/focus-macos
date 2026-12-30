import SwiftUI
import WidgetKit

struct LumaEntry: TimelineEntry {
    let date: Date
    let snapshot: LumaWidgetSnapshot?

    static func sample(at date: Date = Date()) -> Self {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: date)
        let durations: [TimeInterval] = [2400, 3600, 900, 0, 4800, 1500, 1800]
        let days = durations.enumerated().compactMap { index, duration in
            calendar.date(byAdding: .day, value: index - 6, to: today).map {
                WidgetActivityDay(date: $0, duration: duration)
            }
        }
        return Self(date: date, snapshot: LumaWidgetSnapshot(
            timer: WidgetTimerState(mode: .pomodoro, phase: .focus, state: .paused, anchor: date,
                remaining: 1122, elapsed: 378, duration: 1500, project: "Luma", task: "Widget design", canControl: true),
            productivity: WidgetProductivity(day: today, days: days, sessionCount: 3, currentStreak: 3, lastActiveDay: today),
            dailyGoal: 3600, theme: .solar, appearance: .system, language: Locale.preferredLanguages.first ?? "en",
            controlToken: UUID()))
    }
}

private struct WidgetCopy {
    let language: String

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        let code = language.hasPrefix("ru") ? "ru" : "en"
        let bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: Locale(identifier: code), arguments: arguments)
    }

    func duration(_ duration: TimeInterval) -> String {
        let minutes = Int(max(0, duration) / 60)
        if minutes >= 60 {
            return minutes % 60 == 0 ? text("widget.durationWholeHours", minutes / 60)
                : text("widget.durationHours", minutes / 60, minutes % 60)
        }
        return text("widget.durationMinutes", minutes)
    }
}

private struct LumaWidgetStyle {
    let snapshot: LumaWidgetSnapshot?
    let systemDark: Bool

    var dark: Bool {
        switch snapshot?.appearance ?? .system {
        case .system: systemDark
        case .dark: true
        case .light: false
        }
    }
    var palette: LumaPalette { (snapshot?.theme ?? .solar).palette(dark: dark) }
    var copy: WidgetCopy { WidgetCopy(language: snapshot?.language ?? Locale.preferredLanguages.first ?? "en") }
    var selectedInk: Color { dark ? .black : .white }
}

struct TimerWidgetView: View {
    let entry: LumaEntry
    var previewFamily: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    private var style: LumaWidgetStyle { LumaWidgetStyle(snapshot: entry.snapshot, systemDark: colorScheme == .dark) }
    private var palette: LumaPalette { style.palette }
    private var copy: WidgetCopy { style.copy }
    private var medium: Bool { (previewFamily ?? family) == .systemMedium }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                let timer = snapshot.timer
                let expired = timer.hasExpired(at: entry.date)
                let accent = timer.phase == .focus ? palette.focus : palette.rest
                if medium {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            phaseLabel(timer, accent: accent)
                            Text(timer.project ?? copy.text("project.none"))
                                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                .privacySensitive()
                            if let task = timer.task {
                                Text(task).font(.system(size: 11)).lineLimit(1).foregroundStyle(palette.ink.opacity(0.65))
                                    .privacySensitive()
                            }
                            Spacer(minLength: 3)
                            HStack(spacing: 7) {
                                actionLink(snapshot, accent: accent, expired: expired)
                                if !expired, timer.canControl, timer.state != .ready {
                                    let action: WidgetTimerAction = timer.mode == .flow ? .finish : .skip
                                    Link(destination: WidgetRoute.control(action, snapshot.controlToken).url) {
                                        controlIcon(timer.mode == .flow ? "checkmark" : "forward.end.fill", accent: accent, primary: false)
                                    }
                                    .accessibilityLabel(copy.text(timer.mode == .flow ? "widget.finish" : "widget.skip"))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 8) {
                            Text(timer.mode == .flow ? "Flow" : "Pomodoro")
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.ink.opacity(0.65))
                            timerText(timer, expired: expired)
                                .font(.system(size: 35, weight: .semibold, design: .rounded)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.56)
                                .contentTransition(.numericText())
                                .widgetAccentable()
                            if timer.mode == .pomodoro { timerProgress(timer, accent: accent, expired: expired) }
                            Text(status(timer, expired: expired))
                                .font(.system(size: 10)).foregroundStyle(palette.ink.opacity(0.65)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .widgetURL(WidgetRoute.timer.url)
                } else {
                    VStack(spacing: 8) {
                        phaseLabel(timer, accent: accent)
                        Spacer(minLength: 0)
                        timerText(timer, expired: expired)
                            .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.55)
                            .widgetAccentable()
                        Spacer(minLength: 0)
                        controlIcon(actionSymbol(timer, expired: expired), accent: accent, primary: true)
                            .accessibilityLabel(actionLabel(timer, expired: expired))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .widgetURL(actionURL(snapshot, expired: expired))
                }
            } else {
                unavailable(symbol: "timer")
                    .widgetURL(WidgetRoute.timer.url)
            }
        }
        .foregroundStyle(palette.ink)
        .modifier(WidgetCardBackground(color: palette.background, preview: previewFamily != nil))
    }

    private func phaseLabel(_ timer: WidgetTimerState, accent: Color) -> some View {
        let key = timer.mode == .flow ? "mode.flow" : timer.phase == .focus ? "phase.focus"
            : timer.phase == .shortBreak ? "phase.shortBreak" : "phase.longBreak"
        return Label(copy.text(key), systemImage: timer.phase == .focus ? "timer" : "cup.and.saucer")
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
            .lineLimit(1).widgetAccentable()
    }

    @ViewBuilder
    private func timerText(_ timer: WidgetTimerState, expired: Bool) -> some View {
        if let start = timer.flowStart {
            Text(start, style: .timer)
        } else if let end = timer.countdownEnd, !expired {
            Text(timerInterval: end.addingTimeInterval(-max(timer.duration, timer.remaining))...end,
                 countsDown: true, showsHours: timer.duration >= 3600)
        } else {
            let seconds = Int(timer.mode == .flow ? timer.seconds(at: entry.date).rounded(.down) : timer.seconds(at: entry.date).rounded(.up))
            Text(seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                 : String(format: "%02d:%02d", seconds / 60, seconds % 60))
        }
    }

    @ViewBuilder
    private func timerProgress(_ timer: WidgetTimerState, accent: Color, expired: Bool) -> some View {
        if let end = timer.countdownEnd, !expired, timer.duration > 0 {
            ProgressView(timerInterval: end.addingTimeInterval(-timer.duration)...end, countsDown: false)
                .progressViewStyle(.linear).tint(accent)
                .labelsHidden()
        } else {
            WidgetProgressBar(value: timer.progress(at: entry.date), accent: accent, ink: palette.ink)
        }
    }

    private func status(_ timer: WidgetTimerState, expired: Bool) -> String {
        if expired { return copy.text("widget.finished") }
        if !timer.canControl { return copy.text("widget.open") }
        return copy.text("widget.state." + timer.state.rawValue)
    }

    private func actionURL(_ snapshot: LumaWidgetSnapshot, expired: Bool) -> URL {
        if expired || !snapshot.timer.canControl { return WidgetRoute.timer.url }
        return WidgetRoute.control(snapshot.timer.state == .running ? .pause : .start, snapshot.controlToken).url
    }

    private func actionSymbol(_ timer: WidgetTimerState, expired: Bool) -> String {
        expired || !timer.canControl ? "arrow.up.right" : timer.state == .running ? "pause.fill" : "play.fill"
    }

    private func actionLabel(_ timer: WidgetTimerState, expired: Bool) -> String {
        copy.text(expired || !timer.canControl ? "widget.open" : timer.state == .running ? "widget.pause" : "widget.start")
    }

    private func actionLink(_ snapshot: LumaWidgetSnapshot, accent: Color, expired: Bool) -> some View {
        Link(destination: actionURL(snapshot, expired: expired)) {
            controlIcon(actionSymbol(snapshot.timer, expired: expired), accent: accent, primary: true)
        }
        .accessibilityLabel(actionLabel(snapshot.timer, expired: expired))
    }

    private func controlIcon(_ symbol: String, accent: Color, primary: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(primary ? style.selectedInk : accent)
            .frame(width: 31, height: 29)
            .background(primary ? accent : accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 9))
            .widgetAccentable()
    }

    private func unavailable(symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(palette.focus)
            Text(copy.text("widget.open")).font(.system(size: 13, weight: .medium))
            Text(copy.text("widget.loadHint")).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProductivityWidgetView: View {
    let entry: LumaEntry
    var previewFamily: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    private var style: LumaWidgetStyle { LumaWidgetStyle(snapshot: entry.snapshot, systemDark: colorScheme == .dark) }
    private var palette: LumaPalette { style.palette }
    private var copy: WidgetCopy { style.copy }
    private let calendar = Calendar.current

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, let productivity = snapshot.productivity {
                if (previewFamily ?? family) == .systemMedium {
                    HStack(alignment: .center, spacing: 15) {
                        today(snapshot, productivity: productivity)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                stat("checkmark.circle", value: String(productivity.sessionCount(at: entry.date, calendar: calendar)),
                                     label: copy.text("widget.sessions"))
                                stat("flame", value: String(productivity.streak(at: entry.date, calendar: calendar)),
                                     label: copy.text("widget.streak"))
                            }
                            Text(copy.text("widget.lastSeven")).font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.ink.opacity(0.65))
                            weeklyChart(productivity.recentDays(at: entry.date, calendar: calendar))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    today(snapshot, productivity: productivity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "target").font(.system(size: 22)).foregroundStyle(palette.focus)
                    Text(copy.text("widget.open")).font(.system(size: 13, weight: .medium))
                    Text(copy.text("widget.loadHint")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(palette.ink)
        .widgetURL(WidgetRoute.analytics.url)
        .modifier(WidgetCardBackground(color: palette.background, preview: previewFamily != nil))
    }

    private func today(_ snapshot: LumaWidgetSnapshot, productivity: WidgetProductivity) -> some View {
        let duration = productivity.duration(at: entry.date, calendar: calendar)
        let progress = snapshot.dailyGoal > 0 ? duration / snapshot.dailyGoal : 0
        return VStack(alignment: .leading, spacing: 7) {
            Label(copy.text("widget.today"), systemImage: "target")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.focus)
                .widgetAccentable()
            Spacer(minLength: 0)
            Text(copy.duration(duration)).font(.system(size: 25, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
            if snapshot.dailyGoal > 0 {
                Text(copy.text("widget.goalTarget", copy.duration(snapshot.dailyGoal)))
                    .font(.system(size: 11)).foregroundStyle(palette.ink.opacity(0.65)).lineLimit(1)
                WidgetProgressBar(value: progress, accent: progress >= 1 ? palette.rest : palette.focus, ink: palette.ink)
                Text(copy.text("widget.goalPercent", min(100, Int(progress * 100))))
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.ink.opacity(0.7))
            } else {
                Text(copy.text("widget.goalUnset")).font(.system(size: 11)).foregroundStyle(palette.ink.opacity(0.65))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    private func stat(_ symbol: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.focus)
                .monospacedDigit().widgetAccentable()
            Text(label).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(palette.ink.opacity(0.65))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weeklyChart(_ days: [WidgetActivityDay]) -> some View {
        let maxDuration = max(1, days.map(\.duration).max() ?? 0)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(days, id: \.date) { day in
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(day.duration > 0 ? palette.focus : palette.ink.opacity(0.16))
                        .frame(height: max(3, 29 * day.duration / maxDuration))
                    Text(day.date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: copy.language))))
                        .font(.system(size: 8)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(palette.ink.opacity(0.65))
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel("\(day.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: copy.language)))), \(copy.duration(day.duration))")
            }
        }
        .frame(height: 40, alignment: .bottom)
    }
}

private struct WidgetCardBackground: ViewModifier {
    let color: Color
    let preview: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if preview {
            content.padding(14)
                .background(color, in: RoundedRectangle(cornerRadius: 20))
        } else {
            content.containerBackground(for: .widget) { color }
        }
    }
}

private struct WidgetProgressBar: View {
    let value: Double
    let accent: Color
    let ink: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.13))
                Capsule().fill(accent)
                    .frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityLabel(Text("\(Int(min(1, max(0, value)) * 100))%"))
    }
}
