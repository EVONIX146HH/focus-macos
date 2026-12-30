import AppKit
import SwiftUI

/// Consistent glyph sizing for the small controls in workspace toolbars.
struct WorkspaceControlIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .frame(width: 16, height: 16)
    }
}

private enum WorkspaceSection: CaseIterable, Hashable {
    case analytics, history, settings

    var titleKey: String {
        switch self {
        case .analytics: "analytics.title"
        case .history: "history.title"
        case .settings: "settings.title"
        }
    }

    var icon: String {
        switch self {
        case .analytics: "chart.bar.xaxis"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }
}

@MainActor
@Observable
private final class WorkspaceNavigation {
    var section: WorkspaceSection = .analytics
}

private struct WorkspaceView: View {
    let navigation: WorkspaceNavigation
    let timer: TimerController
    let language: LanguageSettings
    let preferences: PreferencesStore
    let notifications: NotificationService
    let loginItem: LoginItemService
    let hotKeys: GlobalHotKeys
    let openTimer: () -> Void

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Picker("", selection: $navigation.section) {
                    ForEach(WorkspaceSection.allCases, id: \.self) { section in
                        Label(language.text(section.titleKey), systemImage: section.icon).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                .frame(maxWidth: .infinity)
                Button(action: openTimer) {
                    Label(language.text("timer.window"), systemImage: "timer")
                }
            }
            .controlSize(.regular)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(theme.palette(dark: colorScheme == .dark).surface)
            Divider()
            Group {
                switch navigation.section {
                case .analytics: AnalyticsView(timer: timer, language: language, preferences: preferences)
                case .history: HistoryView(timer: timer, language: language, preferences: preferences)
                case .settings:
                    SettingsView(preferences: preferences, language: language, notifications: notifications,
                                 loginItem: loginItem, hotKeys: hotKeys)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 565)
        .background(theme.palette(dark: colorScheme == .dark).background)
    }
}

@MainActor
final class WorkspaceWindowController: NSObject, NSWindowDelegate {
    private let navigation = WorkspaceNavigation()
    private let timer: TimerController
    private let language: LanguageSettings
    private let preferences: PreferencesStore
    private let notifications: NotificationService
    private let loginItem: LoginItemService
    private let hotKeys: GlobalHotKeys
    private let windowPresentation: WindowPresentation
    private let openTimer: () -> Void
    private var window: NSWindow?

    init(timer: TimerController, language: LanguageSettings, preferences: PreferencesStore,
         notifications: NotificationService, loginItem: LoginItemService, hotKeys: GlobalHotKeys,
         windowPresentation: WindowPresentation, openTimer: @escaping () -> Void) {
        self.timer = timer
        self.language = language
        self.preferences = preferences
        self.notifications = notifications
        self.loginItem = loginItem
        self.hotKeys = hotKeys
        self.windowPresentation = windowPresentation
        self.openTimer = openTimer
    }

    func showAnalytics() { show(.analytics) }
    func showHistory() { show(.history) }
    func showSettings() { show(.settings) }

    private func show(_ section: WorkspaceSection) {
        navigation.section = section
        if let window {
            windowPresentation.show(window)
            return
        }
        let hosting = NSHostingController(rootView: LumaThemeHost(preferences: preferences) { WorkspaceView(
            navigation: navigation, timer: timer, language: language, preferences: preferences,
            notifications: notifications, loginItem: loginItem, hotKeys: hotKeys, openTimer: openTimer
        ) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 950, height: 690),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Luma"
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 950, height: 690))
        window.contentMinSize = NSSize(width: 820, height: 565)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        windowPresentation.show(window)
    }

    var benchmarkContentView: NSView? { window?.contentViewController?.view }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        hotKeys.resumeAfterRecording()
        if let closing = notification.object as? NSWindow { windowPresentation.closed(closing) }
        window = nil
    }
}
