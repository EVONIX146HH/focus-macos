import AppKit
import SwiftUI

@MainActor
final class AnalyticsWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let windowPresentation: WindowPresentation
    private let openTimer: () -> Void
    private let openHistory: () -> Void
    private var window: NSWindow?

    init(
        timer: TimerController, language: LanguageSettings,
        windowPresentation: WindowPresentation,
        openTimer: @escaping () -> Void, openHistory: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.windowPresentation = windowPresentation
        self.openTimer = openTimer
        self.openHistory = openHistory
    }

    func show() {
        if let window {
            windowPresentation.show(window)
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
        windowPresentation.show(window)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        // This releases the chart and its year-sized data cache.
        if let closing = notification.object as? NSWindow { windowPresentation.closed(closing) }
        window = nil
    }
}
