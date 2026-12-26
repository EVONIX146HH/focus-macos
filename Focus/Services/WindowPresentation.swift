import AppKit

/// Full-size windows temporarily give the accessory app a Dock presence.
/// Popovers and alerts do not participate in this lifecycle.
@MainActor
final class WindowPresentation {
    private var windows: Set<ObjectIdentifier> = []
    private var theme: LumaTheme = .solar
    private var customIcon = false

    func setTheme(_ theme: LumaTheme) {
        guard self.theme != theme else { return }
        self.theme = theme
        if hasWindows { updateDockIcon() }
    }

    private func updateDockIcon() {
        let app = NSApplication.shared
        if theme == .solar {
            if customIcon { app.applicationIconImage = nil; customIcon = false }
        } else if let url = Bundle.main.url(forResource: theme.iconResource, withExtension: "icns"),
                  let image = NSImage(contentsOf: url) {
            app.applicationIconImage = image
            customIcon = true
        }
    }

    func show(_ window: NSWindow) {
        let first = windows.isEmpty
        windows.insert(ObjectIdentifier(window))
        if first { updateDockIcon() }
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
            if self.customIcon {
                NSApplication.shared.applicationIconImage = nil
                self.customIcon = false
            }
        }
    }

    var hasWindows: Bool { !windows.isEmpty }
}
