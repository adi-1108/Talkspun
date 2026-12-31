// The global shortcut: runs the event tap, survives everything that can break it, and reports to the main thread.
import AppKit
import Carbon.HIToolbox
import TalkspunModel

public final class ShortcutMonitor: ShortcutListening, @unchecked Sendable {
    /// System uptime of the event being reported. Read it inside the `event` closure to time a press: the closure can
    /// run late when the main thread is busy, and a late release would turn a tap into a hold.
    @MainActor public private(set) var eventTime: TimeInterval = 0

    /// A sentence for the user while the shortcut cannot work in spite of the permission, or nil. Usually another app is
    /// the reason: macOS blocks shortcuts for password fields ("secure input"), and some apps forget to end that.
    @MainActor public private(set) var blocked: String? {
        didSet { if oldValue != self.blocked { self.onBlockedChange?(self.blocked) } }
    }
    @MainActor public var onBlockedChange: ((String?) -> Void)?

    @MainActor public var capturesEscape = false {
        didSet { self.lock.withLock { self.recognizer.capturesEscape = self.capturesEscape } }
    }

    /// Guards `recognizer`, which the tap thread and the main thread share.
    private let lock = NSLock()
    private var recognizer = ShortcutRecognizer()

    @MainActor private var tap: EventTap?
    @MainActor private var report: (@MainActor (ShortcutEvent) -> Void)?
    @MainActor private var timer: Timer?
    @MainActor private var observers: [NSObjectProtocol] = []

    public init() {}

    deinit {
        self.tap?.invalidate()
        self.timer?.invalidate()
        self.observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    /// Returns false without access. It keeps watching and starts by itself once the user allows it.
    @MainActor public func start(_ shortcut: Shortcut, event: @escaping @MainActor (ShortcutEvent) -> Void) -> Bool {
        self.stop()
        self.report = event
        self.lock.withLock {
            self.recognizer = ShortcutRecognizer(shortcut: shortcut)
            self.recognizer.capturesEscape = self.capturesEscape
        }
        let center = NSWorkspace.shared.notificationCenter
        // Each of these can end with a dead tap, a lost key-up or a different app in secure input.
        let names = [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.didActivateApplicationNotification]
        self.observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
        }
        self.check()
        return self.tap != nil
    }

    @MainActor public func stop() {
        self.observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        self.observers = []
        self.timer?.invalidate()
        self.timer = nil
        self.tap?.invalidate()
        self.tap = nil
        self.report = nil
        self.blocked = nil
        self.lock.withLock { self.recognizer.shortcut = nil; self.recognizer.forget() }
    }

    // MARK: - Events

    /// Runs on the tap thread and must return at once.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let input: ShortcutRecognizer.Input
        switch type {
        case .keyDown: input = .keyDown(code, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        case .keyUp: input = .keyUp(code)
        case .flagsChanged: input = .flagsChanged(code)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: input = .mouseDown
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // Not switched on again right here: when access was just taken away, a tap that insists on running can
            // freeze the keyboard. `check` looks at the access first.
            DispatchQueue.main.async { MainActor.assumeIsolated { self.check() } }
            return false
        default: return false
        }
        let time = ProcessInfo.processInfo.systemUptime
        let reaction = self.lock.withLock { self.recognizer.handle(input, flags: event.flags, at: time) }
        if let result = reaction.event { self.deliver(result, at: time) }
        return reaction.swallow
    }

    private func deliver(_ event: ShortcutEvent, at time: TimeInterval) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // Nobody may start the microphone from the lock screen. Ending a recording there is fine.
                if event == .pressed, Self.isScreenLocked { return }
                self.eventTime = time
                self.report?(event)
                self.scheduleCheck()
            }
        }
    }

    // MARK: - Staying alive

    /// Repairs whatever is broken. Cheap enough to run on every hint.
    @MainActor private func check() {
        guard self.report != nil else { return }
        if !TypingAccess.isGranted {
            self.tap?.invalidate()
            self.tap = nil
        } else if self.tap == nil {
            self.installTap()
        } else if self.tap?.isEnabled == false {
            self.tap?.enable()
            if self.tap?.isEnabled == false {
                self.tap?.invalidate()
                self.installTap()
            }
        }
        let lost = self.lock.withLock {
            let keys = self.recognizer.expectedKeys
            return !keys.isEmpty && !keys.allSatisfy(Self.isPhysicallyDown) ? self.recognizer.releaseLostPress() : nil
        }
        if let lost { self.deliver(lost, at: ProcessInfo.processInfo.systemUptime) }
        if TypingAccess.isGranted, self.tap == nil {
            self.blocked = "macOS did not let Talkspun watch for its shortcut. Quit Talkspun and open it again."
        } else {
            self.blocked = IsSecureEventInputEnabled() ? Self.secureInputMessage : nil
        }
        self.scheduleCheck()
    }

    @MainActor private func installTap() {
        let watchesClicks = self.lock.withLock { self.recognizer.shortcut?.keyCode == nil }
        self.tap = EventTap(watchesClicks: watchesClicks) { [weak self] type, event in
            self?.handle(type, event) ?? false
        }
    }

    /// Every second while a key is held or access is missing, because nothing announces a lost key-up or a new
    /// permission. Every five seconds otherwise, which is only a safety net.
    @MainActor private func scheduleCheck() {
        guard self.report != nil else { return }
        let isUrgent = self.tap == nil || self.lock.withLock { !self.recognizer.expectedKeys.isEmpty }
        let interval: TimeInterval = isUrgent ? 1 : 5
        self.timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = interval / 5
        // Common modes: an open menu must not stop it.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Asking the system

    /// Says "down" when in doubt, because a wrong "up" would cut off someone who is talking.
    private static func isPhysicallyDown(_ code: UInt16) -> Bool {
        let states: [CGEventSourceStateID] = [.hidSystemState, .combinedSessionState]
        let masks: [UInt16: CGEventFlags] = [
            54: .maskCommand, 55: .maskCommand, 56: .maskShift, 60: .maskShift, 58: .maskAlternate, 61: .maskAlternate,
            59: .maskControl, 62: .maskControl, 63: .maskSecondaryFn,
        ]
        if let mask = masks[code] { return states.contains { CGEventSource.flagsState($0).contains(mask) } }
        return states.contains { CGEventSource.keyState($0, key: code) }
    }

    private static var session: [String: Any] { CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:] }
    private static var isScreenLocked: Bool { self.session["CGSSessionScreenIsLocked"] as? Bool ?? false }

    private static var secureInputMessage: String {
        let holder = (self.session["kCGSSessionSecureInputPID"] as? Int32)
            .flatMap(NSRunningApplication.init(processIdentifier:))?.localizedName
        return "\(holder ?? "Another app") is protecting a password field, so macOS blocks shortcuts. "
            + "Leave that field, or quit \(holder ?? "the app") if this does not go away."
    }
}
