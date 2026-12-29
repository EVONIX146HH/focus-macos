import AppKit
import SwiftUI

struct SettingsView: View {
    let preferences: PreferencesStore
    let language: LanguageSettings
    let notifications: NotificationService
    let loginItem: LoginItemService
    let hotKeys: GlobalHotKeys

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    @State private var tab: SettingsTab = .general
    @State private var shortcutError: ShortcutAssignmentResult?
    @State private var presetEditor: PresetEditorSelection?
    @State private var deletingPreset: TimerPreset?

    private enum SettingsTab: String, Hashable {
        case general, timer, goals, notifications, shortcuts
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(language.text("settings.title"), selection: $tab) {
                Text(language.text("settings.general")).tag(SettingsTab.general)
                Text(language.text("settings.timer")).tag(SettingsTab.timer)
                Text(language.text("settings.goals")).tag(SettingsTab.goals)
                Text(language.text("settings.notifications")).tag(SettingsTab.notifications)
                Text(language.text("settings.shortcuts")).tag(SettingsTab.shortcuts)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            Group {
                switch tab {
                case .general: general
                case .timer: timer
                case .goals: goals
                case .notifications: notificationSettings
                case .shortcuts: shortcuts
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [palette.background, palette.sidebar], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .foregroundStyle(palette.ink)
        .toggleStyle(.switch)
        .labeledContentStyle(LumaLabelStyle())
        .onDisappear { hotKeys.resumeAfterRecording() }
        .onAppear {
            refreshSystemSettings()
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--benchmark-settings"),
               let index = arguments.firstIndex(of: "--benchmark-settings-tab"),
               arguments.indices.contains(index + 1), let selected = SettingsTab(rawValue: arguments[index + 1]) {
                tab = selected
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemSettings()
        }
        .onChange(of: tab) { _, next in
            if next != .shortcuts { hotKeys.resumeAfterRecording() }
        }
        .sheet(item: $presetEditor) { selection in
            PresetEditor(preferences: preferences, language: language, preset: selection.preset)
        }
        .alert(language.text("preset.delete.title"), isPresented: Binding(
            get: { deletingPreset != nil },
            set: { if !$0 { deletingPreset = nil } }
        ), presenting: deletingPreset) { preset in
            Button(language.text("preset.delete"), role: .destructive) { preferences.removePreset(preset.id) }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: { preset in
            Text(language.text("preset.delete.detail", preset.name))
        }
    }

    private var general: some View {
        SettingsPage {
            SettingsPanel(language.text("settings.appearance")) {
                LabeledContent(language.text("settings.theme")) {
                    HStack(spacing: 8) {
                        ForEach(LumaTheme.allCases, id: \.self) { theme in
                            Button {
                                preferences.update { $0.theme = theme }
                            } label: {
                                ThemePreview(theme: theme)
                                    .padding(7)
                                    .background(preferences.value.theme == theme ? palette.focus.opacity(0.16) : palette.ink.opacity(0.055),
                                                in: RoundedRectangle(cornerRadius: 9))
                                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(preferences.value.theme == theme ? palette.focus : palette.border, lineWidth: 1.5) }
                                    .foregroundStyle(preferences.value.theme == theme ? palette.focus : palette.ink)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(theme.title)
                            .accessibilityAddTraits(preferences.value.theme == theme ? .isSelected : [])
                        }
                    }
                }
                LabeledContent(language.text("settings.appearance.mode")) {
                    Picker("", selection: binding(\.appearance)) {
                        ForEach(LumaAppearance.allCases, id: \.self) { item in
                            Text(language.text(item.localizationKey)).tag(item)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(language.text("settings.appearance.mode"))
                }
                LabeledContent(language.text("language.title")) {
                    Picker("", selection: Binding(
                        get: { language.selection },
                        set: { language.select($0) }
                    )) {
                        ForEach(AppLanguage.allCases, id: \.self) { item in
                            Text(item == .system ? language.text("language.system") : item.displayName)
                                .tag(item)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(language.text("language.title"))
                }
                LabeledContent(language.text("settings.menuBar"), value: language.text("settings.menuBar.on"))
                Text(language.text("settings.menuBar.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(language.text("settings.dock.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SettingsPanel(language.text("settings.startup")) {
                Toggle(language.text("settings.login.toggle"), isOn: Binding(
                    get: { loginItem.isRegistered },
                    set: { loginItem.setEnabled($0) }
                ))
                .disabled(!loginItem.canConfigure)
                LabeledContent(language.text("settings.status"), value: loginStatus)
                Text(language.text("settings.login.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if loginItem.failed {
                    Text(language.text("settings.login.error")).foregroundStyle(.red).font(.caption)
                }
                if loginItem.state == .requiresApproval || loginItem.failed || loginItem.state == .unavailable {
                    Button(language.text("settings.login.openSystem")) { loginItem.openSystemSettings() }
                        .disabled(!loginItem.canConfigure)
                }
            }
        }
    }

    private var loginStatus: String {
        switch loginItem.state {
        case .disabled: language.text("settings.login.disabled")
        case .enabled: language.text("settings.login.enabled")
        case .requiresApproval: language.text("settings.login.approval")
        case .unavailable: language.text("settings.login.unavailable")
        }
    }

    private var timer: some View {
        SettingsPage {
            SettingsPanel(language.text("preset.section")) {
                LabeledContent(language.text("preset.current")) {
                    TimerPresetPicker(preferences: preferences, language: language, maxLabelWidth: 220)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(preferences.value.customPresets) { preset in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.name).font(.body.weight(.medium)).lineLimit(1)
                            Text(language.presetSummary(preset)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            presetEditor = PresetEditorSelection(preset: preset)
                        } label: { Image(systemName: "pencil") }
                        .help(language.text("preset.edit"))
                        .accessibilityLabel(language.text("preset.edit"))
                        Button {
                            deletingPreset = preset
                        } label: { Image(systemName: "trash") }
                        .help(language.text("preset.delete"))
                        .accessibilityLabel(language.text("preset.delete"))
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    presetEditor = PresetEditorSelection(preset: nil)
                } label: {
                    Label(language.text("preset.new"), systemImage: "plus")
                }
            }
            SettingsPanel(language.text("settings.intervals")) {
                numberRow("phase.focus", binding: binding(\.intervals.focusMinutes),
                          range: IntervalPreferences.minuteRange, unit: "settings.minutes")
                numberRow("phase.shortBreak", binding: binding(\.intervals.shortBreakMinutes),
                          range: IntervalPreferences.minuteRange, unit: "settings.minutes")
                numberRow("phase.longBreak", binding: binding(\.intervals.longBreakMinutes),
                          range: IntervalPreferences.minuteRange, unit: "settings.minutes")
            }
            SettingsPanel(language.text("settings.cycle")) {
                numberRow("settings.cycle.count", binding: binding(\.intervals.sessionsPerCycle),
                          range: IntervalPreferences.cycleRange, unit: nil)
                Text(language.text("settings.intervals.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(language.text("settings.timer.defaults")) {
                    preferences.applyPreset(TimerPreset.builtIns[0].id)
                }
            }
        }
    }

    private var goals: some View {
        SettingsPage {
            SettingsPanel(language.text("settings.goals")) {
                numberRow("goals.daily", binding: binding(\.dailyGoalMinutes),
                          range: 0...1440, unit: "settings.minutes")
                numberRow("goals.weekly", binding: binding(\.weeklyGoalMinutes),
                          range: 0...10080, unit: "settings.minutes")
                Text(language.text("goals.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func numberRow(
        _ title: String, binding: Binding<Int>, range: ClosedRange<Int>, unit: String?
    ) -> some View {
        SettingsNumberRow(language: language, title: title, value: binding, range: range, unit: unit)
    }

    private var notificationSettings: some View {
        SettingsPage {
            SettingsPanel(language.text("settings.notifications")) {
                Toggle(language.text("settings.notification.enable"), isOn: Binding(
                    get: { preferences.value.notifications.enabled },
                    set: { enabled in
                        preferences.update { $0.notifications.enabled = enabled }
                        if enabled { notifications.requestPermission() }
                    }
                ))
                .disabled(!notifications.canConfigure)

                Toggle(language.text("settings.notification.focus"), isOn: binding(\.notifications.focusFinished))
                    .disabled(!preferences.value.notifications.enabled)
                Toggle(language.text("settings.notification.break"), isOn: binding(\.notifications.breakFinished))
                    .disabled(!preferences.value.notifications.enabled)
                LabeledContent(language.text("settings.status"), value: notificationStatus)

                if notifications.permission == .denied {
                    Text(language.text("settings.notification.denied.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if notifications.failed {
                    Text(language.text("settings.notification.error")).font(.caption).foregroundStyle(.red)
                }
                if preferences.value.notifications.enabled && notifications.permission == .notDetermined {
                    Button(language.text("settings.notification.request")) { notifications.requestPermission() }
                        .disabled(!notifications.canConfigure)
                }
                Button(language.text("settings.notification.test")) {
                    notifications.test(preferences: preferences.value.notifications, language: language)
                }
                .disabled(!preferences.value.notifications.enabled || notifications.permission != .authorized)
            }
            SettingsPanel(language.text("settings.sound.section")) {
                Toggle(language.text("settings.notification.sound"), isOn: binding(\.notifications.sound))
                Text(language.text("settings.sound.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(language.text("settings.sound.testFocus")) { notifications.playCompletionSound(for: .focus) }
                    Button(language.text("settings.sound.testBreak")) { notifications.playCompletionSound(for: .shortBreak) }
                }
                .disabled(!notifications.canConfigure)
            }
        }
    }

    private var notificationStatus: String {
        switch notifications.permission {
        case .unknown: language.text("settings.notification.unknown")
        case .notDetermined: language.text("settings.notification.notDetermined")
        case .authorized: language.text("settings.notification.authorized")
        case .denied: language.text("settings.notification.denied")
        }
    }

    private var shortcuts: some View {
        SettingsPage {
            SettingsPanel(language.text("settings.shortcuts")) {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    LabeledContent(language.text(action.localizationKey)) {
                        HStack(spacing: 8) {
                            if hotKeys.unavailable.contains(action) {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                                    .help(language.text("settings.shortcut.unavailable"))
                            }
                            let recorder = ShortcutRecorder(
                                shortcut: preferences.value.shortcuts[action],
                                language: language,
                                onBegin: {
                                    shortcutError = nil
                                    hotKeys.suspendForRecording()
                                },
                                onEnd: { hotKeys.resumeAfterRecording() },
                                onRecord: { shortcut in
                                    let result = hotKeys.assign(shortcut, to: action, preferences: preferences)
                                    shortcutError = result == .success ? nil : result
                                },
                                onInvalid: { shortcutError = .invalid }
                            )
                            recorder.frame(width: recorder.preferredWidth, height: 28)
                            Button {
                                let result = hotKeys.assign(nil, to: action, preferences: preferences)
                                shortcutError = result == .success ? nil : result
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(language.text("settings.shortcut.clear"))
                            .disabled(preferences.value.shortcuts[action] == nil)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                Text(language.text("settings.shortcut.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let shortcutError {
                    Text(shortcutErrorText(shortcutError))
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func shortcutErrorText(_ result: ShortcutAssignmentResult) -> String {
        switch result {
        case .invalid: language.text("settings.shortcut.invalid")
        case .duplicate: language.text("settings.shortcut.duplicate")
        case .unavailable: language.text("settings.shortcut.unavailable")
        case .success: ""
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<FocusPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { preferences.value[keyPath: keyPath] },
            set: { value in preferences.update { $0[keyPath: keyPath] = value } }
        )
    }

    private func refreshSystemSettings() {
        loginItem.refresh()
        notifications.refresh()
    }
}


private struct PresetEditorSelection: Identifiable {
    let id = UUID()
    let preset: TimerPreset?
}

private struct PresetEditor: View {
    let preferences: PreferencesStore
    let language: LanguageSettings
    let preset: TimerPreset?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var name: String
    @State private var intervals: IntervalPreferences

    init(preferences: PreferencesStore, language: LanguageSettings, preset: TimerPreset?) {
        self.preferences = preferences
        self.language = language
        self.preset = preset
        _name = State(initialValue: preset?.name ?? "")
        _intervals = State(initialValue: preset?.intervals ?? preferences.value.intervals)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(language.text(preset == nil ? "preset.editor.new" : "preset.edit"))
                .font(.title2.weight(.semibold))
            SettingsPanel(nil) {
                LabeledContent(language.text("preset.name")) {
                    TextField("", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 235)
                        .accessibilityLabel(language.text("preset.name"))
                }
                intervalRow("phase.focus", keyPath: \.focusMinutes)
                intervalRow("phase.shortBreak", keyPath: \.shortBreakMinutes)
                intervalRow("phase.longBreak", keyPath: \.longBreakMinutes)
                SettingsNumberRow(language: language, title: "settings.cycle.count",
                                  value: binding(\.sessionsPerCycle), range: IntervalPreferences.cycleRange, unit: nil)
            }
            HStack {
                Spacer()
                Button(language.text("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(language.text("project.save")) {
                    if preferences.savePreset(id: preset?.id, name: name, intervals: intervals) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 465)
        .background(theme.palette(dark: colorScheme == .dark).background)
        .labeledContentStyle(LumaLabelStyle())
    }

    private func intervalRow(_ title: String, keyPath: WritableKeyPath<IntervalPreferences, Int>) -> some View {
        SettingsNumberRow(language: language, title: title, value: binding(keyPath),
                          range: IntervalPreferences.minuteRange, unit: "settings.minutes")
    }

    private func binding(_ keyPath: WritableKeyPath<IntervalPreferences, Int>) -> Binding<Int> {
        Binding(get: { intervals[keyPath: keyPath] }, set: { value in
            intervals[keyPath: keyPath] = value
            intervals = intervals.normalized
        })
    }
}

private struct SettingsNumberRow: View {
    let language: LanguageSettings
    let title: String
    let value: Binding<Int>
    let range: ClosedRange<Int>
    let unit: String?

    var body: some View {
        LabeledContent(language.text(title)) {
            HStack(spacing: 8) {
                TextField("", value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 56)
                    .accessibilityLabel(language.text(title))
                if let unit {
                    Text(language.text(unit)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize()
                }
                Stepper(value: value, in: range) { EmptyView() }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(language.text(title))
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// The settings page uses the same opaque theme surfaces as Crystal analytics.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                content
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 24)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
    }
}

private struct SettingsPanel<Content: View>: View {
    let title: String?
    let content: Content
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    init(_ title: String?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 2)
            }
            Group(subviews: content) { rows in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(palette.border).frame(height: 1)
                        }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 11)
                    }
                }
                .padding(.horizontal, 15)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border, lineWidth: 1)
                }
            }
        }
    }
}
