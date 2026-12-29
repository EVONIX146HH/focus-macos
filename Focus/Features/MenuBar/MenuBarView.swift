import SwiftUI

struct MenuBarView: View {
    let timer: TimerController
    let language: LanguageSettings
    let preferences: PreferencesStore
    let openMainWindow: () -> Void

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    private var presentation: TimerPresentation { timer.presentation }
    private var isActive: Bool { presentation.state != .ready }

    var body: some View {
        VStack(spacing: 9) {
            if isActive {
                ProjectAndTaskPicker(timer: timer, language: language, compact: true)
            } else {
                TimerModeSelector(timer: timer, language: language)
                header
            }

            TimerReadout(
                timer: timer, language: language, fontSize: 62,
                showsCaption: isActive && (presentation.state == .paused || presentation.phase != .focus)
            )
            if !isActive {
                if presentation.mode == .pomodoro { TimerProgress(timer: timer, language: language) }
                ProjectAndTaskPicker(timer: timer, language: language, compact: true)
            }
            TimerControls(timer: timer, language: language)
                .disabled(timer.hasPendingSave)
            if !isActive && presentation.mode == .pomodoro {
                TimerCycleIndicator(presentation: presentation, language: language)
            }

            StorageWarning(timer: timer, language: language)
            Divider()
                .overlay(palette.border.opacity(0.4))

            HStack(spacing: 10) {
                Button(action: openMainWindow) {
                    Label(language.text("window.open"), systemImage: "macwindow")
                        .font(.caption)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 25)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("app.quit"))
                .help(language.text("app.quit"))
            }
            .foregroundStyle(palette.ink.opacity(0.88))
        }
        .padding(16)
        .frame(width: 260)
        .foregroundStyle(palette.ink)
        .tint(palette.accent(for: presentation.phase))
        .background { AuroraBackground(phase: presentation.phase) }
    }

    private var header: some View {
        HStack {
            Text(presentation.mode == .flow ? language.text("flow.elapsed") : language.phase(presentation.phase))
                .font(.headline)
            Spacer()
            if presentation.mode == .pomodoro {
                TimerPresetPicker(preferences: preferences, language: language, maxLabelWidth: 112, inline: true)
                    .disabled(timer.hasPendingSave)
            } else {
                Text(language.text("flow.noLimit.short"))
                    .font(.caption)
                    .foregroundStyle(palette.ink.opacity(0.8))
            }
        }
    }
}
