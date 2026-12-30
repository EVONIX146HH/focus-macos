import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Hashable {
    case english = "en"
    case russian = "ru"
    case system

    var localization: String {
        switch self {
        case .english, .russian:
            rawValue
        case .system:
            Bundle.preferredLocalizations(from: ["en", "ru"], forPreferences: Locale.preferredLanguages).first ?? "en"
        }
    }

    var displayName: String {
        switch self {
        case .english: "English"
        case .russian: "Русский"
        case .system: "System"
        }
    }
}

@MainActor
@Observable
final class LanguageSettings {
    private static let key = "appearance.language"
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let bundles: [String: Bundle]
    @ObservationIgnored private var selectionObservers: [() -> Void] = []

    private(set) var selection: AppLanguage

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        selection = defaults?.string(forKey: Self.key).flatMap(AppLanguage.init(rawValue:)) ?? .english
        bundles = Dictionary(uniqueKeysWithValues: ["en", "ru"].compactMap { code in
            guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { return nil }
            return (code, bundle)
        })
    }

    func select(_ language: AppLanguage) {
        guard selection != language else { return }
        selection = language
        defaults?.set(language.rawValue, forKey: Self.key)
        selectionObservers.forEach { $0() }
    }

    func observeSelection(_ observer: @escaping () -> Void) {
        selectionObservers.append(observer)
    }

    func text(_ key: String) -> String {
        let bundle = bundles[selection.localization] ?? bundles["en"] ?? .main
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: selection.localization), arguments: arguments)
    }

    func duration(_ duration: TimeInterval) -> String {
        let seconds = Int(max(0, duration))
        if seconds == 0 && duration > 0 { return text("history.lessThanSecond") }
        if seconds >= 3600 {
            return text("history.duration.hours", seconds / 3600, seconds % 3600 / 60)
        }
        if seconds >= 60 {
            return text("history.duration.minutes", seconds / 60, seconds % 60)
        }
        return text("history.duration.seconds", seconds)
    }

    func analyticsAxisDuration(_ duration: TimeInterval) -> String {
        let seconds = Int(max(0, duration).rounded())
        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = seconds / 60 % 60
            return minutes == 0 ? text("analytics.axisHours", Double(hours))
                : text("analytics.axisHoursMinutes", hours, minutes)
        }
        if seconds >= 60 || seconds == 0 { return text("analytics.axisMinutes", seconds / 60) }
        return text("history.duration.seconds", seconds)
    }

    func presetSummary(_ preset: TimerPreset) -> String {
        let values = preset.intervals
        return text("preset.summary", values.focusMinutes, values.shortBreakMinutes,
                    values.longBreakMinutes, values.sessionsPerCycle)
    }

    func phase(_ phase: TimerPhase) -> String {
        switch phase {
        case .focus: text("phase.focus")
        case .shortBreak: text("phase.shortBreak")
        case .longBreak: text("phase.longBreak")
        }
    }
}
