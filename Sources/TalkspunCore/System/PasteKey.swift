// Which physical key is "V" right now, and the events that press ⌘V or type text without the clipboard.
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.hidsystem

enum PasteKey {
    private static let qwertyV = CGKeyCode(kVK_ANSI_V)

    @MainActor static var current: CGKeyCode {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return self.qwertyV }
        return self.code(inLayout: Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data)
    }

    // Adapted from FluidVoice (GPLv3), PasteKeyCodeResolver.swift.
    /// Asks the layout with ⌘ held, because that can differ from what the key types: "Dvorak - QWERTY ⌘" goes back to
    /// QWERTY and Cyrillic layouts go to Latin letters.
    static func code(inLayout layout: Data?, keyboardType: UInt32 = UInt32(LMGetKbdType())) -> CGKeyCode {
        guard let layout, !layout.isEmpty else { return self.qwertyV }
        return layout.withUnsafeBytes { bytes in
            let table = bytes.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self)
            var typed = [UniChar](repeating: 0, count: 4)
            for key in UInt16(0)..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                let status = UCKeyTranslate(
                    table, key, UInt16(kUCKeyActionDisplay), UInt32(cmdKey >> 8), keyboardType,
                    UInt32(kUCKeyTranslateNoDeadKeysMask), &deadKeys, typed.count, &length, &typed
                )
                if status == noErr, length == 1, typed[0] == UInt16(UInt8(ascii: "v")) { return key }
            }
            return self.qwertyV
        }
    }

    /// ⌘V, down and up. The flags are complete, so a modifier the user still holds cannot turn it into ⌥⌘V.
    /// The last event lets go of ⌘. Without it macOS believes ⌘ is held until the next real key, and a click before that
    /// can become a ⌘-click. `held` is what the user really holds.
    static func events(key: CGKeyCode, held: CGEventFlags = []) -> [CGEvent] {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Flutter apps look only at the "left Command" bit, not at the general one.
        let command: CGEventFlags = [.maskCommand, CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))]
        let steps = [(key, true, command), (key, false, command), (CGKeyCode(kVK_Command), false, held)]
        return steps.compactMap { key, isDown, flags in
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
            return event
        }
    }

    @MainActor static func press() -> Bool {
        let events = self.events(key: self.current, held: CGEventSource.flagsState(.hidSystemState))
        guard events.count == 3 else { return false }
        for event in events { event.post(tap: .cgSessionEventTap) }
        return true
    }

    /// Types the text as key events for one process. Slower to appear and easier for apps to get wrong than a paste.
    static func type(_ text: String, into process: pid_t) -> Bool {
        let chunks = self.chunks(of: text)
        guard !chunks.isEmpty else { return false }
        var events: [CGEvent] = []
        for chunk in chunks {
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown) else { return false }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
                events.append(event)
            }
        }
        for event in events { event.postToPid(process) }
        return true
    }

    /// One event holds a limited amount of text. A character is never split, or emoji would break.
    static func chunks(of text: String, limit: Int = 200) -> [[UniChar]] {
        var chunks: [[UniChar]] = []
        for character in text {
            // A chat app may interpret a typed line break as Send. Multiline text can only go by paste.
            if character.isNewline { return [] }
            let units = Array(character.utf16)
            if let last = chunks.last, last.count + units.count <= limit {
                chunks[chunks.count - 1] += units
            } else {
                chunks.append(units)
            }
        }
        return chunks
    }
}
