// A keyboard event tap on its own thread. It holds no logic, only the system plumbing.
import CoreGraphics
import Foundation

/// Runs beside the main thread: every keystroke on the Mac waits for the tap's answer, so a busy window must never
/// delay typing, or make macOS switch the tap off for being slow.
final class EventTap: @unchecked Sendable {
    /// Marks the key events Talkspun sends itself, so it never reacts to its own ⌘V.
    static let ownEventMark: Int64 = 0x4C49_4C54

    /// Returns true to hide the event from every app.
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Bool

    private let handler: Handler
    private var keyboard: CFMachPort?
    private var clicks: CFMachPort?
    private var runLoop: CFRunLoop?

    /// Nil when macOS refuses the tap. Ask for access first: creating a tap without it shows a system prompt.
    init?(watchesClicks: Bool, handler: @escaping Handler) {
        self.handler = handler
        guard let keyboard = self.makeTap([.keyDown, .keyUp, .flagsChanged], .defaultTap) else { return nil }
        self.keyboard = keyboard
        // Listen only, because an active mouse tap would delay every click. Not vital, so it may fail.
        self.clicks = watchesClicks ? self.makeTap([.leftMouseDown, .rightMouseDown, .otherMouseDown], .listenOnly) : nil

        let ready = DispatchSemaphore(value: 0)
        // The thread owns `self` until its run loop ends, so the callback can never meet a dead object.
        let thread = Thread {
            self.runLoop = CFRunLoopGetCurrent()
            for port in [self.keyboard, self.clicks].compactMap({ $0 }) {
                CFRunLoopAddSource(self.runLoop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Talkspun shortcut"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        self.enable()
    }

    var isEnabled: Bool { self.keyboard.map(CGEvent.tapIsEnabled) ?? false }

    func enable() {
        for port in [self.keyboard, self.clicks].compactMap({ $0 }) { CGEvent.tapEnable(tap: port, enable: true) }
    }

    /// Ends the thread. The object cannot be used again.
    func invalidate() {
        for port in [self.keyboard, self.clicks].compactMap({ $0 }) {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        self.runLoop.map(CFRunLoopStop)
    }

    private func makeTap(_ types: [CGEventType], _ options: CGEventTapOptions) -> CFMachPort? {
        CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: options,
            eventsOfInterest: types.reduce(0) { $0 | CGEventMask(1) << $1.rawValue },
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                if event.getIntegerValueField(.eventSourceUserData) == EventTap.ownEventMark {
                    return Unmanaged.passUnretained(event)
                }
                let hides = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue().handler(type, event)
                return hides ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }
}
