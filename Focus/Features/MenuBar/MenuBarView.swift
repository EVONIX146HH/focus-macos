import SwiftUI

struct MenuBarView: View {
    let timer: TimerController
    let language: LanguageSettings
    let openMainWindow: () -> Void
    let openHistory: () -> Void
    let openAnalytics: () -> Void
    let openSettings: () -> Void

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    private var presentation: TimerPresentation { timer.presentation }

    var body: some View {
        VStack(spacing: 13) {
            header

            TimerReadout(timer: timer, language: language, fontSize: 66)
            TimerProgress(timer: timer, language: language)

            ProjectPicker(timer: timer, language: language)
            TimerControls(timer: timer, language: language)
                .disabled(timer.hasPendingSave)
            TimerCycleIndicator(presentation: presentation, language: language)

            StorageWarning(timer: timer, language: language)
            Divider()
                .overlay(palette.border.opacity(0.4))

            HStack {
                Button(action: openMainWindow) {
                    Label(language.text("window.open"), systemImage: "macwindow")
                        .font(.caption)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: openAnalytics) {
                    Image(systemName: "chart.bar.xaxis")
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("analytics.title"))
                .help(language.text("analytics.title"))

                Button(action: openHistory) {
                    Image(systemName: "clock.arrow.circlepath")
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("history.title"))
                .help(language.text("history.title"))
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("settings.title"))
                .help(language.text("settings.title"))
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 13))
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("app.quit"))
                .help(language.text("app.quit"))
            }
            .foregroundStyle(palette.ink.opacity(0.88))
        }
        .padding(20)
        .frame(width: 280)
        .foregroundStyle(palette.ink)
        .background { AuroraBackground(phase: presentation.phase) }
    }

    private var header: some View {
        HStack {
            Text(language.phase(presentation.phase))
                .font(.headline)
            Spacer()
            Text(presentation.state == .paused
                 ? language.text("phase.paused")
                 : language.text("timer.duration", presentation.durationSeconds / 60))
                .font(.caption)
                .foregroundStyle(palette.ink.opacity(0.8))
        }
    }
}
