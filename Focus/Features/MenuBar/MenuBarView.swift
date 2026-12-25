import SwiftUI

struct MenuBarView: View {
    let timer: TimerController
    let language: LanguageSettings
    let openMainWindow: () -> Void

    private var snapshot: TimerSnapshot { timer.snapshot }

    var body: some View {
        VStack(spacing: 17) {
            header

            Text(snapshot.timeText)
                .font(.system(size: 66, weight: .light))
                .monospacedDigit()
                .accessibilityLabel(language.text("timer.remaining"))
                .accessibilityValue(snapshot.timeText)

            ProgressView(value: snapshot.progress)
                .tint(.white.opacity(0.9))
                .accessibilityLabel(language.text("timer.progress"))

            TimerControls(timer: timer, language: language)
            TimerCycleIndicator(snapshot: snapshot, language: language)

            Divider()
                .overlay(.white.opacity(0.15))

            HStack {
                Button(action: openMainWindow) {
                    Label(language.text("window.open"), systemImage: "macwindow")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                Spacer()
                LanguageMenu(language: language)
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 13))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("app.quit"))
                .help(language.text("app.quit"))
            }
            .foregroundStyle(.white.opacity(0.88))
        }
        .padding(20)
        .frame(width: 280)
        .foregroundStyle(.white)
        .background { AuroraBackground(phase: snapshot.phase) }
    }

    private var header: some View {
        HStack {
            Text(language.phase(snapshot.phase))
                .font(.headline)
            Spacer()
            Text(snapshot.state == .paused
                 ? language.text("phase.paused")
                 : language.text("timer.duration", snapshot.durationSeconds / 60))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}
