// Finds the shortcut in the stream of raw key events and decides which events other apps may still see.
// Pure state, no event tap: `ShortcutMonitor` feeds it, tests replay events into it.
import CoreGraphics
import Foundation
import IOKit.hidsystem
import TalkspunModel

struct ShortcutRecognizer {
    enum Input: Equatable {
        case keyDown(UInt16, isRepeat: Bool = false)
        case keyUp(UInt16)
        /// A modifier went up or down. The event does not say which, only the flags do.
        case flagsChanged(UInt16)
        case mouseDown
    }

    struct Reaction: Equatable {
        var event: ShortcutEvent?
        /// Swallowed events never reach the app in front.
        var swallow = false
    }

    /// Another key this soon after the modifier means typing (⌥E for é). Later it is a bump while talking, and must
    /// not throw away what was said.
    static let typingWindow: TimeInterval = 1
    private static let escape: UInt16 = 53

    var shortcut: Shortcut?
    var capturesEscape = false

    private var held: Set<Shortcut.Modifier> = []
    /// Keys whose press was swallowed. Their release must be swallowed too, and no other.
    private var swallowed: Set<UInt16> = []
    private var press: (at: TimeInterval, wasRecording: Bool)?

    init(shortcut: Shortcut? = nil) {
        self.shortcut = shortcut
    }

    /// The keys that must be physically down while a press is open. Empty without a press.
    var expectedKeys: [UInt16] {
        guard self.press != nil, let shortcut else { return [] }
        // The modifiers of ⌃D may be let go before D, so only D counts.
        return shortcut.keyCode.map { [$0] } ?? shortcut.modifiers.map(\.keyCode)
    }

    mutating func handle(_ input: Input, flags: CGEventFlags, at time: TimeInterval) -> Reaction {
        switch input {
        case .keyDown(let code, let isRepeat): self.keyDown(code, isRepeat: isRepeat, flags: flags, at: time)
        case .keyUp(let code): self.keyUp(code)
        case .flagsChanged(let code): self.flagsChanged(code, flags: flags, at: time)
        case .mouseDown: Reaction(event: self.interrupt(at: time))
        }
    }

    /// Call when a release was missed, for example during sleep or in a password field.
    /// It may end a recording, but must never start one: nobody is pressing anything now.
    mutating func releaseLostPress() -> ShortcutEvent? {
        defer { self.forget() }
        return self.press != nil && self.capturesEscape ? .released : nil
    }

    mutating func forget() {
        self.press = nil
        self.held = []
        self.swallowed = []
    }

    // MARK: - Keys

    private mutating func keyDown(_ code: UInt16, isRepeat: Bool, flags: CGEventFlags, at time: TimeInterval) -> Reaction {
        if isRepeat, self.swallowed.contains(code) { return Reaction(swallow: true) }
        let modifiers = Self.modifiers(in: flags, previous: self.held)

        // The shortcut's own modifiers may still be held, other ones make it a different shortcut such as ⌥⌘⎋.
        if code == Self.escape, self.capturesEscape, modifiers.isSubset(of: self.shortcut?.modifiers ?? []) {
            self.press = nil
            self.swallowed.insert(code)
            return Reaction(event: .cancelled, swallow: true)
        }
        if let shortcut, code == shortcut.keyCode, Self.matches(shortcut, code: code, modifiers: modifiers) {
            guard !isRepeat else { return Reaction(swallow: true) }
            self.press = (time, self.capturesEscape)
            self.swallowed.insert(code)
            return Reaction(event: .pressed, swallow: true)
        }
        // The shortcut's key goes down again without its modifiers, so its last release was missed.
        if !isRepeat, code == self.shortcut?.keyCode { return Reaction(event: self.releaseLostPress()) }
        self.swallowed.remove(code)
        return Reaction(event: self.interrupt(at: time))
    }

    /// Modifiers are ignored here: many people let go of ⌃ before D.
    private mutating func keyUp(_ code: UInt16) -> Reaction {
        guard self.swallowed.remove(code) != nil else { return Reaction() }
        guard self.press != nil, code == self.shortcut?.keyCode else { return Reaction(swallow: true) }
        self.press = nil
        return Reaction(event: .released, swallow: true)
    }

    // MARK: - Modifiers alone

