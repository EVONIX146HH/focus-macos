import AppKit
import SwiftUI
import WidgetKit

@MainActor
final class WidgetPreviewController: NSObject, NSWindowDelegate {
    private let bridge: WidgetBridge
    private let language: LanguageSettings
    private let preferences: PreferencesStore
    private let windowPresentation: WindowPresentation
    private let openRoute: (WidgetRoute) -> Void
    private var window: NSWindow?

    init(bridge: WidgetBridge, language: LanguageSettings, preferences: PreferencesStore,
         windowPresentation: WindowPresentation, openRoute: @escaping (WidgetRoute) -> Void) {
        self.bridge = bridge
        self.language = language
        self.preferences = preferences
        self.windowPresentation = windowPresentation
        self.openRoute = openRoute
    }

    func show() {
        bridge.publish()
        if let window {
            windowPresentation.show(window)
            return
        }
        let hosting = NSHostingController(rootView: LumaThemeHost(preferences: preferences) {
            WidgetPreviewView(bridge: bridge, language: language, openRoute: openRoute)
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 455),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = language.text("widget.preview")
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 580, height: 455))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        windowPresentation.show(window)
    }

    var benchmarkContentView: NSView? { window?.contentViewController?.view }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { windowPresentation.closed(window) }
        window = nil
    }
}

private struct WidgetPreviewView: View {
    let bridge: WidgetBridge
    let language: LanguageSettings
    let openRoute: (WidgetRoute) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.lumaTheme) private var theme

    var body: some View {
        let palette = theme.palette(dark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 12) {
            Text(language.text("widget.preview"))
                .font(.system(size: 23, weight: .semibold))
            Text(language.text("widget.previewHint"))
                .font(.caption).foregroundStyle(.secondary)
            TimelineView(.periodic(from: Date(), by: 1)) { context in
                let entry = LumaEntry(date: context.date, snapshot: bridge.previewSnapshot)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Button { openRoute(timerRoute(entry)) } label: {
                            TimerWidgetView(entry: entry, previewFamily: .systemSmall)
                                .frame(width: 158, height: 158)
                        }
                        .buttonStyle(.plain)
                        TimerWidgetView(entry: entry, previewFamily: .systemMedium)
                            .frame(width: 338, height: 158)
                    }
                    HStack(spacing: 12) {
                        Button { openRoute(.analytics) } label: {
                            ProductivityWidgetView(entry: entry, previewFamily: .systemSmall)
                                .frame(width: 158, height: 158)
                        }
                        .buttonStyle(.plain)
                        Button { openRoute(.analytics) } label: {
                            ProductivityWidgetView(entry: entry, previewFamily: .systemMedium)
                                .frame(width: 338, height: 158)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface)
    }

    private func timerRoute(_ entry: LumaEntry) -> WidgetRoute {
        guard let snapshot = entry.snapshot,
              snapshot.timer.canControl, !snapshot.timer.hasExpired(at: entry.date) else { return .timer }
        return .control(snapshot.timer.state == .running ? .pause : .start, snapshot.controlToken)
    }
}
