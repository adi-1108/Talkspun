// The real thing: finds the field, sends ⌘V through macOS and checks the text that arrives, all in a window of its own.
// Started by insertion-check.sh.
//
// Other apps get no keys: a paste is held back unless this window is in front. The user's clipboard is not touched,
// because the text field here pastes from a private one.
import AppKit
import IOKit.hidsystem
import TalkspunModel

@MainActor private final class Field: NSTextView {
    var board: NSPasteboard?
    override func paste(_: Any?) {
        if let board { self.readSelection(from: board, type: .string) }
    }

    /// AppKit would look at the user's clipboard to decide whether "Paste" is enabled.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(paste(_:)) ? self.isEditable : super.validateUserInterfaceItem(item)
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool { self.validateUserInterfaceItem(item) }
}

@main @MainActor private struct InsertionCheck {
    static let board = NSPasteboard(name: .init("talkspun.insertion-check.\(UUID().uuidString)"))
    static let field = Field(frame: NSRect(x: 0, y: 0, width: 420, height: 120))
    static let window = NSWindow(contentRect: field.frame, styleMask: [.titled], backing: .buffered, defer: false)
    static var before: NSRunningApplication?
    static var failures = 0

    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        guard TypingAccess.isGranted else {
            print("SKIPPED: the app you started this from is not allowed to type in other apps.")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu(), edit = NSMenuItem()
        edit.submenu = NSMenu(title: "Edit")
        edit.submenu?.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(NSMenuItem())
        menu.addItem(edit)
        app.mainMenu = menu
        Task {
            if await self.isQuiet() { await self.run(); await self.runShortcut() } else { print("SKIPPED: somebody is using this Mac.") }
            self.window.close()
            self.before?.activate()
            self.board.releaseGlobally()
            exit(self.failures == 0 ? 0 : 1)
        }
        app.run()
    }

    static func run() async {
        self.before = NSWorkspace.shared.frontmostApplication
        self.board.clearContents()
        self.board.setString("the user's clipboard", forType: .string)
        self.field.board = self.board
        self.field.isAutomaticTextReplacementEnabled = false
        self.field.isAutomaticSpellingCorrectionEnabled = false
        self.field.string = "Before the cursor. "
        self.window.isReleasedWhenClosed = false
        self.window.title = "Talkspun insertion check"
        self.window.contentView = self.field
        self.window.center()
        self.window.makeKeyAndOrderFront(nil)
        self.window.makeFirstResponder(self.field)
        self.field.setSelectedRange(NSRange(location: self.field.string.utf16.count, length: 0))
        // macOS ignores the request while an app is still launching.
        _ = await self.waitUntil { NSRunningApplication.current.isFinishedLaunching }
        await Task.detached { FocusedField(process: getpid()).bringBack() }.value
        guard await self.waitUntil(self.isInFront) else {
            print("SKIPPED: macOS did not bring the window to the front. Is the screen locked?")
            return
        }

        let inserter = TextInserter(board: self.board, readField: { FocusedField(process: $0).reading() }) {
            self.isInFront() && PasteKey.press()
        }
        let destination = await inserter.currentDestination()
        guard destination.processID == getpid() else { return self.check("finds this app", false) }
        self.check("finds the window", destination.windowTitle == "Talkspun insertion check")
        self.check("reads the text before the cursor", destination.precedingText == "Before the cursor. ")

        await self.time("paste") {
            let outcome = await inserter.insert("Grüße 👋🏽. ", into: destination)
            self.check("reports the paste as inserted", outcome == .inserted)
        }
        self.check("text arrived", await self.waitUntil { self.field.string == "Before the cursor. Grüße 👋🏽. " })
        self.check("⌘ is not left held", await self.waitUntil {
            !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
        })
        await self.time("clipboard back") {
            self.check("clipboard came back", await self.waitUntil {
                self.board.string(forType: .string) == "the user's clipboard"
            })
        }

        // The user looks at another app while the text is being prepared.
        NSApp.hide(nil)
        guard await self.waitUntil({ !self.isInFront() }) else { return self.check("another app is in front", false) }
        await self.time("paste after coming back") {
            let outcome = await inserter.insert("Came back. ", into: destination)
            self.check("comes back from another app", outcome == .inserted)
        }
        self.check("second text arrived", await self.waitUntil { self.field.string.hasSuffix("👋🏽. Came back. ") })

        // Something in this window that takes no text.
        self.window.makeFirstResponder(nil)
        self.field.isEditable = false
        self.field.isSelectable = false
        let refused = await inserter.insert("Nowhere. ", into: destination)
        if case .copied = refused { self.check("says so when no field is selected", true) } else {
            self.check("says so when no field is selected", false)
        }
        self.check("leaves that text on the clipboard", self.board.string(forType: .string) == "Nowhere. ")
        self.field.isEditable = true
        self.window.makeFirstResponder(self.field)

        // Key events, for when the clipboard cannot be borrowed. These go to this process only.
        let typed = String(repeating: "Typed 👩‍🚀 text. ", count: 40)
        let soFar = self.field.string
        await self.time("typing \(typed.utf16.count) units") {
            self.check("sends key events", PasteKey.type(typed, into: getpid()))
            self.check("typed text arrived whole", await self.waitUntil { self.field.string == soFar + typed })
        }
    }

    /// The real event tap, with ⌃ and a key found only on Japanese keyboards, so that hardly any other app has a shortcut on it.
    static func runShortcut() async {
        var events: [ShortcutEvent] = []
        var leaked = 0
        let watcher = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            leaked += event.keyCode == 94 ? 1 : 0
            return event
        }
        defer { watcher.map(NSEvent.removeMonitor) }
        let monitor = ShortcutMonitor()
        var shortcut = Shortcut.standard
        shortcut.keyCode = 94
        shortcut.modifiers = [.leftControl]
        self.check("shortcut starts", monitor.start(shortcut) { events.append($0) })
        self.check("nothing blocks it", monitor.blocked == nil)
        for isDown in [true, false] {
            guard self.isInFront() else { return self.check("window stays in front", false) }
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 94, keyDown: isDown)
            // ⌃ is only down for the press, so nothing stays held.
            event?.flags = isDown ? [.maskControl, CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK))] : []
            event?.post(tap: .cgSessionEventTap)
            try? await Task.sleep(for: .milliseconds(100))
        }
        self.check("shortcut is reported", events == [.pressed, .released])
        self.check("and hidden from the app in front", leaked == 0)
        monitor.stop()
    }

    // MARK: - Helpers

    static func check(_ name: String, _ isRight: Bool) {
        print(isRight ? "ok    " : "FAILED", name)
        if !isRight { self.failures += 1 }
    }

    static func time(_ name: String, _ work: () async -> Void) async {
        let clock = ContinuousClock()
        let started = clock.now
        await work()
        print("       \(name): \((clock.now - started).formatted(.units(allowed: [.milliseconds], width: .narrow)))")
    }

    static func isInFront() -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && self.window.isKeyWindow
    }

    static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// Waits up to a minute for three seconds in which nobody uses the keyboard or mouse.
    static func isQuiet() async -> Bool {
        for _ in 0..<60 {
            let used = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .mouseMoved, .scrollWheel]
                .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
            if used > 3 { return true }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }
}
