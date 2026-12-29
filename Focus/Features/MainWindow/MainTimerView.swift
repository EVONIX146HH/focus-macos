import AppKit
import SwiftUI

struct MainTimerView: View {
    let timer: TimerController
    let language: LanguageSettings
    let preferences: PreferencesStore
    let openHistory: () -> Void
    let openAnalytics: () -> Void
    let openSettings: () -> Void

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    private var presentation: TimerPresentation { timer.presentation }
    private var isActive: Bool { presentation.state != .ready }

    var body: some View {
        VStack(spacing: 0) {
            if isActive {
                // Keep the native window controls clear without adding visual noise.
                Color.clear.frame(height: 34)
                    .accessibilityHidden(true)
            } else {
                titlebar
            }

            StorageWarning(timer: timer, language: language)
                .padding(.horizontal, 22)

            Spacer(minLength: 8)

            VStack(spacing: isActive ? 16 : 11) {
                if isActive {
                    ProjectAndTaskPicker(timer: timer, language: language)
                } else {
                    HStack(spacing: 12) {
                        TimerModeSelector(timer: timer, language: language)
                        if presentation.mode == .pomodoro {
                            TimerPresetPicker(preferences: preferences, language: language)
                                .disabled(timer.hasPendingSave)
                        }
                    }
                    if presentation.mode == .pomodoro { phaseSelector }
                }

                TimerReadout(
                    timer: timer, language: language, fontSize: isActive ? 124 : 108,
                    showsCaption: presentation.state != .running || presentation.phase != .focus
                )
                .frame(maxWidth: .infinity, alignment: .center)

                if !isActive { ProjectAndTaskPicker(timer: timer, language: language) }
                TimerControls(timer: timer, language: language, prominent: true)
                    .disabled(timer.hasPendingSave)
            }
            .padding(.horizontal, 30)

            Spacer(minLength: 10)

            if !isActive {
                readyFooter
                    .padding(.horizontal, 24)
                    .padding(.bottom, 17)
            } else {
                Color.clear.frame(height: 17)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(palette.ink)
        .tint(palette.accent(for: presentation.phase))
        .background { AuroraBackground(phase: presentation.phase) }
        .frame(minWidth: 430, minHeight: 390)
        .ignoresSafeArea(.container, edges: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isActive)
    }

    @ViewBuilder
    private var readyFooter: some View {
        if presentation.mode == .flow {
            Label(language.text("flow.noLimit"), systemImage: "infinity")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 15) {
                TimerProgress(timer: timer, language: language)
                TimerCycleIndicator(presentation: presentation, language: language)
                    .fixedSize()
            }
        }
    }

    /// Keep the brand centered in the window, independently of the traffic lights and navigation.
    private var titlebar: some View {
        ZStack {
            HStack(spacing: 5) {
                LumaMark().fill(palette.accent(for: presentation.phase)).frame(width: 15, height: 15)
                Text("Luma").font(.system(size: 12, weight: .semibold))
            }
            .background {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("--benchmark-window"),
                   let index = arguments.firstIndex(of: "--benchmark-titlebar-report"), arguments.indices.contains(index + 1) {
                    TitlebarLayoutProbe(reportURL: URL(fileURLWithPath: arguments[index + 1]))
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        titlebarButton("chart.bar.xaxis", label: "analytics.title", action: openAnalytics)
                        titlebarButton("clock.arrow.circlepath", label: "history.title", action: openHistory)
                        titlebarButton("gearshape", label: "settings.title", action: openSettings)
                    }
                }
            }
            .padding(.trailing, 16)
        }
        .frame(height: 34)
    }

    private func titlebarButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.ink)
                .frame(width: 31, height: 29)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(in: .capsule)
        .help(language.text(label))
        .accessibilityLabel(language.text(label))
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
    }
}


/// Measures the app's own titlebar against its real native traffic-light controls.
private struct TitlebarLayoutProbe: NSViewRepresentable {
    let reportURL: URL

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak view] in
            guard let view, let window = view.window else { return }
            let titlebar = window.convertToScreen(view.convert(view.bounds, to: nil))
            let controls = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
                .map { window.convertToScreen($0.convert($0.bounds, to: nil)) }
            let rightEdge = controls.map(\.maxX).max() ?? window.frame.minX
            let trafficCenter = controls.first?.midY ?? titlebar.midY
            let report = "Window size: \(window.frame.size)\nBrand top inset: \(window.frame.maxY - titlebar.maxY) pt\nBrand center offset: \(titlebar.midX - window.frame.midX) pt\nTraffic-light clearance: \(titlebar.minX - rightEdge) pt\nRow center offset: \(trafficCenter - titlebar.midY) pt"
            try? report.write(to: reportURL, atomically: true, encoding: .utf8)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
