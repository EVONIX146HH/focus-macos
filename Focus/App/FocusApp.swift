import AppKit

@main
struct FocusApp {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var timerController: TimerController?
    private var menuBarController: MenuBarController?
    private var mainWindowController: MainWindowController?
    private var workspaceWindowController: WorkspaceWindowController?
    private var hotKeys: GlobalHotKeys?
    private var widgetBridge: WidgetBridge?
    private var widgetPreviewController: WidgetPreviewController?
    private var pendingWidgetRoutes: [WidgetRoute] = []
    private let windowPresentation = WindowPresentation()
    private var benchmarkDatabaseURL: URL?
    private var benchmarkWidgetDirectory: URL?
    private var isBenchmark = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--verify-completion-sound"), arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            Task {
                await verifyCompletionSound(reportURL: url)
                NSApplication.shared.terminate(nil)
            }
            return
        }
        if let index = arguments.firstIndex(of: "--verify-system"), arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            Task {
                await verifySystemIntegrations(reportURL: url, language: LanguageSettings(defaults: nil))
                NSApplication.shared.terminate(nil)
            }
            return
        }
        let benchmarkIdle = arguments.contains("--benchmark-idle")
        let benchmarkRunning = arguments.contains("--benchmark-running")
        let benchmarkPopover = arguments.contains("--benchmark-popover")
        let benchmarkWindow = arguments.contains("--benchmark-window")
        let benchmarkCloseAnalytics = arguments.contains("--benchmark-close-analytics")
        let benchmarkAnalytics = arguments.contains("--benchmark-analytics") || benchmarkCloseAnalytics
        let benchmarkSettings = arguments.contains("--benchmark-settings")
        let benchmarkHistory = arguments.contains("--benchmark-history")
        let benchmarkTasks = arguments.contains("--benchmark-tasks")
        let benchmarkInsights = arguments.contains("--benchmark-insights")
        let benchmarkWidgets = arguments.contains("--benchmark-widgets")
        isBenchmark = benchmarkIdle || benchmarkRunning || benchmarkPopover || benchmarkWindow || benchmarkAnalytics || benchmarkSettings || benchmarkHistory || benchmarkWidgets
        let defaults: UserDefaults? = isBenchmark ? nil : .standard
        let language = LanguageSettings(defaults: defaults)
        let preferences = PreferencesStore(defaults: defaults)
        if isBenchmark {
            if arguments.contains("--benchmark-goals") {
                preferences.update {
                    $0.dailyGoalMinutes = benchmarkWidgets ? 180 : 90
                    $0.weeklyGoalMinutes = 540
                }
            }
            if let index = arguments.firstIndex(of: "--benchmark-language"), arguments.indices.contains(index + 1),
               let selection = AppLanguage(rawValue: arguments[index + 1]) {
                language.select(selection)
            }
            if let index = arguments.firstIndex(of: "--benchmark-theme"), arguments.indices.contains(index + 1),
               let theme = LumaTheme(rawValue: arguments[index + 1]) {
                preferences.update { $0.theme = theme }
            }
            if let index = arguments.firstIndex(of: "--benchmark-appearance"), arguments.indices.contains(index + 1),
               let appearance = LumaAppearance(rawValue: arguments[index + 1]) {
                preferences.update { $0.appearance = appearance }
            }
        }
        applyAppearance(preferences.value.appearance)
        windowPresentation.setTheme(preferences.value.theme)
        let notifications = NotificationService(canConfigure: !isBenchmark)
        let loginItem = LoginItemService(canConfigure: !isBenchmark)
        let hotKeys = GlobalHotKeys(canConfigure: !isBenchmark)
        self.hotKeys = hotKeys
        let timerController: TimerController

        do {
            let store: SQLiteStore
            if isBenchmark {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("focus-benchmark-\(UUID().uuidString).sqlite3")
                benchmarkDatabaseURL = url
                store = try SQLiteStore(path: url.path)
                if benchmarkAnalytics || benchmarkHistory || benchmarkTasks || benchmarkWidgets {
                    try seedAnalyticsBenchmark(store, includingTasks: benchmarkTasks, includingInsights: benchmarkInsights)
                }
            } else {
                store = try SQLiteStore.applicationStore()
            }
            timerController = try TimerController(
                store: store, defaults: defaults, configuration: preferences.value.intervals.configuration
            )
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
        preferences.onChange = { [weak self, weak timerController] old, new in
            if old.intervals != new.intervals { timerController?.updateConfiguration(new.intervals.configuration) }
            if old.theme != new.theme {
                self?.menuBarController?.updateTheme(new.theme)
                self?.windowPresentation.setTheme(new.theme)
            }
            if old.appearance != new.appearance { self?.applyAppearance(new.appearance) }
        }
        timerController.observeIntervalCompletion { [weak notifications, weak preferences, weak language] phase in
            guard let preferences, let language else { return }
            notifications?.intervalFinished(phase, preferences: preferences.value.notifications, language: language)
        }
        let openHistory: () -> Void = { [weak self] in self?.workspaceWindowController?.showHistory() }
        let openTimer: () -> Void = { [weak self] in self?.mainWindowController?.show() }
        let openAnalytics: () -> Void = { [weak self] in self?.workspaceWindowController?.showAnalytics() }
        let openSettings: () -> Void = { [weak self] in self?.workspaceWindowController?.showSettings() }

        mainWindowController = MainWindowController(
            timer: timerController, language: language, preferences: preferences, windowPresentation: windowPresentation,
            openHistory: openHistory, openAnalytics: openAnalytics, openSettings: openSettings
        )
        workspaceWindowController = WorkspaceWindowController(
            timer: timerController, language: language, preferences: preferences, notifications: notifications,
            loginItem: loginItem, hotKeys: hotKeys, windowPresentation: windowPresentation, openTimer: openTimer
        )
        menuBarController = MenuBarController(
            timer: timerController, language: language, preferences: preferences,
            openMainWindow: openTimer
        )
        hotKeys.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggle: self.timerController?.toggle()
            case .reset: self.timerController?.reset()
            case .skip: self.timerController?.skip()
            case .openMenu: self.menuBarController?.showPopover()
            case .analytics: self.workspaceWindowController?.showAnalytics()
            case .settings: self.workspaceWindowController?.showSettings()
            }
        }
        hotKeys.configure(preferences.value.shortcuts)
        if !isBenchmark || benchmarkWidgets {
            let bridge: WidgetBridge
            if benchmarkWidgets {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("luma-widget-benchmark-\(UUID())", isDirectory: true)
                benchmarkWidgetDirectory = directory
                bridge = WidgetBridge(timer: timerController, preferences: preferences, language: language,
                                      snapshotURL: directory.appendingPathComponent("snapshot.json"),
                                      schedulesDayRefresh: false, reloadTimeline: { _ in })
            } else {
                bridge = WidgetBridge(timer: timerController, preferences: preferences, language: language)
                NotificationCenter.default.addObserver(self, selector: #selector(widgetClockChanged(_:)),
                                                       name: .NSSystemTimeZoneDidChange, object: nil)
            }
            widgetBridge = bridge
            widgetPreviewController = WidgetPreviewController(bridge: bridge, language: language, preferences: preferences,
                windowPresentation: windowPresentation, openRoute: { [weak self] in self?.handleWidgetRoute($0) })
            for route in pendingWidgetRoutes { handleWidgetRoute(route) }
            pendingWidgetRoutes.removeAll()
        }

        configureMainMenu(language: language)
        language.observeSelection { [weak self, weak language] in
            if let language { self?.configureMainMenu(language: language) }
        }

        if isBenchmark, let index = arguments.firstIndex(of: "--benchmark-phase"),
           arguments.indices.contains(index + 1), let phase = TimerPhase(rawValue: arguments[index + 1]) {
            timerController.selectPhase(phase)
        }
        if isBenchmark, arguments.contains("--benchmark-flow") { timerController.selectMode(.flow) }
        if isBenchmark, benchmarkTasks, let project = timerController.activeProjects.first,
           let task = timerController.tasks(for: project.id).first(where: { !$0.isCompleted }) {
            timerController.selectProject(project.id)
            timerController.selectTask(task.id)
        }
        if benchmarkRunning { timerController.toggle() }
        if benchmarkPopover {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.menuBarController?.showPopover()
            }
        }
        if benchmarkAnalytics || arguments.contains("--show-analytics") {
            DispatchQueue.main.async { [weak self] in self?.workspaceWindowController?.showAnalytics() }
            if benchmarkCloseAnalytics {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    self?.workspaceWindowController?.close()
                }
            }
        } else if benchmarkHistory {
            DispatchQueue.main.async { [weak self] in self?.workspaceWindowController?.showHistory() }
        } else if benchmarkSettings || arguments.contains("--show-settings") {
            DispatchQueue.main.async { [weak self] in self?.workspaceWindowController?.showSettings() }
        } else if benchmarkWidgets || arguments.contains("--show-widgets") {
            DispatchQueue.main.async { [weak self] in self?.widgetPreviewController?.show() }
        } else if benchmarkWindow || arguments.contains("--show-window") {
            DispatchQueue.main.async { [weak self] in self?.mainWindowController?.show() }
        }

        if benchmarkPopover, let index = arguments.firstIndex(of: "--benchmark-position-report"),
           arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if let report = self?.menuBarController?.benchmarkPositionReport {
                    try? report.write(to: url, atomically: true, encoding: .utf8)
                }
                NSApplication.shared.terminate(nil)
            }
        }

        if isBenchmark, let index = arguments.firstIndex(of: "--benchmark-live-space-report"),
           arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            // Deliberately keep this one process running while a separate test
            // window enters full screen. This path is used only by the diagnostic.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.menuBarController?.showPopover()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, let report = self.menuBarController?.benchmarkPositionReport else { return }
                let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
                try? "Before transition: PID \(ProcessInfo.processInfo.processIdentifier), frontmost \(front)\n\(report)\n".write(to: url, atomically: true, encoding: .utf8)
                self.menuBarController?.closePopover()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
                self?.menuBarController?.showPopover()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.5) { [weak self] in
                if let report = self?.menuBarController?.benchmarkPositionReport {
                    let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
                    try? (previous + "After transition: PID \(ProcessInfo.processInfo.processIdentifier), frontmost \(front)\n\(report)\n").write(to: url, atomically: true, encoding: .utf8)
                }
                NSApplication.shared.terminate(nil)
            }
        }

        // A local visual diagnostic of the app's own isolated view, never the desktop.
        if isBenchmark, let index = arguments.firstIndex(of: "--benchmark-render"),
           arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: arguments[index + 1])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, let view = self.workspaceWindowController?.benchmarkContentView
                    ?? self.widgetPreviewController?.benchmarkContentView
                    ?? self.mainWindowController?.benchmarkContentView
                    ?? self.menuBarController?.benchmarkContentView else { return }
                if let sizeIndex = arguments.firstIndex(of: "--benchmark-render-size"),
                   arguments.indices.contains(sizeIndex + 1) {
                    let size = arguments[sizeIndex + 1].split(separator: "x").compactMap { Double($0) }
                    if size.count == 2, size[0].isFinite, size[1].isFinite,
                       (430...2400).contains(size[0]), (390...1600).contains(size[1]) {
                        view.window?.setContentSize(NSSize(width: size[0], height: size[1]))
                    }
                }
                let temporaryWindow: NSWindow?
                if view.window == nil {
                    let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
                    window.contentView = view
                    window.displayIfNeeded()
                    temporaryWindow = window
                } else { temporaryWindow = nil }
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try? bitmap.representation(using: .png, properties: [:])?.write(to: url, options: .atomic)
                }
                withExtendedLifetime(temporaryWindow) {}
                NSApplication.shared.terminate(nil)
            }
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
        workspace.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: workspace
        )
    }

    private func applyAppearance(_ appearance: LumaAppearance) {
        switch appearance {
        case .system: NSApplication.shared.appearance = nil
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func configureMainMenu(language: LanguageSettings) {
        let menu = NSMenu()
        let appMenu = NSMenu(title: "Luma")
        appMenu.addItem(withTitle: language.text("menu.about"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: language.text("settings.title") + "…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        if widgetPreviewController != nil {
            let widgetsItem = appMenu.addItem(withTitle: language.text("widget.preview") + "…", action: #selector(showWidgets), keyEquivalent: "")
            widgetsItem.target = self
        }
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
    @objc private func showAnalytics() { workspaceWindowController?.showAnalytics() }
    @objc private func showHistory() { workspaceWindowController?.showHistory() }
    @objc private func showSettings() { workspaceWindowController?.showSettings() }
    @objc private func showWidgets() { widgetPreviewController?.show() }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let route = WidgetRoute(url: url) else { continue }
            if widgetBridge == nil { pendingWidgetRoutes.append(route) }
            else { handleWidgetRoute(route) }
        }
    }

    private func handleWidgetRoute(_ route: WidgetRoute) {
        guard !isBenchmark else { return }
        switch route {
        case .timer: mainWindowController?.show()
        case .analytics: workspaceWindowController?.showAnalytics()
        case let .control(action, token): widgetBridge?.perform(action, token: token)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isBenchmark else { return false }
        if windowPresentation.hasWindows && flag { return true }
        workspaceWindowController?.showAnalytics()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard timerController?.prepareToQuit() != false else {
            mainWindowController?.show()
            return .terminateCancel
        }
        widgetBridge?.publish(force: true)
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys?.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let benchmarkDatabaseURL {
            try? FileManager.default.removeItem(at: benchmarkDatabaseURL)
        }
        if let benchmarkWidgetDirectory {
            try? FileManager.default.removeItem(at: benchmarkWidgetDirectory)
        }
    }

    @objc private func activeSpaceChanged(_ notification: Notification) {
        menuBarController?.closePopover()
    }

    @objc private func willSleep(_ notification: Notification) {
        timerController?.pauseForSystemSleep()
    }

    @objc private func widgetClockChanged(_ notification: Notification) {
        widgetBridge?.clockChanged()
    }

    @objc private func didWake(_ notification: Notification) {
        timerController?.refresh()
        widgetBridge?.clockChanged()
    }

    /// Only the isolated, explicitly requested analytics benchmark gets
    /// representative fixture rows. The user's on-disk database is untouched.
    private func seedAnalyticsBenchmark(_ store: SQLiteStore, includingTasks: Bool, includingInsights: Bool) throws {
        let now = Date()
        let calendar = Calendar.current
        let projects = [
            FocusProject(id: UUID(), name: "Development", color: .purple, createdAt: now, archivedAt: nil),
            FocusProject(id: UUID(), name: "Study", color: .teal, createdAt: now, archivedAt: nil),
            FocusProject(id: UUID(), name: "Writing", color: .blue, createdAt: now, archivedAt: nil)
        ]
        for project in projects { try store.saveProject(project) }
        var tasksByProject: [UUID: [FocusTask]] = [:]
        if includingTasks {
            let taskNames = [["Implement feature", "Review code"], ["Read chapter", "Practice exercises"], ["Draft article", "Proofread"]]
            for (project, names) in zip(projects, taskNames) {
                let tasks = names.map { FocusTask(id: UUID(), projectID: project.id, name: $0, createdAt: now, completedAt: nil) }
                for task in tasks { try store.saveTask(task) }
                tasksByProject[project.id] = tasks
            }
        }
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
                let project = projects[(offset + index) % projects.count]
                let task = tasksByProject[project.id].flatMap { $0.isEmpty ? nil : $0[index % $0.count] }
                let session = FocusSession(
                    id: UUID(), projectID: project.id,
                    startedAt: start, plannedDuration: 1500, actualDuration: duration,
                    endedAt: end, status: duration == 1500 ? .completed : .endedEarly, taskID: task?.id
                )
                let segment = FocusSegment(
                    id: UUID(), sessionID: session.id, startedAt: start,
                    endedAt: end, actualDuration: duration
                )
                try store.saveTimer(state, session: session, segment: segment)
            }
        }
        if includingInsights {
            for offset in 0..<14 {
                guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
                for (index, hour) in [10, 14, 17].enumerated() {
                    guard let start = calendar.date(byAdding: .hour, value: hour, to: day), start < now else { continue }
                    let project = projects[(offset + index) % projects.count]
                    let mode: TimerMode = index == 1 ? .flow : .pomodoro
                    let duration: TimeInterval = offset % 4 == 3 ? 900 : (index == 1 ? 3300 : 1500)
                    let end = start.addingTimeInterval(duration)
                    guard end <= now else { continue }
                    let task = tasksByProject[project.id].flatMap { $0.isEmpty ? nil : $0[index % $0.count] }
                    let session = FocusSession(
                        id: UUID(), projectID: project.id, startedAt: start,
                        plannedDuration: mode == .flow ? nil : 1500, actualDuration: duration, endedAt: end,
                        status: duration < 1500 ? .endedEarly : .completed,
                        mode: mode == .flow ? .flow : nil, taskID: task?.id
                    )
                    let segment = FocusSegment(id: UUID(), sessionID: session.id, startedAt: start,
                                               endedAt: end, actualDuration: duration)
                    try store.saveTimer(state, session: session, segment: segment)
                }
            }
        }
    }
}
