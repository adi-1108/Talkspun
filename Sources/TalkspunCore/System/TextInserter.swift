// Puts finished text at the cursor of the app the user was in.
//
// Pasting is the only way that works nearly everywhere, so the text goes over the clipboard and ⌘V. When the clipboard
// cannot be borrowed safely it is typed as key events, and when nothing works it stays on the clipboard with a reason.
//
// Every wait in this path, and why it is there:
//
//   Wait                      Length           Reason
//   ------------------------  ---------------  ------------------------------------------------------------------
//   Accessibility answers     max 0.25 s       The default is six seconds, and a hung app would use all of them.
//   Coming back to the field  max 0.6 s,       Switching apps and windows is asynchronous. Checked every 25 ms, asked
//                             usually none     again halfway, and skipped when the user never left.
//   App reads the clipboard   max 1 s,         Busy apps have been seen reading after 0.8 s. Restoring earlier would
//                             usually some ms  paste the user's old clipboard instead of the text.
//   Field shows the text      max 1 s,         The reader can be a clipboard manager, see Arrival.swift. Checked every
//                             usually some ms  50 ms, and for 0.3 s at most when the field cannot tell.
//   Restoring, field changed  0.5 s            Some apps read twice.
//   Restoring, field silent   2 s              Then the app must also answer a question first. One that is stuck may
//                                              still have to paste, and must not find the old clipboard.
//
// The two waits before restoring run in the background: the next insert waits for them, the user does not.
import AppKit
import TalkspunModel

public final class TextInserter: TextInserting, @unchecked Sendable {
    static let returnLimit = Duration.milliseconds(600)
    static let readLimit = Duration.seconds(1)
    static let settling = Duration.milliseconds(500)
    static let silentSettling = Duration.seconds(2)

    /// Where the last recordings started, the newest at the end. Only touched on `queue`.
    private var fields: [(id: Int, field: FocusedField)] = []
    private var lastID = 0
    private let queue = DispatchQueue(label: "Talkspun accessibility", qos: .userInitiated)

    private let board: NSPasteboard
    private let pressPaste: @MainActor () -> Bool
    private let readField: @Sendable (pid_t) -> FieldReading
    private let checkFocus: @Sendable (FocusedField) -> FocusedField.Focus
    @MainActor private var last: Task<InsertOutcome, Never>?
    /// Finishes when the user's clipboard is back after the last paste.
    @MainActor private var restoring: Task<Void, Never>?
    /// The user's clipboard, while the text of a paste is in its place.
    @MainActor private var loan: ClipboardLoan?

    public convenience init() {
        self.init(board: .general, readField: { FocusedField(process: $0).reading() }, checkFocus: { $0.check() }, pressPaste: PasteKey.press)
    }

    /// Tests use their own pasteboard, a field that is not there and a paste that sends no keys.
    init(
        board: NSPasteboard, readField: @escaping @Sendable (pid_t) -> FieldReading,
        checkFocus: @escaping @Sendable (FocusedField) -> FocusedField.Focus, pressPaste: @escaping @MainActor () -> Bool
    ) {
        self.board = board
        self.readField = readField
        self.checkFocus = checkFocus
        self.pressPaste = pressPaste
        self.queue.async { FocusedField.limitWaiting(to: 0.25) }
    }

    public func currentDestination() async -> Destination {
        await self.onQueue {
            guard let field = FocusedField.current() else { return Destination() }
            self.lastID += 1
            self.fields = self.fields.suffix(3) + [(self.lastID, field)]
            field.askForWebContent()
            let app = NSRunningApplication(processIdentifier: field.process)
            return Destination(
                appName: app?.localizedName ?? "", bundleID: app?.bundleIdentifier, windowTitle: field.windowTitle,
                processID: field.process, precedingText: field.textBeforeCursor(), fieldID: self.lastID
            )
        }
    }

    public func insert(_ text: String, into destination: Destination) async -> InsertOutcome {
        await self.enqueue { await self.deliver(text, to: destination) }
    }

    @MainActor public var hasClipboard: Bool { self.loan != nil }

    /// Before the app quits: the last paste may finish, and then the user's clipboard comes back without the usual wait.
    @MainActor public func returnClipboard() async {
        _ = await self.last?.value
        self.restoring?.cancel()
        await self.restoring?.value
    }

    // MARK: - Steps

    /// One insert at a time, and none before the clipboard of the last one is restored.
    @MainActor func enqueue(_ work: @escaping @MainActor () async -> InsertOutcome) async -> InsertOutcome {
        let previous = self.last
        let insert = Task { @MainActor in
            _ = await previous?.value
            await self.restoring?.value
            return await work()
        }
        self.last = insert
        return await insert.value
    }

    @MainActor private func deliver(_ text: String, to destination: Destination) async -> InsertOutcome {
        guard !text.isEmpty else { return .inserted }
        let app = destination.appName.isEmpty ? "the app" : destination.appName
        // A terminal can run each line even on a single paste. Leave it for the user to review.
        let multiline = text.contains(where: \.isNewline)
        if multiline, Self.mayRunCommands(destination) {
            return self.copyForReview(text)
        }
        guard TypingAccess.allows(destination.bundleID) else {
            return self.copy(text, because: TypingAccess.isPartial
                ? "macOS does not let Talkspun type in \(app)." : "Talkspun is not allowed to type in other apps yet.")
        }
        guard let process = destination.processID, NSRunningApplication(processIdentifier: process) != nil else {
            return self.copy(text, because: destination.processID == nil ? "No app was in front." : "\(app) was closed.")
        }
        let field = await self.onQueue { self.fields.last { $0.id == destination.fieldID }?.field } ?? FocusedField(process: process)
        if multiline, await self.onQueue({ field.mayRunCommands }) {
            return self.copyForReview(text)
        }
        return await self.deliver(text, to: field, named: app)
    }

