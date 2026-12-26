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
                    colors: [theme.palette(dark: colorScheme == .dark).accent(for: phase).opacity(theme == .beam ? 0.02 : 0.12), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 420
                )
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

struct TimerReadout: View {
    let timer: TimerController
    let language: LanguageSettings
    let fontSize: CGFloat
    var showsCaption = false
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let timeText = timer.snapshot.timeText
        VStack(spacing: 4) {
            Text(timeText)
                .font(.system(size: fontSize, weight: .light))
                .monospacedDigit()
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .accessibilityLabel(language.text("timer.remaining"))
                .accessibilityValue(timeText)
            if showsCaption {
                Text(timer.presentation.state == .paused
                     ? language.text("phase.paused")
                     : language.text("timer.duration", timer.presentation.durationSeconds / 60))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, theme == .prism ? 12 : 0)
        .overlay {
            if theme == .prism && showsCaption {
                Capsule().trim(from: 0.05, to: 0.78)
                    .stroke(theme.palette(dark: colorScheme == .dark).accent(for: timer.presentation.phase).opacity(0.35), lineWidth: 1)
                    .padding(.horizontal, -9)
                    .allowsHitTesting(false)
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
        ProgressView(value: timer.snapshot.progress)
            .tint(theme.palette(dark: colorScheme == .dark).accent(for: timer.presentation.phase))
            .accessibilityLabel(language.text("timer.progress"))
    }
}

struct TimerControls: View {
    let timer: TimerController
    let language: LanguageSettings
    var prominent = false
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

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
                Button(action: timer.reset) {
                    Image(systemName: "arrow.counterclockwise")
                        .foregroundStyle(palette.ink)
                        .frame(width: 46, height: 37)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(palette.ink.opacity(0.08)).interactive(), in: .capsule)
                .accessibilityLabel(language.text("timer.reset"))
                .help(language.text("timer.reset"))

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
                    Image(systemName: "forward.end.fill")
                        .foregroundStyle(palette.ink)
                        .frame(width: 46, height: 37)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(palette.ink.opacity(0.08)).interactive(), in: .capsule)
                .accessibilityLabel(language.text("timer.skip"))
                .help(language.text("timer.skip"))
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
