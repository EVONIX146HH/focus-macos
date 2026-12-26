import AppKit
import Carbon.HIToolbox
import UserNotifications

/// Explicit developer smoke check, run only with --verify-system PATH.
@MainActor
func verifySystemIntegrations(reportURL: URL, language: LanguageSettings) async {
    var lines: [String] = []
    func record(_ line: String) {
        lines.append(line)
        try? lines.joined(separator: "\n").write(to: reportURL, atomically: true, encoding: .utf8)
    }

    let hotKeys = GlobalHotKeys()
    let shortcut = KeyShortcut(keyCode: UInt32(kVK_ANSI_J), modifiers: [.control, .option, .shift, .command], keyLabel: "J")
    let preferences = PreferencesStore(defaults: nil)
    var callbacks = 0
    hotKeys.onAction = { if $0 == .toggle { callbacks += 1 } }
    let assignment = hotKeys.assign(shortcut, to: .toggle, preferences: preferences)
    record("Hotkey system registration: \(assignment)")
    if assignment == .success {
        // Deliver Carbon hot-key events directly to our own application event target.
        // This verifies the actual installed event handler without injecting keystrokes.
        for kind in [kEventHotKeyPressed, kEventHotKeyPressed, kEventHotKeyReleased, kEventHotKeyPressed] {
            var event: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(), 0, &event) == noErr,
                  let event else { continue }
            var identifier = EventHotKeyID(signature: 0x464F4353, id: ShortcutAction.toggle.registrationID)
            if SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                 MemoryLayout<EventHotKeyID>.size, &identifier) == noErr {
                _ = SendEventToEventTarget(event, GetApplicationEventTarget())
            }
            ReleaseEvent(event)
        }
        record("Hotkey callbacks (expected 2): \(callbacks)")
    }
    hotKeys.stop()

    let login = LoginItemService(canConfigure: true)
    login.refresh()
    let initial = login.state
    record("Login item initial: \(initial)")
    if initial == .disabled {
        login.setEnabled(true)
        record("Login item registered: \(login.state), error: \(login.failed)")
        login.setEnabled(false)
        record("Login item restored: \(login.state), error: \(login.failed)")
    } else {
        record("Login item existing state retained: \(initial)")
    }

    let notifications = NotificationService(canConfigure: true)
    notifications.refresh()
    try? await Task.sleep(for: .milliseconds(500))
    record("Notification permission initial: \(notifications.permission)")
    if notifications.permission == .notDetermined || notifications.permission == .unknown {
        notifications.requestPermission()
        for _ in 0..<90 {
            try? await Task.sleep(for: .seconds(1))
            if notifications.permission == .authorized || notifications.permission == .denied || notifications.failed { break }
        }
    }
    record("Notification permission: \(notifications.permission), error: \(notifications.failed)")
    if notifications.permission == .authorized {
        var settings = NotificationPreferences()
        settings.enabled = true
        settings.sound = true
        let center = UNUserNotificationCenter.current()
        let before = Set(await center.deliveredNotifications().map(\.request.identifier))
        notifications.test(preferences: settings, language: language)
        try? await Task.sleep(for: .seconds(3))
        let delivered = await center.deliveredNotifications().filter {
            !before.contains($0.request.identifier) && $0.request.content.title == language.text("notification.test.title")
        }
        record("Notification delivered: \(!delivered.isEmpty), error: \(notifications.failed)")
    }
    record("Complete")
}
