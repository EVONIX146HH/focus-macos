import Carbon.HIToolbox
import Observation

enum ShortcutAssignmentResult: Equatable {
    case success, invalid, duplicate, unavailable
}

/// Carbon registers only the user's chosen global chords. No keyboard event
/// tap, accessibility permission, polling or background key monitoring.
@MainActor
@Observable
final class GlobalHotKeys {
    private static let signature: OSType = 0x464F4353 // FOCS
    private(set) var unavailable: Set<ShortcutAction> = []
    @ObservationIgnored private var configured: [ShortcutAction: KeyShortcut] = [:]
    @ObservationIgnored private var registrations: [ShortcutAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var pressed: Set<ShortcutAction> = []
    @ObservationIgnored private var suspended = false
    @ObservationIgnored var onAction: ((ShortcutAction) -> Void)?
    let canConfigure: Bool

    init(canConfigure: Bool = true) {
        self.canConfigure = canConfigure
    }

    func configure(_ shortcuts: [ShortcutAction: KeyShortcut]) {
        configured = shortcuts
        guard canConfigure, !suspended else { return }
        unregister()
        unavailable = []
        guard !shortcuts.isEmpty else { return }
        guard installHandler() else {
            unavailable = Set(shortcuts.keys)
            return
        }

        for action in ShortcutAction.allCases {
            guard let shortcut = shortcuts[action] else { continue }
            var reference: EventHotKeyRef?
            let identifier = EventHotKeyID(signature: Self.signature, id: action.registrationID)
            let result = RegisterEventHotKey(
                shortcut.keyCode, carbonModifiers(shortcut.modifiers), identifier,
                GetApplicationEventTarget(), 0, &reference
            )
            if result == noErr, let reference {
                registrations[action] = reference
            } else {
                unavailable.insert(action)
            }
        }
        if registrations.isEmpty { unregister() }
    }

    func assign(
        _ shortcut: KeyShortcut?, to action: ShortcutAction, preferences: PreferencesStore
    ) -> ShortcutAssignmentResult {
        let previous = preferences.value.shortcuts
        if let shortcut {
            guard shortcut.isValid else { return .invalid }
            guard !previous.contains(where: { $0.key != action && $0.value.matches(shortcut) }) else {
                return .duplicate
            }
        }
        var candidate = previous
        candidate[action] = shortcut
        configure(candidate)
        if shortcut != nil, unavailable.contains(action) {
            configure(previous)
            return .unavailable
        }
        preferences.update { $0.shortcuts = candidate }
        return .success
    }

    /// Avoid intercepting the chord that is being recorded in the Settings window.
    func suspendForRecording() {
        guard !suspended else { return }
        suspended = true
        unregister()
    }

    func resumeAfterRecording() {
        guard suspended else { return }
        suspended = false
        configure(configured)
    }

    func stop() { unregister() }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let result = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let result = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
                )
                guard result == noErr, identifier.signature == 0x464F4353 else {
                    return OSStatus(eventNotHandledErr)
                }
                let actionID = identifier.id
                let isPressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let manager = Unmanaged<GlobalHotKeys>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { manager.handle(actionID, isPressed: isPressed) }
                return noErr
            },
            eventTypes.count, &eventTypes, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        return result == noErr
    }

    private func handle(_ actionID: UInt32, isPressed: Bool) {
        guard let action = ShortcutAction.allCases.first(where: { $0.registrationID == actionID }) else { return }
        if isPressed {
            if pressed.insert(action).inserted { onAction?(action) }
        } else {
            pressed.remove(action)
        }
    }

    private func unregister() {
        for reference in registrations.values { UnregisterEventHotKey(reference) }
        registrations.removeAll()
        pressed.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func carbonModifiers(_ modifiers: ShortcutModifiers) -> UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }
}
