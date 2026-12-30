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
//   Coming back to the field  max 0.5 s,       Switching apps and windows is asynchronous. Checked every 25 ms, asked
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
import LiltpadModel

public final class TextInserter: TextInserting, @unchecked Sendable {
    static let readLimit = Duration.seconds(1)
    static let settling = Duration.milliseconds(500)
    static let silentSettling = Duration.seconds(2)

    /// Where recording started. Only touched on `queue`.
    private var field: FocusedField?
    private let queue = DispatchQueue(label: "Liltpad accessibility", qos: .userInitiated)

    private let board: NSPasteboard
    private let pressPaste: @MainActor () -> Bool
    private let readField: @Sendable (pid_t) -> FieldReading
    @MainActor private var last: Task<InsertOutcome, Never>?
    /// Finishes when the user's clipboard is back after the last paste.
    @MainActor private var restoring: Task<Void, Never>?

    public convenience init() {
        self.init(board: .general, readField: { FocusedField(process: $0).reading() }, pressPaste: PasteKey.press)
    }

    /// Tests use their own pasteboard, a field that is not there and a paste that sends no keys.
    init(
        board: NSPasteboard, readField: @escaping @Sendable (pid_t) -> FieldReading,
        pressPaste: @escaping @MainActor () -> Bool
    ) {
        self.board = board
        self.readField = readField
        self.pressPaste = pressPaste
        self.queue.async { FocusedField.limitWaiting(to: 0.25) }
    }

    public func currentDestination() async -> Destination {
        await self.onQueue {
            self.field = FocusedField.current()
            guard let field = self.field else { return Destination() }
            field.askForWebContent()
            let app = NSRunningApplication(processIdentifier: field.process)
            return Destination(
                appName: app?.localizedName ?? "", bundleID: app?.bundleIdentifier, windowTitle: field.windowTitle,
                processID: field.process, precedingText: field.textBeforeCursor()
            )
        }
    }

    public func insert(_ text: String, into destination: Destination) async -> InsertOutcome {
        await self.enqueue { await self.deliver(text, to: destination) }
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
        guard TypingAccess.allows(destination.bundleID) else {
            return self.copy(text, because: TypingAccess.isPartial
                ? "macOS does not let Liltpad type in \(app)." : "Liltpad is not allowed to type in other apps yet.")
        }
        guard let process = destination.processID, NSRunningApplication(processIdentifier: process) != nil else {
            return self.copy(text, because: destination.processID == nil ? "No app was in front." : "\(app) was closed.")
        }
        switch await self.returnToField(in: process) {
        case .ready: return await self.paste(text, into: process, named: app)
        case .notText: return self.copy(text, because: "No text field was selected in \(app).")
        case .elsewhere: return self.copy(text, because: "Liltpad could not get back to \(app).")
        }
    }

    private func returnToField(in process: pid_t) async -> FocusedField.Focus {
        for attempt in 0...20 {
            let focus = await self.onQueue { () -> FocusedField.Focus in
                let field = self.field?.process == process ? self.field! : FocusedField(process: process)
                let focus = field.check()
                if focus != .ready, attempt == 0 || attempt == 10 { field.bringBack() }
                return focus
            }
            if focus == .ready { return .ready }
            if attempt == 20 { return focus }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return .elsewhere
    }

    @MainActor func paste(_ text: String, into process: pid_t, named app: String) async -> InsertOutcome {
        let before = await self.onQueue { self.readField(process) }
        guard let loan = ClipboardLoan(text, on: self.board) else {
            // The user's clipboard cannot be saved, so it is not touched.
            return PasteKey.type(text, into: process) ? .inserted : self.copy(text, because: "\(app) could not be reached.")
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
            return self.keep(loan, because: "Liltpad could not see the text arrive in \(app).", then: "If it is missing, press ⌘V.")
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
            : .copied(reason: "\(reason) You copied something else meanwhile, so copy the text again in Liltpad if it is missing.")
    }

    @MainActor private func copy(_ text: String, because reason: String) -> InsertOutcome {
        ClipboardLoan.copy(text, to: self.board)
            ? .copied(reason: "\(reason) The text is copied. Press ⌘V to paste it.")
            : .copied(reason: "\(reason) The clipboard is not available either. Copy the text in Liltpad.")
    }

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            self.queue.async { continuation.resume(returning: work()) }
        }
    }
}
