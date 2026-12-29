import AppKit
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let preferences: PreferencesStore
    private let windowPresentation: WindowPresentation
    private let openHistory: () -> Void
    private let openAnalytics: () -> Void
    private let openSettings: () -> Void
    private var window: NSWindow?

    init(
        timer: TimerController, language: LanguageSettings, preferences: PreferencesStore,
        windowPresentation: WindowPresentation,
        openHistory: @escaping () -> Void, openAnalytics: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.preferences = preferences
        self.windowPresentation = windowPresentation
        self.openHistory = openHistory
        self.openAnalytics = openAnalytics
        self.openSettings = openSettings
    }

    func show() {
        timer.refresh()

        if let window {
            windowPresentation.show(window)
            return
        }

        let hosting = NSHostingController(rootView: LumaThemeHost(preferences: preferences) { MainTimerView(
            timer: timer, language: language, preferences: preferences, openHistory: openHistory,
            openAnalytics: openAnalytics, openSettings: openSettings
        ) })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Luma"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 510, height: 420))
        window.contentMinSize = NSSize(width: 430, height: 390)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        windowPresentation.show(window)
    }

    var benchmarkContentView: NSView? { window?.contentViewController?.view }

    func windowWillClose(_ notification: Notification) {
        // The menu-bar timer owns the running session. Release the window and view tree.
        if let closing = notification.object as? NSWindow { windowPresentation.closed(closing) }
        window = nil
    }
}
