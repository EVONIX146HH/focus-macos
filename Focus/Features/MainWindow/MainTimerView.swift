import SwiftUI

struct MainTimerView: View {
    let timer: TimerController
    let language: LanguageSettings
    let openHistory: () -> Void
    let openAnalytics: () -> Void
    let openSettings: () -> Void

    private var presentation: TimerPresentation { timer.presentation }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: openAnalytics) {
                    Image(systemName: "chart.bar.xaxis")
                        .foregroundStyle(.white)
                        .padding(9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassEffect(in: .capsule)
                .help(language.text("analytics.title"))
                .accessibilityLabel(language.text("analytics.title"))

                Button(action: openHistory) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.white)
                        .padding(9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassEffect(in: .capsule)
                .help(language.text("history.title"))
                .accessibilityLabel(language.text("history.title"))

                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .foregroundStyle(.white)
                        .padding(9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .glassEffect(in: .capsule)
                .help(language.text("settings.title"))
                .accessibilityLabel(language.text("settings.title"))
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)

            StorageWarning(timer: timer, language: language)
                .padding(.horizontal, 22)

            Spacer(minLength: 8)

            VStack(spacing: 14) {
                phaseSelector

                TimerReadout(timer: timer, language: language, fontSize: 108, showsCaption: true)

                ProjectPicker(timer: timer, language: language)
                TimerControls(timer: timer, language: language, prominent: true)
                    .disabled(timer.hasPendingSave)
            }
            .padding(.horizontal, 30)

            Spacer(minLength: 16)

            HStack(spacing: 15) {
                TimerProgress(timer: timer, language: language)

                TimerCycleIndicator(presentation: presentation, language: language)
                    .fixedSize()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .foregroundStyle(.white)
        .background { AuroraBackground(phase: presentation.phase) }
        .frame(minWidth: 430, minHeight: 415)
    }

    private var phaseSelector: some View {
        Picker(
            language.text("phase.selector"),
            selection: Binding(
                get: { presentation.phase },
                set: { timer.selectPhase($0) }
            )
        ) {
            Text(language.phase(.focus)).tag(TimerPhase.focus)
            Text(language.phase(.shortBreak)).tag(TimerPhase.shortBreak)
            Text(language.phase(.longBreak)).tag(TimerPhase.longBreak)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 330)
        .disabled(presentation.state != .ready || timer.hasPendingSave)
        .environment(\.colorScheme, .dark)
    }
}
