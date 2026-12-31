// Records a new global shortcut: keys with modifiers, or modifiers alone, with left and right kept apart.
import AppKit
import SwiftUI
import TalkspunModel

struct ShortcutRow: View {
    @Bindable var model: AppModel
    @WrapperState private var recorder = ShortcutRecorder()

    var body: some View {
        Row("Shortcut", self.recorder.isRecording ? self.recorder.hint : self.model.typing == .granted ? "Works in every app." : "Needs typing access, see below.") {
            HStack(spacing: 12) {
                if self.recorder.isRecording {
                    if self.recorder.held.modifiers.isEmpty {
                        Text("Press the new keys").font(.system(size: 14, weight: .medium)).foregroundStyle(.ink)
                    } else {
                        Keycaps(shortcut: self.recorder.held)
                    }
                    Button("Cancel") { self.recorder.stop() }.buttonStyle(.app(.secondary, .small))
                } else {
                    Keycaps(shortcut: self.model.preferences.shortcut)
                    Button("Change") {
                        self.recorder.start(pause: self.model.actions.setRecordingShortcut) { self.model.preferences.shortcut = $0 }
                    }
                    .buttonStyle(.app(.secondary, .small))
                }
            }
        }
        .onDisappear { self.recorder.stop() }
    }
}

@Observable
final class ShortcutRecorder {
    private(set) var isRecording = false
    /// The modifiers down right now, shown as they are pressed.
    private(set) var held = Shortcut(modifiers: [])
    private(set) var hint = ""

    private static let invitation = "A key with ⌃, ⌥ or ⌘, an F key, or modifiers alone. Escape cancels."

    @ObservationIgnored private var monitor: Any?
    /// The most modifiers held at once. A shortcut of modifiers alone counts when all of them are released.
    @ObservationIgnored private var most: Set<Shortcut.Modifier> = []
    @ObservationIgnored private var pause: (Bool) -> Void = { _ in }
    @ObservationIgnored private var save: (Shortcut) -> Void = { _ in }

    func start(pause: @escaping (Bool) -> Void, save: @escaping (Shortcut) -> Void) {
        guard !self.isRecording else { return }
        self.pause = pause
        self.save = save
        self.hint = Self.invitation
        self.isRecording = true
        pause(true)
        self.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            self?.take(event)
            return nil
        }
    }

    func stop() {
        guard self.isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        self.monitor = nil
        self.held = Shortcut(modifiers: [])
        self.most = []
        self.isRecording = false
        self.pause(false)
    }

    private func take(_ event: NSEvent) {
        var modifiers = Self.modifiers(in: event.modifierFlags)
        if event.type == .flagsChanged {
            self.held = Shortcut(modifiers: modifiers)
            if modifiers.count >= self.most.count { self.most = modifiers }
            if modifiers.isEmpty, !self.most.isEmpty { self.finish(Shortcut(modifiers: self.most)) }
            return
        }
        guard !event.isARepeat else { return }
        if event.keyCode == 53, modifiers.isEmpty { return self.stop() }
        // macOS reports fn for every F key and arrow, although nobody pressed it.
        if Self.names[event.keyCode] != nil { modifiers.remove(.function) }
        let label = Self.names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
        self.finish(Shortcut(keyCode: event.keyCode, keyLabel: label, modifiers: modifiers))
    }

    private func finish(_ shortcut: Shortcut) {
        guard shortcut.isUsable else {
            self.most = []
            self.hint = "\(shortcut.keyLabel ?? "That key") alone would fire while you type. Add ⌃, ⌥ or ⌘."
            return
        }
        self.save(shortcut)
        self.stop()
    }

    /// The device bits tell left from right. The usual flags do not.
    static func modifiers(in flags: NSEvent.ModifierFlags) -> Set<Shortcut.Modifier> {
        let bits: [(UInt, Shortcut.Modifier)] = [
            (0x0001, .leftControl), (0x2000, .rightControl), (0x0002, .leftShift), (0x0004, .rightShift),
            (0x0008, .leftCommand), (0x0010, .rightCommand), (0x0020, .leftOption), (0x0040, .rightOption),
        ]
        var result = Set(bits.filter { flags.rawValue & $0.0 != 0 }.map(\.1))
        if flags.contains(.function) { result.insert(.function) }
        return result
    }

    private static let names: [UInt16: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Escape", 117: "Forward Delete", 76: "Enter",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
}
