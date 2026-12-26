import AppKit
import SwiftUI

struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: KeyShortcut?
    let language: LanguageSettings
    let onBegin: () -> Void
    let onEnd: () -> Void
    let onRecord: (KeyShortcut) -> Void
    let onInvalid: () -> Void

    /// Reserve room for both localized button states and the assigned chord.
    var preferredWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .regular))
        let titles = [language.text("settings.shortcut.record"), language.text("settings.shortcut.press"), shortcut?.display ?? ""]
        let width = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(144, min(240, ceil(width) + 32))
    }

    func makeNSView(context: Context) -> RecordingButton {
        let button = RecordingButton()
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.wraps = false
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.target = button
        button.action = #selector(RecordingButton.beginRecording)
        return button
    }

    func updateNSView(_ button: RecordingButton, context: Context) {
        button.idleTitle = shortcut?.display ?? language.text("settings.shortcut.record")
        button.recordingTitle = language.text("settings.shortcut.press")
        button.onBegin = onBegin
        button.onEnd = onEnd
        button.onRecord = onRecord
        button.onInvalid = onInvalid
        if !button.recording {
            button.title = button.idleTitle
        }
        button.setAccessibilityLabel(language.text("settings.shortcut.record"))
        button.setAccessibilityValue(button.title)
    }
}

@MainActor
final class RecordingButton: NSButton {
    var idleTitle = ""
    var recordingTitle = ""
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var onRecord: ((KeyShortcut) -> Void)?
    var onInvalid: (() -> Void)?
    private(set) var recording = false

    override var acceptsFirstResponder: Bool { true }

    @objc func beginRecording() {
        if recording {
            finishRecording()
            return
        }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        title = recordingTitle
        onBegin?()
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if event.keyCode == 53 {
            finishRecording()
            return
        }
        guard !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: ShortcutModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }

        let specialKeys: [UInt16: String] = [
            49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 76: "⌤",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
        ]
        let characters = event.charactersIgnoringModifiers?.uppercased() ?? ""
        let label = specialKeys[event.keyCode] ?? characters
        let shortcut = KeyShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: label)
        guard shortcut.isValid else {
            onInvalid?()
            return
        }
        finishRecording()
        onRecord?(shortcut)
    }

    override func resignFirstResponder() -> Bool {
        if recording { finishRecording() }
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, recording { finishRecording() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func finishRecording() {
        guard recording else { return }
        recording = false
        title = idleTitle
        onEnd?()
    }
}
