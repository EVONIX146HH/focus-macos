import Foundation
import Observation
import UserNotifications

enum NotificationPermission: Equatable {
    case unknown, notDetermined, authorized, denied
}

@MainActor
@Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    private(set) var permission: NotificationPermission = .unknown
    private(set) var failed = false
    @ObservationIgnored private var center: UNUserNotificationCenter?
    let canConfigure: Bool

    init(canConfigure: Bool) {
        self.canConfigure = canConfigure
        super.init()
    }

    private func notificationCenter() -> UNUserNotificationCenter {
        if let center { return center }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        self.center = center
        return center
    }

    private func updatePermission(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: permission = .notDetermined
        case .denied: permission = .denied
        case .authorized, .provisional, .ephemeral: permission = .authorized
        @unknown default: permission = .unknown
        }
    }

    func refresh() {
        guard canConfigure else { return }
        Task { [weak self] in
            guard let self else { return }
            let settings = await self.notificationCenter().notificationSettings()
            self.updatePermission(settings.authorizationStatus)
        }
    }

    /// Authorization is requested only after an explicit user action in Settings.
    func requestPermission() {
        guard canConfigure else { return }
        Task { [weak self] in
            guard let self else { return }
            let center = self.notificationCenter()
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
                self.failed = false
            } catch { self.failed = true }
            self.updatePermission(await center.notificationSettings().authorizationStatus)
        }
    }

    func intervalFinished(_ phase: TimerPhase, preferences: NotificationPreferences, language: LanguageSettings) {
        guard canConfigure, preferences.includes(phase) else { return }
        deliver(
            title: language.text(phase == .focus ? "notification.focus.title" : "notification.break.title"),
            body: language.text(phase == .focus ? "notification.focus.body" : "notification.break.body"),
            sound: preferences.sound
        )
    }

    func test(preferences: NotificationPreferences, language: LanguageSettings) {
        guard canConfigure, preferences.enabled else { return }
        deliver(title: language.text("notification.test.title"), body: language.text("notification.test.body"), sound: preferences.sound)
    }

    private func deliver(title: String, body: String, sound: Bool) {
        Task { [weak self] in
            guard let self else { return }
            let center = self.notificationCenter()
            self.updatePermission(await center.notificationSettings().authorizationStatus)
            guard self.permission == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = sound ? .default : nil
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            do {
                try await center.add(request)
                self.failed = false
            } catch { self.failed = true }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }
}