    private static func mayRunCommands(_ destination: Destination) -> Bool {
        let app = (destination.appName + " " + (destination.bundleID ?? "")).lowercased()
        return ["terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper", "tabby", "term2",
                "termius", "rio-terminal", "contour", "shell", "ssh", "waveterm", "terminator", "xterm"].contains(where: app.contains)
            || destination.windowTitle?.localizedCaseInsensitiveContains("terminal") == true
    }

    @MainActor private func copyForReview(_ text: String) -> InsertOutcome {
        ClipboardLoan.copy(text, to: self.board)
            ? .copied(reason: "Copied. Pasting lines here could run a command.")
            : .copied(reason: "Pasting lines here could run a command. Review the text in Talkspun.")
    }

    @MainActor func deliver(_ text: String, to field: FocusedField, named app: String) async -> InsertOutcome {
        // Saving a large clipboard takes a moment. Somebody who goes elsewhere in that moment is brought back once more.
        for _ in 1...2 {
            switch await self.returnTo(field) {
            case .ready: if let outcome = await self.paste(text, into: field, named: app) { return outcome }
            case .notText: return self.copy(text, because: "No text field was selected in \(app).")
            case .elsewhere: return self.copy(text, because: "Talkspun could not get back to the text field in \(app).")
            }
        }
        return self.copy(text, because: "Talkspun could not get back to the text field in \(app).")
    }

    private func returnTo(_ field: FocusedField) async -> FocusedField.Focus {
        let clock = ContinuousClock(), started = clock.now
        var asked = 0
        while true {
            let focus = await self.onQueue { self.checkFocus(field) }
            let time = clock.now - started
            if focus == .ready || time >= Self.returnLimit { return focus }
            if asked == 0 || (asked == 1 && time >= Self.returnLimit / 2) {
                asked += 1
                await self.onQueue { field.bringBack() }
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// Nil when the user left the field just before the paste. Nothing was sent then.
    @MainActor private func paste(_ text: String, into field: FocusedField, named app: String) async -> InsertOutcome? {
        let process = field.process
        guard let loan = ClipboardLoan(text, on: self.board) else {
            // The user's clipboard cannot be saved, so it is not touched.
            return PasteKey.type(text, into: process) ? .inserted : self.copy(text, because: "\(app) could not be reached.")
        }
        self.loan = loan
        defer { if self.restoring == nil { self.loan = nil } }
        let (before, focus) = await self.onQueue { (self.readField(process), self.checkFocus(field)) }
        guard focus == .ready else {
            loan.giveBack()
            return nil
        }
        guard self.pressPaste() else {
            loan.giveBack()
            return self.copy(text, because: "macOS did not accept the paste command.")
        }
        // Below, a slow app may still paste later. So the text stays on the clipboard and is never sent a second time.
        guard await loan.wasRead(within: Self.readLimit) else {
            return self.keep(loan, because: "\(app) did not take the text.", then: "Press ⌘V to paste it.")
        }
        let arrival = await self.arrival(of: text, in: process, before: before)
        switch arrival {
        case .missing:
            return self.keep(loan, because: "Talkspun could not see the text arrive in \(app).", then: "If it is missing, press ⌘V.")
        case .hung:
            return self.keep(loan, because: "\(app) is not responding.", then: "If it does not appear, press ⌘V.")
        case .arrived, .unknown:
            self.restoring = Task {
                try? await Task.sleep(for: arrival == .arrived ? Self.settling : Self.silentSettling)
                if arrival == .unknown, await self.onQueue({ self.readField(process) }) == .hung {
                    _ = loan.keepText()
                } else {
                    loan.giveBack()
                }
                self.loan = nil
                self.restoring = nil
            }
            return .inserted
        }
    }

    private func arrival(of text: String, in process: pid_t, before: FieldReading) async -> Arrival {
        let clock = ContinuousClock()
        let started = clock.now
        while true {
            let now = await self.onQueue { self.readField(process) }
            let arrival = Arrival.judge(text, before: before, now: now)
            let patience: Duration = switch arrival {
            case .arrived: .zero
            case .missing, .hung: .seconds(1)
            case .unknown: before == .unreadable || now == .unreadable ? .zero : .milliseconds(300)
            }
            if clock.now - started >= patience { return arrival }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @MainActor private func keep(_ loan: ClipboardLoan, because reason: String, then advice: String) -> InsertOutcome {
        loan.keepText()
            ? .copied(reason: "\(reason) The text is copied. \(advice)")
            : .copied(reason: "\(reason) You copied something else meanwhile, so copy the text again in Talkspun if it is missing.")
    }

    @MainActor private func copy(_ text: String, because reason: String) -> InsertOutcome {
        ClipboardLoan.copy(text, to: self.board)
            ? .copied(reason: "\(reason) The text is copied. Press ⌘V to paste it.")
            : .copied(reason: "\(reason) The clipboard is not available either. Copy the text in Talkspun.")
    }

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            self.queue.async { continuation.resume(returning: work()) }
        }
    }
}
