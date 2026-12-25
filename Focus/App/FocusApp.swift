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

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        let benchmarkRunning = arguments.contains("--benchmark-running")
        let benchmarkPopover = arguments.contains("--benchmark-popover")
        let benchmarkWindow = arguments.contains("--benchmark-window")
        let isBenchmark = benchmarkRunning || benchmarkPopover || benchmarkWindow
        let defaults: UserDefaults? = isBenchmark ? nil : .standard
        let timerController = TimerController(defaults: defaults)
        let language = LanguageSettings(defaults: defaults)
        self.timerController = timerController
        let mainWindowController = MainWindowController(timer: timerController, language: language)
        self.mainWindowController = mainWindowController
        menuBarController = MenuBarController(timer: timerController, language: language) { [weak mainWindowController] in
            mainWindowController?.show()
        }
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

    func applicationWillTerminate(_ notification: Notification) {
        timerController?.pauseForSystemSleep()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep(_ notification: Notification) {
        timerController?.pauseForSystemSleep()
    }

    @objc private func didWake(_ notification: Notification) {
        timerController?.refresh()
    }
}
