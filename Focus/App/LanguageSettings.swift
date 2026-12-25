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
    @ObservationIgnored var onSelectionChange: (() -> Void)?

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
        onSelectionChange?()
    }

    func text(_ key: String) -> String {
        let bundle = bundles[selection.localization] ?? bundles["en"] ?? .main
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func text(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: selection.localization), arguments: arguments)
    }

    func phase(_ phase: TimerPhase) -> String {
        switch phase {
        case .focus: text("phase.focus")
        case .shortBreak: text("phase.shortBreak")
        case .longBreak: text("phase.longBreak")
        }
    }
}
