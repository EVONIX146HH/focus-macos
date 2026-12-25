import AppKit
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private var window: NSWindow?

    init(timer: TimerController, language: LanguageSettings) {
        self.timer = timer
        self.language = language
    }

    func show() {
        timer.refresh()

        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate()
            return
        }

        let hosting = NSHostingController(rootView: MainTimerView(timer: timer, language: language))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 510, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Focus"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentViewController = hosting
        window.minSize = NSSize(width: 430, height: 360)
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
