import SwiftUI

struct AuroraBackground: View {
    let phase: TimerPhase
    @Environment(\.colorScheme) private var colorScheme

    private var colors: [Color] {
        switch (phase, colorScheme) {
        case (.focus, .dark):
            [Color(red: 0.26, green: 0.32, blue: 0.55), Color(red: 0.14, green: 0.16, blue: 0.32)]
        case (.focus, _):
            [Color(red: 0.41, green: 0.49, blue: 0.76), Color(red: 0.33, green: 0.28, blue: 0.55)]
        case (_, .dark):
            [Color(red: 0.14, green: 0.35, blue: 0.34), Color(red: 0.10, green: 0.20, blue: 0.27)]
        case (_, _):
            [Color(red: 0.25, green: 0.52, blue: 0.48), Color(red: 0.16, green: 0.34, blue: 0.39)]
        }
    }

    var body: some View {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                RadialGradient(
                    colors: [.white.opacity(colorScheme == .dark ? 0.05 : 0.15), .clear],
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
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
    }
}

struct TimerProgress: View {
    let timer: TimerController
    let language: LanguageSettings

    var body: some View {
        ProgressView(value: timer.snapshot.progress)
            .tint(.white.opacity(0.9))
            .accessibilityLabel(language.text("timer.progress"))
    }
}

struct TimerControls: View {
    let timer: TimerController
    let language: LanguageSettings
    var prominent = false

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
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 37)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(.white.opacity(0.12)).interactive(), in: .capsule)
                .accessibilityLabel(language.text("timer.reset"))
                .help(language.text("timer.reset"))

                Button(action: timer.toggle) {
                    Image(systemName: timer.presentation.state == .running ? "pause.fill" : "play.fill")
                        .foregroundStyle(.white)
                        .frame(width: prominent ? 86 : 62, height: prominent ? 43 : 39)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(.white.opacity(0.15)).interactive(), in: .capsule)
                .accessibilityLabel(toggleLabel)
                .help(toggleLabel)

                Button(action: timer.skip) {
                    Image(systemName: "forward.end.fill")
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 37)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(.white.opacity(0.12)).interactive(), in: .capsule)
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

    var body: some View {
        HStack(spacing: 6) {
            if presentation.focusSessionsPerCycle <= 8 {
                ForEach(0..<presentation.focusSessionsPerCycle, id: \.self) { index in
                    Circle()
                        .fill(index < presentation.completedFocusSessions ? .white : .white.opacity(0.28))
                        .frame(width: 7, height: 7)
                }
            } else {
                Capsule()
                    .fill(.white.opacity(0.28))
                    .frame(width: 66, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white)
                            .frame(width: 66 * CGFloat(presentation.completedFocusSessions) / CGFloat(presentation.focusSessionsPerCycle))
                    }
            }
            Text(language.text("timer.cycle", presentation.completedFocusSessions, presentation.focusSessionsPerCycle))
                .font(.caption)
                .padding(.leading, 3)
                .foregroundStyle(.white.opacity(0.86))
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
