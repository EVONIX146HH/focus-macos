import Foundation
import Observation

struct IntervalPreferences: Codable, Equatable, Sendable {
    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var sessionsPerCycle = 4

    static let minuteRange = 1...180
    static let cycleRange = 1...20

    var configuration: TimerConfiguration {
        let values = normalized
        return TimerConfiguration(
            focusDuration: Double(values.focusMinutes * 60),
            shortBreakDuration: Double(values.shortBreakMinutes * 60),
            longBreakDuration: Double(values.longBreakMinutes * 60),
            focusSessionsPerCycle: values.sessionsPerCycle
        )
    }

    var normalized: Self {
        func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
            min(range.upperBound, max(range.lowerBound, value))
        }
        return Self(
            focusMinutes: clamp(focusMinutes, to: Self.minuteRange),
            shortBreakMinutes: clamp(shortBreakMinutes, to: Self.minuteRange),
            longBreakMinutes: clamp(longBreakMinutes, to: Self.minuteRange),
            sessionsPerCycle: clamp(sessionsPerCycle, to: Self.cycleRange)
        )
    }
}

struct TimerPreset: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    var intervals: IntervalPreferences

    static let builtIns = [
        TimerPreset(id: "classic", name: "25 / 5", intervals: IntervalPreferences()),
        TimerPreset(id: "extended", name: "50 / 10", intervals: IntervalPreferences(
            focusMinutes: 50, shortBreakMinutes: 10, longBreakMinutes: 20, sessionsPerCycle: 3
        )),
        TimerPreset(id: "deep", name: "90 / 20", intervals: IntervalPreferences(
            focusMinutes: 90, shortBreakMinutes: 20, longBreakMinutes: 30, sessionsPerCycle: 2
        ))
    ]
}

struct NotificationPreferences: Codable, Equatable, Sendable {
    var enabled = false
    var focusFinished = true
    var breakFinished = true
    // Independent local completion alert, including when banners are disabled.
    var sound = true

    func includes(_ phase: TimerPhase) -> Bool {
        enabled && (phase == .focus ? focusFinished : breakFinished)
    }
}

enum ShortcutAction: String, Codable, Hashable, CaseIterable, Sendable {
    case toggle, reset, skip, openMenu, analytics, settings

    var localizationKey: String { "settings.shortcut." + rawValue }

    var registrationID: UInt32 {
        switch self {
        case .toggle: 1
        case .reset: 2
        case .skip: 3
        case .openMenu: 4
        case .analytics: 5
        case .settings: 6
        }
    }
}

struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt32
    static let control = Self(rawValue: 1 << 0)
    static let option = Self(rawValue: 1 << 1)
    static let shift = Self(rawValue: 1 << 2)
    static let command = Self(rawValue: 1 << 3)

    var display: String {
        [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { contains($0.0) }
            .map(\.1)
            .joined()
    }
}

struct KeyShortcut: Codable, Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: ShortcutModifiers
    let keyLabel: String

    var display: String { modifiers.display + keyLabel }
    var isValid: Bool {
        keyCode <= 127 && modifiers.rawValue & ~UInt32(15) == 0 &&
        !modifiers.intersection([.control, .option, .command]).isEmpty && !keyLabel.isEmpty
    }

    func matches(_ other: Self) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

enum LumaTheme: String, Codable, Hashable, CaseIterable, Sendable {
    case solar, prism, beam
    var title: String { rawValue.capitalized }
    var iconResource: String { self == .solar ? "Focus" : "Luma-" + title }
}

enum LumaAppearance: String, Codable, Hashable, CaseIterable, Sendable {
    case system, light, dark
    var localizationKey: String { "settings.appearance." + rawValue }
}

struct FocusPreferences: Codable, Equatable, Sendable {
    var dailyGoalMinutes = 0
    var weeklyGoalMinutes = 0
    var intervals = IntervalPreferences()
    var customPresets: [TimerPreset] = []
    var selectedPresetID: String? = nil
    var notifications = NotificationPreferences()
    var shortcuts: [ShortcutAction: KeyShortcut] = [:]
    var theme: LumaTheme = .solar
    var appearance: LumaAppearance = .system

    init() {}

    var presets: [TimerPreset] { TimerPreset.builtIns + customPresets }

    var activePreset: TimerPreset? {
        if let selectedPresetID,
           let selected = presets.first(where: { $0.id == selectedPresetID && $0.intervals == intervals }) {
            return selected
        }
        return presets.first { $0.intervals == intervals }
    }

