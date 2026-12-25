import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let preferences: PreferencesStore
    private let language: LanguageSettings
    private let notifications: NotificationService
    private let loginItem: LoginItemService
    private let hotKeys: GlobalHotKeys
    private let windowPresentation: WindowPresentation
    private var window: NSWindow?

    init(
        preferences: PreferencesStore, language: LanguageSettings,
        notifications: NotificationService, loginItem: LoginItemService,
        hotKeys: GlobalHotKeys, windowPresentation: WindowPresentation
    ) {
        self.preferences = preferences
        self.language = language
        self.notifications = notifications
        self.loginItem = loginItem
        self.hotKeys = hotKeys
        self.windowPresentation = windowPresentation
    }

    func show() {
        if let window {
            windowPresentation.show(window)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(
            preferences: preferences, language: language, notifications: notifications,
            loginItem: loginItem, hotKeys: hotKeys
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 610, height: 470),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = language.text("settings.title")
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 610, height: 470))
        window.minSize = NSSize(width: 570, height: 425)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        windowPresentation.show(window)
    }

    func windowWillClose(_ notification: Notification) {
        hotKeys.resumeAfterRecording()
        if let window = notification.object as? NSWindow { windowPresentation.closed(window) }
        window = nil
    }
}
