import AppKit
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let preferences: PreferencesStore
    private var theme: LumaTheme
    private let openMainWindow: () -> Void
    private let openHistory: () -> Void
    private let openAnalytics: () -> Void
    private let openSettings: () -> Void
    private let statusItem: NSStatusItem
    private let font: NSFont
    private var pillSize: NSSize
    private var popover: NSPopover?
    private var lastTimeText: String?
    private var lastPhase: TimerPhase?
    private var lastState: TimerRunState?
    private var pillBackdrop: NSImage?

    init(
        timer: TimerController, language: LanguageSettings, preferences: PreferencesStore,
        openMainWindow: @escaping () -> Void, openHistory: @escaping () -> Void,
        openAnalytics: @escaping () -> Void, openSettings: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.preferences = preferences
        theme = preferences.value.theme
        self.openMainWindow = openMainWindow
        self.openHistory = openHistory
        self.openAnalytics = openAnalytics
        self.openSettings = openSettings
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        self.font = font
        let titleWidth = ("00:00" as NSString).size(withAttributes: [.font: font]).width
        pillSize = NSSize(width: ceil(titleWidth) + 13, height: 19)
        statusItem = NSStatusBar.system.statusItem(withLength: pillSize.width + 7)
        super.init()

        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel(language.text("menu.accessibility"))
        }

        language.observeSelection { [weak self] in
            guard let self else { return }
            self.statusItem.button?.setAccessibilityLabel(self.language.text("menu.accessibility"))
        }
        timer.observeSnapshot { [weak self] snapshot in
            self?.updateStatusItem(snapshot)
        }
    }

    private func updateStatusItem(_ snapshot: TimerSnapshot) {
        let timeText = snapshot.timeText
        guard timeText != lastTimeText || snapshot.phase != lastPhase || snapshot.state != lastState,
              let button = statusItem.button else { return }
        if lastTimeText?.count != timeText.count {
            let width = ceil((timeText as NSString).size(withAttributes: [.font: font]).width) + 13
            pillSize.width = width
            statusItem.length = width + 7
            pillBackdrop = nil
        }
        if snapshot.phase != lastPhase || snapshot.state != lastState { pillBackdrop = nil }
        lastTimeText = timeText
        lastPhase = snapshot.phase
        lastState = snapshot.state

        button.image = makePill(timeText, phase: snapshot.phase, state: snapshot.state)
        button.setAccessibilityValue(timeText)
    }

    func updateTheme(_ next: LumaTheme) {
        guard theme != next else { return }
        theme = next
        pillBackdrop = nil
        lastTimeText = nil
        updateStatusItem(timer.snapshot)
    }

    /// Cache the static phase/state backdrop; only the digits redraw each second.
    private func makePill(_ text: String, phase: TimerPhase, state: TimerRunState) -> NSImage {
        if pillBackdrop == nil {
            let backdrop = NSImage(size: pillSize)
            backdrop.lockFocus()
            let color = theme.statusColor(phase: phase, state: state)
            color.setFill()
            let rect = NSRect(origin: .zero, size: pillSize)
            let path = NSBezierPath(roundedRect: rect, xRadius: theme.statusRadius, yRadius: theme.statusRadius)
            path.fill()
            if theme != .beam {
                NSGradient(starting: color.blended(withFraction: 0.13, of: .white) ?? color, ending: color)?.draw(in: path, angle: -90)
            }
            backdrop.unlockFocus()
            pillBackdrop = backdrop
        }
        let image = NSImage(size: pillSize)
        image.lockFocus()
        pillBackdrop?.draw(in: NSRect(origin: .zero, size: pillSize))

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let title = text as NSString
        let size = title.size(withAttributes: attributes)
        title.draw(
            at: NSPoint(x: (pillSize.width - size.width) / 2, y: (pillSize.height - size.height) / 2),
            withAttributes: attributes
        )
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    @objc private func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        showPopover()
    }

    func showPopover() {
        guard popover == nil, let button = statusItem.button else { return }
        timer.refresh()
        button.setAccessibilityLabel(language.text("menu.accessibility"))

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: LumaThemeHost(preferences: preferences) { MenuBarView(
                timer: timer, language: language,
                openMainWindow: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.openMainWindow()
                },
                openHistory: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.openHistory()
                },
                openAnalytics: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.openAnalytics()
                },
                openSettings: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.openSettings()
                }
            ) }
        )
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self, weak popover] in
            if let self, let popover, self.popover === popover, !popover.isShown {
                self.popover = nil
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let closing = notification.object as? NSPopover, closing === popover {
            popover = nil
        }
    }
}
