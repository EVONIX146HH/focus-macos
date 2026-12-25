import AppKit
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let openHistory: () -> Void
    private let openAnalytics: () -> Void
    private var window: NSWindow?

    init(
        timer: TimerController, language: LanguageSettings,
        openHistory: @escaping () -> Void, openAnalytics: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.openHistory = openHistory
        self.openAnalytics = openAnalytics
    }

    func show() {
        timer.refresh()
        NSApplication.shared.activate()

        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate()
            return
        }

        let hosting = NSHostingController(rootView: MainTimerView(
            timer: timer, language: language, openHistory: openHistory, openAnalytics: openAnalytics
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 450),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Focus"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 510, height: 450))
        window.minSize = NSSize(width: 430, height: 415)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    func windowWillClose(_ notification: Notification) {
        // The menu-bar timer owns the running session. Release the window and view tree.
        window = nil
    }
}
