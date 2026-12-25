import AppKit
import SwiftUI

@MainActor
final class AnalyticsWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let openTimer: () -> Void
    private let openHistory: () -> Void
    private var window: NSWindow?

    init(
        timer: TimerController, language: LanguageSettings,
        openTimer: @escaping () -> Void, openHistory: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.openTimer = openTimer
        self.openHistory = openHistory
    }

    func show() {
        NSApplication.shared.activate()
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: AnalyticsView(
            timer: timer, language: language, openTimer: openTimer, openHistory: openHistory
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 950, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = language.text("analytics.title")
        window.titlebarAppearsTransparent = false
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 950, height: 650))
        window.minSize = NSSize(width: 820, height: 565)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // This releases the chart and its year-sized data cache.
        window = nil
    }
}
