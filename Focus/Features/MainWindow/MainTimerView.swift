import SwiftUI

struct MainTimerView: View {
    let timer: TimerController
    let language: LanguageSettings
    let openHistory: () -> Void

    private var snapshot: TimerSnapshot { timer.snapshot }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: openHistory) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.white)
                        .padding(9)
                }
                .buttonStyle(.plain)
                .glassEffect(in: .capsule)
                .help(language.text("history.title"))
                .accessibilityLabel(language.text("history.title"))

                LanguageMenu(language: language)
                    .padding(8)
                    .glassEffect(in: .capsule)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)

            StorageWarning(timer: timer, language: language)
                .padding(.horizontal, 22)

            Spacer(minLength: 8)

            VStack(spacing: 14) {
                phaseSelector

                VStack(spacing: 4) {
                    Text(snapshot.timeText)
                        .font(.system(size: 108, weight: .light))
                        .monospacedDigit()
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                        .accessibilityLabel(language.text("timer.remaining"))
                        .accessibilityValue(snapshot.timeText)

                    Text(snapshot.state == .paused
                         ? language.text("phase.paused")
                         : language.text("timer.duration", snapshot.durationSeconds / 60))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.78))
                }

                ProjectPicker(timer: timer, language: language)
                TimerControls(timer: timer, language: language, prominent: true)
                    .disabled(timer.hasPendingSave)
            }
            .padding(.horizontal, 30)

            Spacer(minLength: 16)

            HStack(spacing: 15) {
                ProgressView(value: snapshot.progress)
                    .tint(.white.opacity(0.9))
                    .accessibilityLabel(language.text("timer.progress"))

                TimerCycleIndicator(snapshot: snapshot, language: language)
                    .fixedSize()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .foregroundStyle(.white)
        .background { AuroraBackground(phase: snapshot.phase) }
        .frame(minWidth: 430, minHeight: 415)
    }

    private var phaseSelector: some View {
        Picker(
            language.text("phase.selector"),
            selection: Binding(
                get: { snapshot.phase },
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
        .disabled(snapshot.state != .ready || timer.hasPendingSave)
        .environment(\.colorScheme, .dark)
    }
}
