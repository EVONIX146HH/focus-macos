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
    private var historyWindowController: HistoryWindowController?
    private var benchmarkDatabaseURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let benchmarkIdle = arguments.contains("--benchmark-idle")
        let benchmarkRunning = arguments.contains("--benchmark-running")
        let benchmarkPopover = arguments.contains("--benchmark-popover")
        let benchmarkWindow = arguments.contains("--benchmark-window")
        let isBenchmark = benchmarkIdle || benchmarkRunning || benchmarkPopover || benchmarkWindow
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
        let historyWindowController = HistoryWindowController(timer: timerController, language: language)
        self.historyWindowController = historyWindowController
        let openHistory: () -> Void = { [weak historyWindowController] in
            historyWindowController?.show()
        }
        let mainWindowController = MainWindowController(
            timer: timerController, language: language, openHistory: openHistory
        )
        self.mainWindowController = mainWindowController
        menuBarController = MenuBarController(
            timer: timerController, language: language,
            openMainWindow: { [weak mainWindowController] in mainWindowController?.show() },
            openHistory: openHistory
        )
        if benchmarkRunning { timerController.toggle() }
        if benchmarkPopover {
            DispatchQueue.main.async { [weak self] in
                self?.menuBarController?.showPopover()
            }
        }

        if benchmarkWindow || arguments.contains("--show-window") {
            DispatchQueue.main.async { [weak self] in
                self?.mainWindowController?.show()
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
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindowController?.show()
        return false
    }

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
}
