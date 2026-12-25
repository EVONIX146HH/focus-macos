import AppKit

/// Full-size windows temporarily give the accessory app a Dock presence.
/// Popovers and alerts do not participate in this lifecycle.
@MainActor
final class WindowPresentation {
    private var windows: Set<ObjectIdentifier> = []

    func show(_ window: NSWindow) {
        windows.insert(ObjectIdentifier(window))
        let app = NSApplication.shared
        if app.activationPolicy() != .regular { app.setActivationPolicy(.regular) }
        app.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func closed(_ window: NSWindow) {
        windows.remove(ObjectIdentifier(window))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.windows.isEmpty else { return }
            NSApplication.shared.setActivationPolicy(.accessory)
        }
    }

    var hasWindows: Bool { !windows.isEmpty }
}
