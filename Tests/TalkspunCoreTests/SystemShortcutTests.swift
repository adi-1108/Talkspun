// The shortcut from raw key events to start, stop and cancel. No event tap, no permission, no real keys.
import AppKit
import TalkspunModel
import Testing
@testable import TalkspunCore

/// Plays the app: feeds events to the recognizer and its reports to the gesture, and "records" as told.
private struct Desk {
    var recognizer: ShortcutRecognizer
    var gesture: ShortcutGesture
    var time: TimeInterval = 100
    var recording = false { didSet { self.recognizer.capturesEscape = self.recording } }
    var commands: [ShortcutGesture.Command] = []
    /// True for every event that other apps did not get.
    var hidden: [Bool] = []

    init(_ shortcut: Shortcut = .standard, _ activation: Shortcut.Activation = .automatic) {
        self.recognizer = ShortcutRecognizer(shortcut: shortcut)
        self.gesture = ShortcutGesture(activation: activation)
    }

    mutating func send(_ input: ShortcutRecognizer.Input, _ flags: CGEventFlags = [], after delay: TimeInterval = 0.05) {
        self.time += delay
        let reaction = self.recognizer.handle(input, flags: flags, at: self.time)
        self.hidden.append(reaction.swallow)
        self.report(reaction.event)
    }

    mutating func report(_ event: ShortcutEvent?) {
        guard let event, let command = self.gesture.handle(event, at: self.time, recording: self.recording) else { return }
        self.commands.append(command)
        self.recording = command == .start
    }

    mutating func hold(for seconds: TimeInterval) {
        self.send(.flagsChanged(61), .rightOption)
        self.send(.flagsChanged(61), after: seconds)
    }
}

private extension CGEventFlags {
    static let leftOption = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)
    static let rightOption = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
    static let leftControl = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x1)
    static let rightShift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x4)
}

@Suite struct SystemShortcutTests {
    private let e: UInt16 = 14, d: UInt16 = 2, escape: UInt16 = 53

    // MARK: - Automatic, hold, toggle

    @Test func automaticTapStartsAndNextTapStops() {
        var desk = Desk()
        desk.hold(for: 0.1)
        #expect(desk.commands == [.start])
        desk.hold(for: 0.1)
        #expect(desk.commands == [.start, .stop])
    }

    @Test func automaticHoldStopsOnRelease() {
        var desk = Desk()
        desk.hold(for: 2)
        #expect(desk.commands == [.start, .stop])
    }

    @Test func automaticLongPressAlsoEndsARunningRecording() {
        var desk = Desk()
        desk.hold(for: 0.1)
        desk.hold(for: 2)
        #expect(desk.commands == [.start, .stop])
    }

    @Test func holdStopsEvenAfterAQuickTap() {
        var desk = Desk(.standard, .hold)
        desk.hold(for: 0.05)
        #expect(desk.commands == [.start, .stop])
    }

    @Test func toggleActsOnReleaseForAnyLength() {
        var desk = Desk(.standard, .toggle)
        desk.send(.flagsChanged(61), .rightOption)
        #expect(desk.commands.isEmpty)
        desk.send(.flagsChanged(61), after: 1.5)
        #expect(desk.commands == [.start])
        desk.hold(for: 0.1)
        #expect(desk.commands == [.start, .stop])
    }

    @Test(arguments: Shortcut.Activation.allCases) func fastRepeatsAlwaysPairUp(_ activation: Shortcut.Activation) {
        var desk = Desk(.standard, activation)
        for _ in 0..<20 { desk.hold(for: 0.02) }
        let pairs = activation == .hold ? 20 : 10
        #expect(desk.commands == Array(repeating: [.start, .stop], count: pairs).flatMap { $0 })
    }

    @Test func recordingThatEndedByItselfIsNotStopped() {
        for activation in Shortcut.Activation.allCases {
            var desk = Desk(.standard, activation)
            desk.recording = true
            desk.send(.flagsChanged(61), .rightOption)
            desk.recording = false
            desk.send(.flagsChanged(61), after: 1)
            #expect(desk.commands.isEmpty, "\(activation)")
        }
    }

    @Test func changingTheActivationForgetsTheOpenPress() {
        var gesture = ShortcutGesture(activation: .hold)
        #expect(gesture.handle(.pressed, at: 0, recording: false) == .start)
        gesture.activation = .toggle
        #expect(gesture.handle(.released, at: 1, recording: true) == nil)
    }