    private enum CodingKeys: String, CodingKey {
        case intervals, notifications, shortcuts, theme, appearance, dailyGoalMinutes, weeklyGoalMinutes
        case customPresets, selectedPresetID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        dailyGoalMinutes = try values.decodeIfPresent(Int.self, forKey: .dailyGoalMinutes) ?? 0
        weeklyGoalMinutes = try values.decodeIfPresent(Int.self, forKey: .weeklyGoalMinutes) ?? 0
        intervals = try values.decodeIfPresent(IntervalPreferences.self, forKey: .intervals) ?? IntervalPreferences()
        customPresets = (try? values.decode([TimerPreset].self, forKey: .customPresets)) ?? []
        selectedPresetID = try? values.decode(String.self, forKey: .selectedPresetID)
        notifications = try values.decodeIfPresent(NotificationPreferences.self, forKey: .notifications) ?? NotificationPreferences()
        shortcuts = try values.decodeIfPresent([ShortcutAction: KeyShortcut].self, forKey: .shortcuts) ?? [:]
        theme = (try? values.decode(LumaTheme.self, forKey: .theme)) ?? .solar
        appearance = (try? values.decode(LumaAppearance.self, forKey: .appearance)) ?? .system
    }

    var normalized: Self {
        var result = self
        result.intervals = intervals.normalized
        var seen = Set(TimerPreset.builtIns.map(\.id))
        result.customPresets = customPresets.compactMap { preset in
            var preset = preset
            preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !preset.name.isEmpty, !preset.id.isEmpty, seen.insert(preset.id).inserted else { return nil }
            preset.intervals = preset.intervals.normalized
            return preset
        }
        if let selectedID = result.selectedPresetID,
           !result.presets.contains(where: { $0.id == selectedID && $0.intervals == result.intervals }) {
            result.selectedPresetID = nil
        }
        result.dailyGoalMinutes = min(1440, max(0, dailyGoalMinutes))
        result.weeklyGoalMinutes = min(10080, max(0, weeklyGoalMinutes))
        for action in ShortcutAction.allCases {
            guard let shortcut = result.shortcuts[action], shortcut.isValid else {
                result.shortcuts.removeValue(forKey: action)
                continue
            }
            if ShortcutAction.allCases.prefix(while: { $0 != action }).contains(where: {
                result.shortcuts[$0]?.matches(shortcut) == true
            }) {
                result.shortcuts.removeValue(forKey: action)
            }
        }
        return result
    }
}

@MainActor
@Observable
final class PreferencesStore {
    private static let key = "focus.preferences.v1"
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored var onChange: ((FocusPreferences, FocusPreferences) -> Void)?

    private(set) var value: FocusPreferences

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        value = (defaults?.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(FocusPreferences.self, from: $0) }
            ?? FocusPreferences()).normalized
    }

    func applyPreset(_ id: String) {
        guard let preset = value.presets.first(where: { $0.id == id }) else { return }
        update {
            $0.intervals = preset.intervals
            $0.selectedPresetID = preset.id
        }
    }

    @discardableResult
    func savePreset(id: String? = nil, name: String, intervals: IntervalPreferences) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let preset = TimerPreset(id: id ?? UUID().uuidString, name: name, intervals: intervals.normalized)
        if let id {
            guard let index = value.customPresets.firstIndex(where: { $0.id == id }) else { return false }
            let isActive = value.activePreset?.id == id
            update {
                $0.customPresets[index] = preset
                if isActive {
                    $0.intervals = preset.intervals
                    $0.selectedPresetID = preset.id
                }
            }
        } else {
            update {
                $0.customPresets.append(preset)
                $0.intervals = preset.intervals
                $0.selectedPresetID = preset.id
            }
        }
        return true
    }

    func removePreset(_ id: String) {
        guard value.customPresets.contains(where: { $0.id == id }) else { return }
        update {
            $0.customPresets.removeAll { $0.id == id }
            if $0.selectedPresetID == id { $0.selectedPresetID = nil }
        }
    }

    func update(_ change: (inout FocusPreferences) -> Void) {
        let old = value
        var next = old
        change(&next)
        next = next.normalized
        guard next != old else { return }
        value = next
        if let data = try? JSONEncoder().encode(next) {
            defaults?.set(data, forKey: Self.key)
        }
        onChange?(old, next)
    }
}
