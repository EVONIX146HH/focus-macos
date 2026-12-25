import AppKit
import SwiftUI

@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let windowPresentation: WindowPresentation
    private var window: NSWindow?

    init(timer: TimerController, language: LanguageSettings, windowPresentation: WindowPresentation) {
        self.timer = timer
        self.language = language
        self.windowPresentation = windowPresentation
    }

    func show() {
        if let window {
            windowPresentation.show(window)
            return
        }

        let hosting = NSHostingController(rootView: HistoryView(timer: timer, language: language))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 530, height: 440),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = language.text("history.title")
        window.titleVisibility = .hidden
        window.contentViewController = hosting
        window.minSize = NSSize(width: 450, height: 340)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        windowPresentation.show(window)
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow { windowPresentation.closed(closing) }
        window = nil
    }
}
