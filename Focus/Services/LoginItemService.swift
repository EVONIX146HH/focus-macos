import Observation
import ServiceManagement

enum LoginItemState: Equatable {
    case disabled, enabled, requiresApproval, unavailable
}

@MainActor
@Observable
final class LoginItemService {
    private(set) var state: LoginItemState = .disabled
    private(set) var failed = false
    let canConfigure: Bool

    init(canConfigure: Bool) {
        self.canConfigure = canConfigure
    }

    var isRegistered: Bool {
        state == .enabled || state == .requiresApproval
    }

    func refresh() {
        guard canConfigure else { return }
        switch SMAppService.mainApp.status {
        case .enabled: state = .enabled
        case .requiresApproval: state = .requiresApproval
        case .notRegistered: state = .disabled
        case .notFound: state = .unavailable
        @unknown default: state = .unavailable
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard canConfigure else { return }
        refresh()
        guard enabled != isRegistered else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            failed = false
        } catch { failed = true }
        refresh()
    }

    func openSystemSettings() {
        guard canConfigure else { return }
        SMAppService.openSystemSettingsLoginItems()
    }
}
