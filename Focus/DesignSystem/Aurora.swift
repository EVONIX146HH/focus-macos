import SwiftUI

struct AuroraBackground: View {
    let phase: TimerPhase
    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.lumaTheme) private var theme

    private var colors: [Color] { theme.palette(dark: colorScheme == .dark).timerColors(for: phase) }

    var body: some View {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                RadialGradient(
                    colors: [theme.palette(dark: colorScheme == .dark).accent(for: phase).opacity(0.12), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 420
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

struct TimerModeSelector: View {
    let timer: TimerController
    let language: LanguageSettings

    var body: some View {
        Picker(language.text("mode.selector"), selection: Binding(
            get: { timer.presentation.mode },
            set: { timer.selectMode($0) }
        )) {
            ForEach(TimerMode.allCases, id: \.self) { mode in
                Text(language.text(mode.localizationKey)).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 228)
        .disabled(timer.presentation.state != .ready || timer.hasPendingSave)
    }
}

struct TimerPresetPicker: View {
    let preferences: PreferencesStore
    let language: LanguageSettings
    var maxLabelWidth: CGFloat = 145
    var inline = false

    private var activePreset: TimerPreset? { preferences.value.activePreset }
    private var currentName: String { activePreset?.name ?? language.text("preset.custom") }

    var body: some View {
        if inline { menu.tint(.secondary) }
        else { menu }
    }

    private var menu: some View {
        Menu {
            ForEach(TimerPreset.builtIns) { preset in
                presetButton(preset, builtIn: true)
            }
            if !preferences.value.customPresets.isEmpty {
                Divider()
                ForEach(preferences.value.customPresets) { preset in
                    presetButton(preset, builtIn: false)
                }
            }
        } label: {
            Group {
                if inline {
                    Text(currentName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Label(currentName, systemImage: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: maxLabelWidth)
        .accessibilityLabel(language.text("preset.current"))
        .accessibilityValue(currentName)
        .help(language.text("preset.current"))
    }

    private func presetButton(_ preset: TimerPreset, builtIn: Bool) -> some View {
        let summary = language.presetSummary(preset)
        let title = builtIn ? summary : "\(preset.name) · \(summary)"
        return Button {
            preferences.applyPreset(preset.id)
        } label: {
            if activePreset?.id == preset.id { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
}

struct TimerReadout: View {
    let timer: TimerController
    let language: LanguageSettings
    let fontSize: CGFloat
    var showsCaption = false
    var presetPreferences: PreferencesStore? = nil
    private var caption: String {
        let presentation = timer.presentation
        switch presentation.state {
        case .paused: return language.text("phase.paused")
        case .running: return presentation.mode == .flow ? language.text("flow.elapsed") : language.phase(presentation.phase)
        case .ready: return presentation.mode == .flow
            ? language.text("flow.elapsed")
            : language.text("timer.duration", presentation.durationSeconds / 60)
        }
    }

    var body: some View {
        let timeText = timer.snapshot.timeText
        VStack(spacing: 4) {
            Text(timeText)
                .font(.system(size: fontSize, weight: .light))
                .monospacedDigit()
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .accessibilityLabel(language.text(timer.presentation.mode == .flow ? "flow.elapsed" : "timer.remaining"))
                .accessibilityValue(timeText)
            if showsCaption {
                if timer.presentation.state == .ready, timer.presentation.mode == .pomodoro,
                   let presetPreferences {
                    TimerPresetPicker(preferences: presetPreferences, language: language, inline: true)
                        .disabled(timer.hasPendingSave)
                } else {
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }

    }
}

struct TimerProgress: View {
    let timer: TimerController
    let language: LanguageSettings
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        let progress = min(1, max(0, timer.snapshot.progress))
        GeometryReader { geometry in
            Capsule().fill(palette.ink.opacity(0.15))
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.accent(for: timer.presentation.phase))
                        .frame(width: geometry.size.width * progress)
                }
        }
        .frame(height: 5)
        .accessibilityLabel(language.text("timer.progress"))
        .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct TimerControls: View {
    let timer: TimerController
    let language: LanguageSettings
    var prominent = false
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    private var isFlow: Bool { timer.presentation.mode == .flow }

    private var toggleLabel: String {
        switch timer.presentation.state {
        case .ready: language.text("timer.start")
        case .running: language.text("timer.pause")
        case .paused: language.text("timer.resume")
        }
    }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if !isFlow {
                    Button(action: timer.reset) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(palette.ink)
                            .frame(width: 46, height: 37)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(palette.ink.opacity(0.08)).interactive(), in: .capsule)
                    .accessibilityLabel(language.text("timer.reset"))
                    .help(language.text("timer.reset"))
                }

                Button(action: timer.toggle) {
                    Image(systemName: timer.presentation.state == .running ? "pause.fill" : "play.fill")
                        .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.82) : Color.white)
                        .frame(width: prominent ? 86 : 62, height: prominent ? 43 : 39)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background(palette.accent(for: timer.presentation.phase), in: Capsule())
                .accessibilityLabel(toggleLabel)
                .help(toggleLabel)

                Button(action: timer.skip) {
                    Image(systemName: isFlow ? "stop.fill" : "forward.end.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 46, height: 37)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(palette.ink.opacity(0.08)).interactive(), in: .capsule)
                .accessibilityLabel(language.text(isFlow ? "flow.finish" : "timer.skip"))
                .help(language.text(isFlow ? "flow.finish" : "timer.skip"))
                .disabled(isFlow && timer.presentation.state == .ready)
                .opacity(isFlow && timer.presentation.state == .ready ? 0.4 : 1)
            }
            .controlSize(.large)
        }
    }
}

struct TimerCycleIndicator: View {
    let presentation: TimerPresentation
    let language: LanguageSettings
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var accent: Color { theme.palette(dark: colorScheme == .dark).accent(for: presentation.phase) }
    private var inactive: Color { theme.palette(dark: colorScheme == .dark).ink.opacity(0.25) }

    var body: some View {
        HStack(spacing: 6) {
            if presentation.focusSessionsPerCycle <= 8 {
                ForEach(0..<presentation.focusSessionsPerCycle, id: \.self) { index in
                    Circle()
                        .fill(index < presentation.completedFocusSessions ? accent : inactive)
                        .frame(width: 7, height: 7)
                }
            } else {
                Capsule()
                    .fill(inactive)
                    .frame(width: 66, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(accent)
                            .frame(width: 66 * CGFloat(presentation.completedFocusSessions) / CGFloat(presentation.focusSessionsPerCycle))
                    }
            }
            Text(language.text("timer.cycle", presentation.completedFocusSessions, presentation.focusSessionsPerCycle))
                .font(.caption)
                .padding(.leading, 3)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.text("timer.cycle.accessibility", presentation.completedFocusSessions, presentation.focusSessionsPerCycle))
    }
}

struct LanguageMenu: View {
    let language: LanguageSettings

    var body: some View {
        Menu {
            ForEach(AppLanguage.allCases, id: \.self) { option in
                Button {
                    language.select(option)
                } label: {
                    let name = option == .system ? language.text("language.system") : option.displayName
                    if language.selection == option {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
        } label: {
            Image(systemName: "globe")
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .accessibilityLabel(language.text("language.title"))
        .help(language.text("language.title"))
    }
}
