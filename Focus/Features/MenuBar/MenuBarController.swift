import AppKit
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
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

    init(
        timer: TimerController, language: LanguageSettings,
        openMainWindow: @escaping () -> Void, openHistory: @escaping () -> Void,
        openAnalytics: @escaping () -> Void, openSettings: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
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
        guard timeText != lastTimeText || snapshot.phase != lastPhase,
              let button = statusItem.button else { return }
        if lastTimeText?.count != timeText.count {
            let width = ceil((timeText as NSString).size(withAttributes: [.font: font]).width) + 13
            pillSize.width = width
            statusItem.length = width + 7
        }
        lastTimeText = timeText
        lastPhase = snapshot.phase

        button.image = makePill(timeText, phase: snapshot.phase)
        button.setAccessibilityValue(timeText)
    }

    /// The pill uses one small static image per displayed second, with no animation.
    private func makePill(_ text: String, phase: TimerPhase) -> NSImage {
        let color = phase == .focus
            ? NSColor(srgbRed: 0.35, green: 0.30, blue: 0.66, alpha: 1)
            : NSColor(srgbRed: 0.12, green: 0.44, blue: 0.39, alpha: 1)
        let image = NSImage(size: pillSize)
        image.lockFocus()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: pillSize), xRadius: 6, yRadius: 6).fill()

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
            rootView: MenuBarView(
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
            )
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