    // MARK: - Typing with the modifier

    @Test(arguments: Shortcut.Activation.allCases) func optionEStillTypes(_ activation: Shortcut.Activation) {
        var desk = Desk(.standard, activation)
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.keyDown(self.e), .rightOption)
        desk.send(.keyUp(self.e), .rightOption)
        desk.send(.flagsChanged(61))
        #expect(!desk.recording)
        #expect(desk.commands == (activation == .toggle ? [] : [.start, .cancel]))
        // Only the modifier itself is hidden, the letter arrives.
        #expect(desk.hidden == [true, false, false, true])
        desk.hold(for: 0.1)
        #expect(desk.commands.last == (activation == .hold ? .stop : .start))
    }

    @Test(arguments: Shortcut.Activation.allCases) func typingDoesNotDisturbARunningRecording(_ activation: Shortcut.Activation) {
        var desk = Desk(.standard, activation)
        desk.recording = true
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.keyDown(self.e), .rightOption, after: 1.5)
        desk.send(.keyUp(self.e), .rightOption)
        desk.send(.flagsChanged(61))
        #expect(desk.commands.isEmpty && desk.recording)
        desk.hold(for: 0.1)
        #expect(desk.commands == [.stop])
    }

    @Test func bumpingAKeyWhileTalkingKeepsTheRecording() {
        var desk = Desk()
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.keyDown(self.e), .rightOption, after: 5)
        desk.send(.mouseDown, .rightOption)
        #expect(desk.commands == [.start])
        desk.send(.flagsChanged(61))
        #expect(desk.commands == [.start, .stop])
    }

    @Test func slowOptionEInToggleModeStartsNothing() {
        var desk = Desk(.standard, .toggle)
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.keyDown(self.e), .rightOption, after: 3)
        desk.send(.flagsChanged(61))
        #expect(desk.commands.isEmpty)
    }

    @Test func optionClickIsNotDictation() {
        var desk = Desk()
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.mouseDown, .rightOption)
        desk.send(.flagsChanged(61))
        #expect(desk.commands == [.start, .cancel])
    }

    @Test func anotherModifierIsAlsoTyping() {
        var desk = Desk()
        desk.send(.flagsChanged(61), .rightOption)
        desk.send(.flagsChanged(60), [.rightOption, .rightShift])
        // ⇧ goes up first and leaves ⌥ alone again. That is no new press.
        desk.send(.flagsChanged(60), .rightOption)
        desk.send(.flagsChanged(61))
        #expect(desk.commands == [.start, .cancel])
    }

    // MARK: - Left and right

    @Test func leftOptionIsADifferentKey() {
        var desk = Desk()
        desk.send(.flagsChanged(58), .leftOption)
        desk.send(.flagsChanged(58), after: 1)
        #expect(desk.commands.isEmpty && desk.hidden == [false, false])
    }

    @Test func sidesComeFromTheRawFlags() {
        let bits: [(UInt64, CGEventFlags, Shortcut.Modifier)] = [
            (0x1, .maskControl, .leftControl), (0x2000, .maskControl, .rightControl),
            (0x20, .maskAlternate, .leftOption), (0x40, .maskAlternate, .rightOption),
            (0x2, .maskShift, .leftShift), (0x4, .maskShift, .rightShift),
            (0x8, .maskCommand, .leftCommand), (0x10, .maskCommand, .rightCommand),
            (0, .maskSecondaryFn, .function),
        ]
        for (bit, mask, key) in bits {
            #expect(ShortcutRecognizer.modifiers(in: CGEventFlags(rawValue: mask.rawValue | bit)) == [key])
        }
        #expect(ShortcutRecognizer.modifiers(in: [.leftOption, .rightOption]) == [.leftOption, .rightOption])
        #expect(ShortcutRecognizer.modifiers(in: [.maskAlphaShift, .maskNonCoalesced]) == [])
    }

    @Test func keyboardsWithoutSideBitsUseTheKeyThatChanged() {
        typealias Recognizer = ShortcutRecognizer
        #expect(Recognizer.modifiers(in: .maskAlternate, changed: .rightOption) == [.rightOption])
        #expect(Recognizer.modifiers(in: .maskAlternate, changed: .leftOption, previous: [.rightOption]) == [.leftOption, .rightOption])
        #expect(Recognizer.modifiers(in: .maskAlternate, changed: .rightOption, previous: [.leftOption, .rightOption]) == [.leftOption])
        #expect(Recognizer.modifiers(in: .maskAlternate, previous: [.rightOption]) == [.rightOption])
        #expect(Recognizer.modifiers(in: .maskAlternate) == [.leftOption])
    }

    @Test func twoModifiersWorkInEveryOrder() {
        let control: (UInt16, CGEventFlags) = (59, .leftControl), option: (UInt16, CGEventFlags) = (58, .leftOption)
        for (first, second) in [(control, option), (option, control)] {
            for (up, last) in [(first, second), (second, first)] {
                var desk = Desk(Shortcut(modifiers: [.leftControl, .leftOption]))
                desk.send(.flagsChanged(first.0), first.1)
                #expect(desk.commands.isEmpty)
                desk.send(.flagsChanged(second.0), [first.1, second.1])
                desk.send(.flagsChanged(up.0), last.1, after: 1)
                desk.send(.flagsChanged(last.0))
                #expect(desk.commands == [.start, .stop])
                // Other apps saw the first key go down, so they must see it come up, and nothing of the second.
                #expect(desk.hidden == [false, true, up.0 == second.0, last.0 == second.0])
            }
        }
    }

    // MARK: - Keys

    @Test func keyShortcutIsHiddenAndRepeatsAreIgnored() {
        var desk = Desk(Shortcut(keyCode: self.d, modifiers: [.leftControl]))
        desk.send(.flagsChanged(59), .leftControl)
        desk.send(.keyDown(self.d), .leftControl)
        for _ in 0..<10 { desk.send(.keyDown(self.d, isRepeat: true), .leftControl) }
        // ⌃ goes up before D, which is how most people let go.
        desk.send(.flagsChanged(59))
        desk.send(.keyDown(self.d, isRepeat: true))
        #expect(desk.commands == [.start])
        desk.send(.keyUp(self.d))
        #expect(desk.commands == [.start, .stop])
        #expect(desk.hidden == [false, true] + Array(repeating: true, count: 10) + [false, true, true])
    }

    @Test func otherKeysAndOtherModifiersPass() {
        var desk = Desk(Shortcut(keyCode: self.d, modifiers: [.leftControl]))
        desk.send(.keyDown(self.d))
        desk.send(.keyUp(self.d))
        desk.send(.keyDown(self.e), .leftControl)
        desk.send(.keyDown(self.d), [.leftControl, .leftOption])
        desk.send(.keyDown(self.d), CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x2000))
        #expect(desk.commands.isEmpty && !desk.hidden.contains(true))
    }

    @Test func functionKeysWorkWithTheFlagMacOSAddsToThem() {
        var desk = Desk(Shortcut(keyCode: 96, keyLabel: "F5", modifiers: []))
        desk.send(.keyDown(96), .maskSecondaryFn)
        desk.send(.keyUp(96), .maskSecondaryFn, after: 1)
        #expect(desk.commands == [.start, .stop])
        desk.send(.keyDown(96), [.maskSecondaryFn, .leftOption])
        #expect(desk.commands.count == 2)
    }

    @Test func globeKeyWorksAlone() {
        var desk = Desk(Shortcut(modifiers: [.function]))
        desk.send(.flagsChanged(63), .maskSecondaryFn)
        desk.send(.flagsChanged(63), after: 1)
        #expect(desk.commands == [.start, .stop] && desk.hidden == [true, true])
        desk.send(.flagsChanged(63), .maskSecondaryFn)
        desk.send(.keyDown(123), .maskSecondaryFn)
        #expect(desk.commands.suffix(2) == [.start, .cancel])
    }

    @Test func aPlainLetterCanNeverBeAShortcut() {
        var desk = Desk(Shortcut(keyCode: self.d, modifiers: []))
        desk.send(.keyDown(self.d))
        #expect(desk.commands.isEmpty && desk.hidden == [false])
    }

    // MARK: - Escape

    @Test func escapeIsOnlyTakenDuringARecording() {
        var desk = Desk()
        desk.send(.keyDown(self.escape))
        desk.send(.keyUp(self.escape))
        #expect(desk.hidden == [false, false])
        desk.hold(for: 0.1)
        desk.hidden = []
        desk.send(.keyDown(self.escape))
        desk.send(.keyDown(self.escape, isRepeat: true))
        desk.send(.keyUp(self.escape))
        #expect(desk.commands == [.start, .cancel] && desk.hidden == [true, true, true])
        desk.send(.keyDown(self.escape))
        #expect(desk.hidden.last == false)
    }

    @Test func escapeWhileHoldingCancelsAndTheReleaseDoesNothing() {
        for activation in [Shortcut.Activation.automatic, .hold] {
            var desk = Desk(.standard, activation)
            desk.send(.flagsChanged(61), .rightOption)
            desk.send(.keyDown(self.escape), .rightOption, after: 3)
            desk.send(.flagsChanged(61))
            #expect(desk.commands == [.start, .cancel])
        }
    }

    /// A held D keeps repeating after the Escape and must not start a new recording.
    @Test func escapeAlsoEndsAHeldKeyShortcutForGood() {
        var desk = Desk(Shortcut(keyCode: self.d, keyLabel: "D", modifiers: [.leftControl]), .hold)
        desk.send(.flagsChanged(59), .leftControl)
        desk.send(.keyDown(self.d), .leftControl)
        desk.send(.keyDown(self.escape), .leftControl, after: 2)
        desk.send(.keyDown(self.d, isRepeat: true), .leftControl)
        desk.send(.keyUp(self.d), .leftControl)
        desk.send(.flagsChanged(59))
        #expect(desk.commands == [.start, .cancel])
    }

    @Test func forceQuitIsNotTakenAsEscape() {
        var desk = Desk()
        desk.recording = true
        desk.send(.keyDown(self.escape), [.leftOption, .maskCommand])
        #expect(desk.commands.isEmpty && desk.hidden == [false])
    }

    // MARK: - Lost releases

    @Test func aLostReleaseEndsTheRecordingButStartsNone() {
        var holding = Desk(.standard, .hold)
        holding.send(.flagsChanged(61), .rightOption)
        #expect(holding.recognizer.expectedKeys == [61])
        // The Mac slept, or a password field had the keyboard, and the key is up now.
        holding.report(holding.recognizer.releaseLostPress())
        #expect(holding.commands == [.start, .stop] && holding.recognizer.expectedKeys.isEmpty)
        holding.hold(for: 1)
        #expect(holding.commands == [.start, .stop, .start, .stop])

        var toggling = Desk(.standard, .toggle)
        toggling.send(.flagsChanged(61), .rightOption)
        toggling.report(toggling.recognizer.releaseLostPress())
        #expect(toggling.commands.isEmpty)
        toggling.hold(for: 0.1)
        #expect(toggling.commands == [.start])
    }

    @Test func aSecondPressWithoutAReleaseIsNotStuck() {
        var desk = Desk(Shortcut(keyCode: self.d, modifiers: [.leftControl]), .hold)
        desk.send(.keyDown(self.d), .leftControl)
        desk.send(.keyDown(self.d), .leftControl, after: 3)
        desk.send(.keyUp(self.d), after: 1)
        #expect(desk.commands == [.start, .stop])

        desk.send(.keyDown(self.d), .leftControl)
        desk.send(.keyDown(self.d), after: 3)
        desk.send(.keyUp(self.d))
        #expect(desk.commands == [.start, .stop, .start, .stop])
        #expect(desk.hidden.suffix(2) == [false, false], "a plain D must reach the app")
    }

    // MARK: - Monitor

    /// Real CGEvents, handed straight to the monitor and never posted.
    @MainActor @Test func monitorReportsOnTheMainThreadInOrderWithTheTimeOfTheEvent() async throws {
        let monitor = ShortcutMonitor()
        let f20: CGKeyCode = 90
        var seen: [(ShortcutEvent, TimeInterval)] = []
        _ = monitor.start(Shortcut(keyCode: f20, keyLabel: "F20", modifiers: [])) { event in
            seen.append((event, monitor.eventTime))
        }
        defer { monitor.stop() }
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: f20, keyDown: true))
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: f20, keyDown: false))
        down.flags = .maskSecondaryFn
        up.flags = .maskSecondaryFn
        #expect(monitor.handle(.keyDown, down) && monitor.handle(.keyUp, up))
        // A busy main thread must not stretch the tap.
        let busyUntil = ProcessInfo.processInfo.systemUptime + 0.6
        while ProcessInfo.processInfo.systemUptime < busyUntil {}
        while seen.count < 2 { await Task.yield() }
        #expect(seen.map(\.0) == [.pressed, .released])
        #expect(seen[1].1 - seen[0].1 < ShortcutGesture.tapLimit)
    }
}