    private mutating func flagsChanged(_ code: UInt16, flags: CGEventFlags, at time: TimeInterval) -> Reaction {
        guard let key = Shortcut.Modifier.allCases.first(where: { $0.keyCode == code }) else { return Reaction() }
        self.held = Self.modifiers(in: flags, changed: key, previous: self.held)
        let isDown = self.held.contains(key)
        let hidesRelease = !isDown && self.swallowed.remove(code) != nil
        guard let shortcut, shortcut.keyCode == nil, !shortcut.modifiers.isEmpty else { return Reaction(swallow: hidesRelease) }

        if self.press != nil {
            if !shortcut.modifiers.isSubset(of: self.held) {
                self.press = nil
                return Reaction(event: .released, swallow: hidesRelease)
            }
            return Reaction(event: self.held == shortcut.modifiers ? nil : self.interrupt(at: time), swallow: hidesRelease)
        }
        // Only the shortcut's own key going down starts a press. Letting go of ⇧ in ⌥⇧ also leaves ⌥ alone.
        guard isDown, shortcut.modifiers.contains(key), self.held == shortcut.modifiers else {
            return Reaction(swallow: hidesRelease)
        }
        self.press = (time, self.capturesEscape)
        self.swallowed.insert(code)
        return Reaction(event: .pressed, swallow: true)
    }

    /// Another key or a click arrived during a modifiers-only press.
    private mutating func interrupt(at time: TimeInterval) -> ShortcutEvent? {
        guard let press = self.press, self.shortcut?.keyCode == nil else { return nil }
        let isTalking = self.capturesEscape && !press.wasRecording
        if isTalking, time - press.at > Self.typingWindow { return nil }
        self.press = nil
        // A recording that was already running is none of this key's business. Without a release nothing happens to it.
        return press.wasRecording ? nil : .cancelled
    }

    // MARK: - Reading flags

    private static let families: [(mask: CGEventFlags, sides: [(bit: Int32, key: Shortcut.Modifier)])] = [
        (.maskControl, [(NX_DEVICELCTLKEYMASK, .leftControl), (NX_DEVICERCTLKEYMASK, .rightControl)]),
        (.maskAlternate, [(NX_DEVICELALTKEYMASK, .leftOption), (NX_DEVICERALTKEYMASK, .rightOption)]),
        (.maskShift, [(NX_DEVICELSHIFTKEYMASK, .leftShift), (NX_DEVICERSHIFTKEYMASK, .rightShift)]),
        (.maskCommand, [(NX_DEVICELCMDKEYMASK, .leftCommand), (NX_DEVICERCMDKEYMASK, .rightCommand)]),
        (.maskSecondaryFn, [(0, .function)]),
    ]

    /// Real keyboards set one bit per side. Remote desktops and key remappers often send only "Option is down", so the
    /// side then comes from the key that changed, or from what was already held, or is taken to be the left one.
    static func modifiers(
        in flags: CGEventFlags, changed: Shortcut.Modifier? = nil, previous: Set<Shortcut.Modifier> = []
    ) -> Set<Shortcut.Modifier> {
        var result: Set<Shortcut.Modifier> = []
        for family in self.families where flags.contains(family.mask) {
            let marked = family.sides.filter { flags.rawValue & UInt64($0.bit) != 0 }.map(\.key)
            if !marked.isEmpty {
                result.formUnion(marked)
                continue
            }
            let all = Set(family.sides.map(\.key))
            var sides = previous.intersection(all)
            if let changed, all.contains(changed) {
                // Still "down" although this key was already held: the other side keeps it down, this one went up.
                if sides.count > 1 { sides.remove(changed) } else { sides.insert(changed) }
            }
            result.formUnion(sides.isEmpty ? [family.sides[0].key] : sides)
        }
        return result
    }

    /// macOS sets the fn flag on F-keys, arrows and the keys around them even when fn is not pressed.
    private static let impliesFunction: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        114, 115, 116, 117, 119, 121, 123, 124, 125, 126,
    ]

    private static func matches(_ shortcut: Shortcut, code: UInt16, modifiers: Set<Shortcut.Modifier>) -> Bool {
        guard shortcut.isUsable else { return false }
        guard self.impliesFunction.contains(code) else { return modifiers == shortcut.modifiers }
        return modifiers.subtracting([.function]) == shortcut.modifiers.subtracting([.function])
    }
}
