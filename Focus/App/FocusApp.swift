import AppKit

@main
struct FocusApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var timerController: TimerController?
    private var menuBarController: MenuBarController?
    private var mainWindowController: MainWindowController?
    private var historyWindowController: HistoryWindowController?
    private var analyticsWindowController: AnalyticsWindowController?
    private var benchmarkDatabaseURL: URL?
    private var isBenchmark = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let benchmarkIdle = arguments.contains("--benchmark-idle")
        let benchmarkRunning = arguments.contains("--benchmark-running")
        let benchmarkPopover = arguments.contains("--benchmark-popover")
        let benchmarkWindow = arguments.contains("--benchmark-window")
        let benchmarkAnalytics = arguments.contains("--benchmark-analytics")
        isBenchmark = benchmarkIdle || benchmarkRunning || benchmarkPopover || benchmarkWindow || benchmarkAnalytics
        let defaults: UserDefaults? = isBenchmark ? nil : .standard
        let language = LanguageSettings(defaults: defaults)
        let timerController: TimerController

        do {
            let store: SQLiteStore
            if isBenchmark {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("focus-benchmark-\(UUID().uuidString).sqlite3")
                benchmarkDatabaseURL = url
                store = try SQLiteStore(path: url.path)
                if benchmarkAnalytics { try seedAnalyticsBenchmark(store) }
            } else {
                store = try SQLiteStore.applicationStore()
            }
            timerController = try TimerController(store: store, defaults: defaults)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = language.text("storage.launch.error")
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApplication.shared.terminate(nil)
            return
        }

        self.timerController = timerController
        historyWindowController = HistoryWindowController(timer: timerController, language: language)
        let openHistory: () -> Void = { [weak self] in self?.historyWindowController?.show() }
        let openTimer: () -> Void = { [weak self] in self?.mainWindowController?.show() }
        let openAnalytics: () -> Void = { [weak self] in self?.analyticsWindowController?.show() }

        mainWindowController = MainWindowController(
            timer: timerController, language: language, openHistory: openHistory, openAnalytics: openAnalytics
        )
        analyticsWindowController = AnalyticsWindowController(
            timer: timerController, language: language, openTimer: openTimer, openHistory: openHistory
        )
        menuBarController = MenuBarController(
            timer: timerController, language: language,
            openMainWindow: openTimer, openHistory: openHistory, openAnalytics: openAnalytics
        )

        configureMainMenu(language: language)
        language.observeSelection { [weak self, weak language] in
            if let language { self?.configureMainMenu(language: language) }
        }

        if benchmarkRunning { timerController.toggle() }
        if benchmarkPopover {
            DispatchQueue.main.async { [weak self] in
                self?.menuBarController?.showPopover()
            }
        }
        if benchmarkAnalytics || arguments.contains("--show-analytics") {
            DispatchQueue.main.async { [weak self] in self?.analyticsWindowController?.show() }
        } else if benchmarkWindow || !isBenchmark {
            DispatchQueue.main.async { [weak self] in self?.mainWindowController?.show() }
        }

        let workspace = NSWorkspace.shared
        workspace.notificationCenter.addObserver(
            self,
            selector: #selector(willSleep),
            name: NSWorkspace.willSleepNotification,
            object: workspace
        )
        workspace.notificationCenter.addObserver(
            self,
            selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification,
            object: workspace
        )
    }

    private func configureMainMenu(language: LanguageSettings) {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "Focus")
        appMenu.addItem(withTitle: language.text("menu.about"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: language.text("app.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let editMenu = NSMenu(title: language.text("menu.edit"))
        for (key, action, shortcut) in [
            ("menu.cut", "cut:", "x"), ("menu.copy", "copy:", "c"),
            ("menu.paste", "paste:", "v"), ("menu.selectAll", "selectAll:", "a")
        ] {
            editMenu.addItem(withTitle: language.text(key), action: NSSelectorFromString(action), keyEquivalent: shortcut)
        }
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        menu.addItem(editItem)

        let windowMenu = NSMenu(title: language.text("menu.window"))
        for (key, action, shortcut) in [
            ("timer.window", #selector(showTimer), "1"),
            ("analytics.title", #selector(showAnalytics), "2"),
            ("history.title", #selector(showHistory), "3")
        ] {
            let item = windowMenu.addItem(withTitle: language.text(key), action: action, keyEquivalent: shortcut)
            item.target = self
        }
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: language.text("menu.close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: language.text("menu.minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApplication.shared.mainMenu = menu
        NSApplication.shared.windowsMenu = windowMenu
    }

    @objc private func showTimer() { mainWindowController?.show() }
    @objc private func showAnalytics() { analyticsWindowController?.show() }
    @objc private func showHistory() { historyWindowController?.show() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isBenchmark else { return false }
        mainWindowController?.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard timerController?.prepareToQuit() != false else {
            mainWindowController?.show()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let benchmarkDatabaseURL {
            try? FileManager.default.removeItem(at: benchmarkDatabaseURL)
        }
    }

    @objc private func willSleep(_ notification: Notification) {
        timerController?.pauseForSystemSleep()
    }

    @objc private func didWake(_ notification: Notification) {
        timerController?.refresh()
    }

    /// Only the isolated, explicitly requested analytics benchmark gets
    /// representative fixture rows. The user's on-disk database is untouched.
    private func seedAnalyticsBenchmark(_ store: SQLiteStore) throws {
        let now = Date()
        let calendar = Calendar.current
        let projects = [
            FocusProject(id: UUID(), name: "Development", color: .purple, createdAt: now, archivedAt: nil),
            FocusProject(id: UUID(), name: "Study", color: .teal, createdAt: now, archivedAt: nil),
            FocusProject(id: UUID(), name: "Writing", color: .blue, createdAt: now, archivedAt: nil)
        ]
        for project in projects { try store.saveProject(project) }
        let state = StoredTimerState(
            checkpoint: TimerEngine().checkpoint(at: 0), selectedProjectID: nil,
            activeSession: nil, activeSegment: nil
        )

        let today = calendar.startOfDay(for: now)
        for offset in stride(from: 0, through: 120, by: 2) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            for index in 0..<(offset % 3 + 1) {
                guard let start = calendar.date(byAdding: .hour, value: 9 + index * 2, to: day),
                      start < now.addingTimeInterval(-1500) else { continue }
                let duration = Double(900 + index * 300)
                let end = start.addingTimeInterval(duration)
                let session = FocusSession(
                    id: UUID(), projectID: projects[(offset + index) % projects.count].id,
                    startedAt: start, plannedDuration: 1500, actualDuration: duration,
                    endedAt: end, status: duration == 1500 ? .completed : .endedEarly
                )
                let segment = FocusSegment(
                    id: UUID(), sessionID: session.id, startedAt: start,
                    endedAt: end, actualDuration: duration
                )
                try store.saveTimer(state, session: session, segment: segment)
            }
        }
    }
}
