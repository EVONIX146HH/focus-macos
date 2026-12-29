import AppKit
import SwiftUI

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let timer: TimerController
    private let language: LanguageSettings
    private let preferences: PreferencesStore
    private var theme: LumaTheme
    private let openMainWindow: () -> Void
    private let statusItem: NSStatusItem
    private let font: NSFont
    private var pillSize: NSSize
    private var popover: NSPopover?
    private var lastTimeText: String?
    private var lastMode: TimerMode?
    private var lastPhase: TimerPhase?
    private var lastState: TimerRunState?
    private var pillBackdrop: NSImage?

    init(
        timer: TimerController, language: LanguageSettings, preferences: PreferencesStore,
        openMainWindow: @escaping () -> Void
    ) {
        self.timer = timer
        self.language = language
        self.preferences = preferences
        theme = preferences.value.theme
        self.openMainWindow = openMainWindow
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
            button.setAccessibilityLabel(language.text(timer.snapshot.mode == .flow ? "flow.menu.accessibility" : "menu.accessibility"))
        }

        language.observeSelection { [weak self] in
            guard let self else { return }
            self.statusItem.button?.setAccessibilityLabel(self.language.text(self.timer.snapshot.mode == .flow ? "flow.menu.accessibility" : "menu.accessibility"))
        }
        timer.observeSnapshot { [weak self] snapshot in
            self?.updateStatusItem(snapshot)
        }
    }

    private func updateStatusItem(_ snapshot: TimerSnapshot) {
        let timeText = snapshot.timeText
        guard timeText != lastTimeText || snapshot.mode != lastMode || snapshot.phase != lastPhase || snapshot.state != lastState,
              let button = statusItem.button else { return }
        if lastTimeText?.count != timeText.count {
            let width = ceil((timeText as NSString).size(withAttributes: [.font: font]).width) + 13
            pillSize.width = width
            statusItem.length = width + 7
            pillBackdrop = nil
        }
        if snapshot.phase != lastPhase || snapshot.state != lastState { pillBackdrop = nil }
        if snapshot.mode != lastMode {
            button.setAccessibilityLabel(language.text(snapshot.mode == .flow ? "flow.menu.accessibility" : "menu.accessibility"))
        }
        lastTimeText = timeText
        lastMode = snapshot.mode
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
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            path.fill()
            NSGradient(starting: color.blended(withFraction: 0.13, of: .white) ?? color, ending: color)?.draw(in: path, angle: -90)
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
            if let window = popover.contentViewController?.view.window, !window.isOnActiveSpace {
                configurePopoverSpace(popover)
                window.orderFrontRegardless()
            } else {
                popover.performClose(nil)
            }
            return
        }
        showPopover()
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        if let popover, popover.isShown {
            configurePopoverSpace(popover)
            if let window = popover.contentViewController?.view.window, !window.isOnActiveSpace {
                window.orderFrontRegardless()
            }
            return
        }
        popover = nil
        timer.refresh()
        button.setAccessibilityLabel(language.text(timer.snapshot.mode == .flow ? "flow.menu.accessibility" : "menu.accessibility"))

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let hosting = NSHostingController(
            rootView: LumaThemeHost(preferences: preferences) { MenuBarView(
                timer: timer, language: language, preferences: preferences,
                openMainWindow: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.openMainWindow()
                }
            ) }
        )
        hosting.sizingOptions = .preferredContentSize
        hosting.view.layoutSubtreeIfNeeded()
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self, weak popover] in
            guard let self, let popover, self.popover === popover else { return }
            if !popover.isShown { self.popover = nil }
            else { self.prepareShownPopover(popover) }
        }
    }

    /// The status-item popover must be able to join another app's full-screen Space.
    private func configurePopoverSpace(_ popover: NSPopover) {
        guard let window = popover.contentViewController?.view.window else { return }
        let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .transient, .ignoresCycle]
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
        if window.level.rawValue < NSWindow.Level.floating.rawValue { window.level = .floating }
    }

    private func prepareShownPopover(_ popover: NSPopover) {
        configurePopoverSpace(popover)
        if let window = popover.contentViewController?.view.window, !window.isOnActiveSpace {
            window.orderFrontRegardless()
        }
        alignPopoverToStatusItem()
    }

    func closePopover() {
        popover?.performClose(nil)
    }

    func popoverWillShow(_ notification: Notification) {
        if let showing = notification.object as? NSPopover { configurePopoverSpace(showing) }
    }

    /// On some macOS layouts the native window includes an unexpectedly large offset.
    /// Keep the arrow horizontally anchored and close the vertical gap only when necessary.
    private func alignPopoverToStatusItem() {
        guard let button = statusItem.button, let anchorWindow = button.window,
              let panel = popover?.contentViewController?.view.window,
              let screen = anchorWindow.screen else { return }
        let anchor = anchorWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let desiredTop = min(anchor.minY, screen.visibleFrame.maxY) - 3
        let offset = desiredTop - panel.frame.maxY
        guard offset > 8, panel.frame.maxY < anchor.minY else { return }
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: panel.frame.minY + offset))
    }

    func popoverDidShow(_ notification: Notification) {
        if let showing = notification.object as? NSPopover { prepareShownPopover(showing) }
    }

    var benchmarkPositionReport: String {
        guard let button = statusItem.button, let anchorWindow = button.window else { return "Status item unavailable" }
        let anchor = anchorWindow.convertToScreen(button.convert(button.bounds, to: nil))
        guard let panel = popover?.contentViewController?.view.window else { return "Status item: \(anchor); popover unavailable" }
        return "Status item: \(anchor); popover: \(panel.frame); vertical gap: \(anchor.minY - panel.frame.maxY) pt; active Space: \(panel.isOnActiveSpace); can join all Spaces: \(panel.collectionBehavior.contains(.canJoinAllSpaces)); can join other applications: \(panel.collectionBehavior.contains(.canJoinAllApplications))"
    }

    var benchmarkContentView: NSView {
        if let view = popover?.contentViewController?.view { return view }
        // If a status item is hidden by a crowded menu bar, render its own content separately.
        let view = NSHostingView(rootView: LumaThemeHost(preferences: preferences) {
            MenuBarView(timer: timer, language: language, preferences: preferences, openMainWindow: {})
        })
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        return view
    }

    func popoverDidClose(_ notification: Notification) {
        if let closing = notification.object as? NSPopover, closing === popover {
            popover = nil
        }
    }
}
