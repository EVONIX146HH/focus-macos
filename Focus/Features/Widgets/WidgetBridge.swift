import Foundation
import Observation
import OSLog
import WidgetKit

@MainActor
@Observable
final class WidgetBridge {
    private(set) var previewSnapshot: LumaWidgetSnapshot?
    private let timer: TimerController
    private let preferences: PreferencesStore
    private let language: LanguageSettings
    private let snapshotURL: URL
    private let reloadTimeline: (String) -> Void
    private var lastPublished: LumaWidgetSnapshot?
    private var activity: WidgetProductivity?
    private var activityRevision: Int?
    private var activityCalendar: Calendar?
    private var dayTimer: Timer?
    private var scheduled = false
    private let logger = Logger(subsystem: "io.github.ch3rusha.focus", category: "widgets")

    init(timer: TimerController, preferences: PreferencesStore, language: LanguageSettings,
         snapshotURL: URL = WidgetSnapshotStore.file, schedulesDayRefresh: Bool = true,
         reloadTimeline: @escaping (String) -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: $0) }) {
        self.timer = timer
        self.preferences = preferences
        self.language = language
        self.snapshotURL = snapshotURL
        self.reloadTimeline = reloadTimeline
        lastPublished = WidgetSnapshotStore.read(from: snapshotURL)
        observe()
        publish(force: true)
        if schedulesDayRefresh { scheduleMidnight() }
    }

    // Observe transitions and metadata, not the one-second timer display.
    private func observe() {
        withObservationTracking {
            _ = timer.presentation
            _ = timer.selectedProjectID
            _ = timer.selectedTaskID
            _ = timer.projects
            _ = timer.tasks
            _ = timer.analyticsRevision
            _ = timer.hasPendingSave
            _ = preferences.value
            _ = language.selection
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observe()
                guard !self.scheduled else { return }
                self.scheduled = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.scheduled = false
                    self.publish()
                }
            }
        }
    }

    private func scheduleMidnight() {
        dayTimer?.invalidate()
        let calendar = Calendar.current
        guard let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) else { return }
        let task = Timer(fire: midnight, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.publish(force: true)
                self?.scheduleMidnight()
            }
        }
        dayTimer = task
        RunLoop.main.add(task, forMode: .common)
    }

    func clockChanged() {
        publish(force: true)
        scheduleMidnight()
    }

    func publish(force: Bool = false) {
        let now = Date()
        let calendar = Calendar.current
        let state = timer.widgetState(at: now)
        let old = lastPublished
        let token = old.flatMap { $0.timer.matchesControlState(state) ? $0.controlToken : nil } ?? UUID()
        if activityRevision != timer.analyticsRevision || activityCalendar != calendar || activity?.day != calendar.startOfDay(for: now) {
            do {
                let totals = try timer.dailyFocusTotals(filter: .all, calendar: calendar)
                let today = calendar.startOfDay(for: now)
                let range = AnalyticsService.interval(for: .day, anchor: now, calendar: calendar)
                let segments = try timer.analyticsSegments(in: range)
                let report = AnalyticsService.report(segments: segments, period: .day, anchor: now,
                                                     filter: .all, calendar: calendar, now: now)
                let streak = AnalyticsService.streak(dailyTotals: totals, threshold: 0, calendar: calendar, now: now)
                let days = (-6...0).compactMap { offset -> WidgetActivityDay? in
                    guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
                    return WidgetActivityDay(date: date, duration: totals[date, default: 0])
                }
                activity = WidgetProductivity(day: today, days: days, sessionCount: report.sessionCount,
                    currentStreak: streak.current, lastActiveDay: totals.filter { $0.key <= today && $0.value > 0 }.keys.max())
                activityRevision = timer.analyticsRevision
                activityCalendar = calendar
            } catch {
                logger.error("Widget activity unavailable: \(error.localizedDescription, privacy: .private)")
                activity = nil
            }
        }
        let snapshot = LumaWidgetSnapshot(timer: state, productivity: activity,
            dailyGoal: Double(preferences.value.dailyGoalMinutes * 60), theme: preferences.value.theme,
            appearance: preferences.value.appearance, language: language.selection.localization, controlToken: token)
        previewSnapshot = snapshot
        let timerChanged = old?.timer.matchesControlState(state) != true
            || old?.theme != snapshot.theme || old?.appearance != snapshot.appearance || old?.language != snapshot.language
        let productivityChanged = old?.productivity != snapshot.productivity || old?.dailyGoal != snapshot.dailyGoal
            || old?.theme != snapshot.theme || old?.appearance != snapshot.appearance || old?.language != snapshot.language
        guard force || timerChanged || productivityChanged else { return }
        do {
            try WidgetSnapshotStore.write(snapshot, to: snapshotURL)
            lastPublished = snapshot
            if force || timerChanged { reloadTimeline("Luma.Timer") }
            if force || productivityChanged { reloadTimeline("Luma.Productivity") }
        } catch {
            logger.error("Widget snapshot could not be saved: \(error.localizedDescription, privacy: .private)")
        }
    }

    func perform(_ action: WidgetTimerAction, token: UUID) {
        timer.refresh()
        let current = timer.widgetState(at: Date())
        guard let published = lastPublished, published.controlToken == token,
              published.timer.matchesControlState(current), current.permits(action, at: Date()) else {
            publish(force: true)
            return
        }
        switch action {
        case .start, .pause: timer.toggle()
        case .skip: timer.skip()
        case .finish: timer.finishFlow()
        }
        publish(force: true)
    }
}
