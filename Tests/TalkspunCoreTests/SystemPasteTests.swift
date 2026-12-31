// Pasting without permission and without the user's clipboard: every test has a private pasteboard and sends no keys.
import AppKit
import Carbon.HIToolbox
import TalkspunModel
import Testing
@testable import TalkspunCore

@MainActor private final class PrivateBoard {
    let board = NSPasteboard(name: .init("talkspun.tests.\(UUID().uuidString)"))
    deinit { self.board.releaseGlobally() }

    func copy(_ text: String) {
        self.board.clearContents()
        self.board.setString(text, forType: .string)
    }

    var text: String? { self.board.string(forType: .string) }
    var types: Set<NSPasteboard.PasteboardType> { Set(self.board.types ?? []) }

    /// Reads like the app that gets the paste.
    func read(after delay: Duration, into result: @escaping @MainActor (String?) -> Void = { _ in }) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            result(self.text)
        }
    }

    func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }
}

/// A text field that only exists as numbers.
private final class FakeField: @unchecked Sendable {
    private let lock = NSLock()
    private var reading: FieldReading

    init(_ reading: FieldReading) { self.reading = reading }

    var now: FieldReading {
        get { self.lock.withLock { self.reading } }
        set { self.lock.withLock { self.reading = newValue } }
    }

    func receive(_ text: String?) {
        guard case let .text(length, cursor, _) = self.now, let count = text?.utf16.count else { return }
        self.now = .text(length: length + count, cursor: cursor + count, selected: 0)
    }
}

/// Where the user is each time it is asked. In the right field unless the test says otherwise.
private final class FakeFocus: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [FocusedField.Focus] = []
    private var last = FocusedField.Focus.ready

    func answer(_ answers: [FocusedField.Focus], then last: FocusedField.Focus) {
        self.lock.withLock { (self.answers, self.last) = (answers, last) }
    }
    func next() -> FocusedField.Focus { self.lock.withLock { self.answers.isEmpty ? self.last : self.answers.removeFirst() } }
}

@MainActor @Suite struct SystemPasteTests {
    private let mine = PrivateBoard()
    private let field = FakeField(.text(length: 5, cursor: 5, selected: 0))
    private let focus = FakeFocus()

    private func inserter(_ pressPaste: @escaping @MainActor () -> Bool) -> TextInserter {
        TextInserter(board: self.mine.board, readField: { [field] _ in field.now }, checkFocus: { [focus] _ in focus.next() }, pressPaste: pressPaste)
    }

    private func insert(_ text: String, with inserter: TextInserter) async -> InsertOutcome {
        await inserter.enqueue { await inserter.deliver(text, to: FocusedField(process: getpid()), named: "Notes") }
    }

    // MARK: - Clipboard

    @Test func everyTypeOfEveryItemComesBackInOrder() throws {
        let rich = NSPasteboardItem()
        rich.setString("<b>original</b>", forType: .html)
        rich.setString("original", forType: .string)
        rich.setData(Data([0, 1, 2, 255]), forType: .init("com.example.own-format"))
        let file = NSPasteboardItem()
        file.setString("file:///tmp/a%20file.png", forType: .fileURL)
        file.setData(Data([3, 4, 5]), forType: .png)
        self.mine.board.clearContents()
        #expect(self.mine.board.writeObjects([rich, file]))
        let before = try #require(ClipboardLoan.save(self.mine.board))

        let loan = try #require(ClipboardLoan("dictated", on: self.mine.board))
        #expect(self.mine.text == "dictated")
        #expect(self.mine.types.isSuperset(of: [ClipboardLoan.transient, ClipboardLoan.concealed]))
        #expect(loan.giveBack())

        let after = try #require(ClipboardLoan.save(self.mine.board)).map { item in
            item.filter { ![ClipboardLoan.transient, ClipboardLoan.generated].contains($0.type) }
        }
        #expect(after.map { $0.map(\.type) } == before.map { $0.map(\.type) })
        #expect(after.map { $0.map(\.data) } == before.map { $0.map(\.data) })
        // Clipboard managers must not list the old content a second time.
        #expect(self.mine.types.contains(ClipboardLoan.transient))
    }

    @Test func anEmptyClipboardEndsEmpty() throws {
        self.mine.board.clearContents()
        let loan = try #require(ClipboardLoan("dictated", on: self.mine.board))
        #expect(loan.giveBack())
        #expect(self.mine.types.isEmpty)
    }

    @Test func aNewerCopyWinsEvenWithTheSameText() throws {
        self.mine.copy("old")
        let loan = try #require(ClipboardLoan("dictated", on: self.mine.board))
        self.mine.copy("dictated")
        #expect(!loan.giveBack() && !loan.keepText())
        #expect(self.mine.text == "dictated" && !self.mine.types.contains(ClipboardLoan.transient))
    }

    @Test func aHugeTypeIsLeftOutAndTheSmallOnesStay() throws {
        let item = NSPasteboardItem()
        item.setData(Data(count: ClipboardLoan.largestSavedItem + 1), forType: .tiff)
        self.mine.board.clearContents()
        #expect(self.mine.board.writeObjects([item]))
        let change = self.mine.board.changeCount
        // Nothing of this item could be put back, so it must not be replaced.
        #expect(ClipboardLoan("dictated", on: self.mine.board) == nil)
        #expect(self.mine.board.changeCount == change && self.mine.types.contains(.tiff))

        let both = NSPasteboardItem()
        both.setData(Data(count: ClipboardLoan.largestSavedItem + 1), forType: .tiff)
        both.setString("picture.tiff", forType: .string)
        self.mine.board.clearContents()
        #expect(self.mine.board.writeObjects([both]))
        #expect(try #require(ClipboardLoan("dictated", on: self.mine.board)).giveBack())
        #expect(self.mine.text == "picture.tiff")
    }

    // MARK: - Delivery

    @Test func aListIsOnePaste() async {
        let list = "- One\n- Two"
        var pastes = 0
        let inserter = self.inserter {
            pastes += 1
            self.mine.read(after: .milliseconds(10)) {
                #expect($0 == list)
                self.field.receive($0)
            }
            return true
        }
        #expect(await self.insert(list, with: inserter) == .inserted)
        #expect(pastes == 1)
        await inserter.returnClipboard()
    }

    @Test func anUnknownFieldDoesNotMeanTerminal() async {
        #expect(!FocusedField(process: getpid()).mayRunCommands)
        let browser = Destination(appName: "Browser", windowTitle: "Terminal velocity")
        let outcome = await self.inserter { false }.insert("one\ntwo", into: browser)
        guard case let .copied(reason) = outcome else { Issue.record("Missing process"); return }
        #expect(!reason.contains("command"))
    }

    @Test func terminalsOnlyGetACopy() async {
        let inserter = self.inserter { Issue.record("Unexpected paste"); return false }
        for destination in [Destination(appName: "Terminal"), Destination(bundleID: "com.googlecode.iterm2"),
                            Destination(appName: "PowerShell"), Destination(appName: "Ghostty")] {
            let text = "one\ntwo"
            let outcome = await inserter.insert(text, into: destination)
            guard case let .copied(reason) = outcome else { Issue.record("Expected a copy"); return }
            #expect(reason.contains("command"))
            #expect(self.mine.text == text)
        }
    }

    @Test func pasteWaitsForTheReadAndThenRestores() async {
        self.mine.copy("old")
        var received: String?
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(50)) { received = $0; self.field.receive($0) }
            return true
        }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        #expect(received == "dictated")
        // `types` does not count as a read. The text is still offered for an app that asks twice.
        #expect(self.mine.types.contains(ClipboardLoan.concealed))
        #expect(await self.mine.waitUntil { !self.mine.types.contains(ClipboardLoan.concealed) })
        #expect(self.mine.text == "old")
    }

    @Test func aSlowAppStillGetsTheText() async {
        self.mine.copy("old")
        var received: String?
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(800)) { received = $0; self.field.receive($0) }
            return true
        }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        #expect(received == "dictated")
    }

    /// The text crosses a process border here, as in real use.
    @Test func anotherProcessReadsTheText() async throws {
        self.mine.copy("old")
        let output = Pipe()
        let reader = Process()
        reader.executableURL = URL(filePath: "/usr/bin/osascript")
        reader.arguments = ["-l", "JavaScript", "-e", """
            ObjC.import('AppKit')
            $.NSPasteboard.pasteboardWithName('\(self.mine.board.name.rawValue)').stringForType('public.utf8-plain-text').js
            """]
        reader.standardOutput = output
        let loan = try #require(ClipboardLoan("dictated: grüße 👋🏽", on: self.mine.board))
        try reader.run()
        #expect(await loan.wasRead(within: .seconds(10)))
        let data = try await Task.detached { try output.fileHandleForReading.readToEnd() }.value
        #expect(String(decoding: data ?? Data(), as: UTF8.self) == "dictated: grüße 👋🏽\n")
        #expect(loan.giveBack() && self.mine.text == "old")
    }

    @Test func textNobodyReadsStaysCopiedAndSaysSo() async {
        self.mine.copy("old")
        let inserter = self.inserter { true }
        let outcome = await self.insert("dictated", with: inserter)
        #expect(outcome == .copied(reason: "Notes did not take the text. The text is copied. Press ⌘V to paste it."))
        #expect(self.mine.text == "dictated" && !self.mine.types.contains(ClipboardLoan.transient))
        try? await Task.sleep(for: .milliseconds(700))
        #expect(self.mine.text == "dictated", "nothing may restore the old clipboard later")
    }

    /// What Alfred and Raycast do: they read first, and the app that should get the text is still busy.
    @Test(arguments: [FieldReading.unreadable, .hung]) func aClipboardManagerIsNotTakenForTheApp(_ reading: FieldReading) async {
        self.mine.copy("old")
        self.field.now = reading
        var received: String?
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(10))
            self.mine.read(after: .milliseconds(1700)) { received = $0 }
            return true
        }
        let outcome = await self.insert("dictated", with: inserter)
        #expect(await self.mine.waitUntil { received != nil })
        #expect(received == "dictated")
        try? await Task.sleep(for: .milliseconds(700))
        if reading == .hung {
            #expect(outcome == .copied(
                reason: "Notes is not responding. The text is copied. If it does not appear, press ⌘V."
            ))
            #expect(self.mine.text == "dictated")
        } else {
            #expect(outcome == .inserted)
            #expect(self.mine.text == "old")
        }
    }

    /// The app answers when the paste is sent and is stuck two seconds later, when the clipboard would be restored.
    @Test func anAppThatGetsStuckNeverFindsTheOldClipboard() async {
        self.mine.copy("old")
        self.field.now = .unreadable
        let inserter = self.inserter { self.mine.read(after: .milliseconds(10)); return true }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        self.field.now = .hung
        #expect(await self.mine.waitUntil { !self.mine.types.contains(ClipboardLoan.concealed) })
        #expect(self.mine.text == "dictated")
    }

    @Test func aFieldThatStaysTheSameGetsNoFalseSuccess() async {
        self.mine.copy("old")
        let inserter = self.inserter { self.mine.read(after: .milliseconds(10)); return true }
        #expect(await self.insert("dictated", with: inserter) == .copied(
            reason: "Talkspun could not see the text arrive in Notes. The text is copied. If it is missing, press ⌘V."
        ))
        #expect(self.mine.text == "dictated")
    }

    @Test func theFieldIsJudgedByWhatChanged() {
        let before = FieldReading.text(length: 10, cursor: 4, selected: 0)
        func judge(_ text: String, _ before: FieldReading, _ now: FieldReading) -> Arrival {
            Arrival.judge(text, before: before, now: now)
        }
        #expect(judge("hello", before, .text(length: 15, cursor: 9, selected: 0)) == .arrived)
        // Some apps count an emoji as one, others as four, and some trim the space at the end.
        #expect(judge("hi 👋🏽", before, .text(length: 14, cursor: 8, selected: 0)) == .arrived)
        #expect(judge("hi 👋🏽", before, .text(length: 17, cursor: 11, selected: 0)) == .arrived)
        #expect(judge("hello ", before, .text(length: 15, cursor: 9, selected: 0)) == .arrived)
        // Replacing a selection of the same length changes only the cursor.
        let selected = FieldReading.text(length: 10, cursor: 0, selected: 5)
        #expect(judge("hello", selected, .text(length: 10, cursor: 5, selected: 0)) == .arrived)
        #expect(judge("hello", selected, selected) == .missing)
        #expect(judge("a", before, before) == .missing)
        // A terminal that prints on its own, a hidden field, and apps that say nothing.
        #expect(judge("hello", before, .text(length: 300, cursor: 290, selected: 0)) == .unknown)
        let empty = FieldReading.text(length: 0, cursor: 0, selected: 0)
        #expect(judge("hello", empty, empty) == .unknown)
        #expect(judge("hello", .unreadable, before) == .unknown && judge("hello", before, .unreadable) == .unknown)
        #expect(judge("hello", before, .hung) == .hung && judge("hello", .hung, .hung) == .hung)
    }

    @Test func aRefusedPasteCommandAlsoLeavesACopy() async {
        self.mine.copy("old")
        let inserter = self.inserter { false }
        guard case .copied = await self.insert("dictated", with: inserter) else { Issue.record("not copied"); return }
        #expect(self.mine.text == "dictated")
    }

    @Test func aCopyMadeDuringThePasteIsKept() async {
        self.mine.copy("old")
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(10)) { self.field.receive($0); self.mine.copy("new copy") }
            return true
        }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        try? await Task.sleep(for: .milliseconds(700))
        #expect(self.mine.text == "new copy")
    }

    @Test func threeQuickInsertsArriveInOrderAndTheClipboardSurvives() async {
        self.mine.copy("old")
        var received: [String] = []
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(20)) { received.append($0 ?? ""); self.field.receive($0) }
            return true
        }
        async let one = self.insert("one", with: inserter)
        await Task.yield()
        async let two = self.insert("two", with: inserter)
        await Task.yield()
        async let three = self.insert("three", with: inserter)
        #expect(await [one, two, three] == [.inserted, .inserted, .inserted])
        #expect(Set(received) == ["one", "two", "three"] && received.count == 3)
        #expect(await self.mine.waitUntil { !self.mine.types.contains(ClipboardLoan.concealed) })
        #expect(self.mine.text == "old")
    }

    /// Saving a large clipboard takes time, and the user can be in another field when it is done.
    @Test func nothingIsPastedWhenTheUserLeftJustBefore() async {
        self.mine.copy("old")
        self.focus.answer([.ready], then: .elsewhere)
        let inserter = self.inserter { Issue.record("no paste expected"); return true }
        #expect(await self.insert("dictated", with: inserter) == .copied(
            reason: "Talkspun could not get back to the text field in Notes. The text is copied. Press ⌘V to paste it."
        ))
        #expect(self.mine.text == "dictated")
    }

    @Test func whoComesBackGetsTheTextOnce() async {
        self.mine.copy("old")
        self.focus.answer([.ready, .elsewhere, .elsewhere], then: .ready)
        var received: [String?] = []
        let inserter = self.inserter {
            self.mine.read(after: .milliseconds(10)) { received.append($0); self.field.receive($0) }
            return true
        }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        #expect(received == ["dictated"])
    }

    @Test func quittingGivesTheClipboardBackAtOnce() async {
        self.mine.copy("old")
        self.field.now = .unreadable
        let inserter = self.inserter { self.mine.read(after: .milliseconds(10)); return true }
        #expect(await self.insert("dictated", with: inserter) == .inserted)
        #expect(inserter.hasClipboard)
        let began = ContinuousClock.now
        await inserter.returnClipboard()
        #expect(ContinuousClock.now - began < .seconds(1))
        #expect(self.mine.text == "old" && !inserter.hasClipboard)
    }

    @Test func onlyTheFieldOfTheRecordingGetsTheText() {
        func judge(_ role: String, password: Bool = false, ours: Bool = false, same: Bool?, rebuilt: Bool = false) -> FocusedField.Focus {
            FocusedField.judge(role: role, isPassword: password, isOurs: ours, isSame: same) { rebuilt }
        }
        #expect(judge("AXTextArea", same: true) == .ready)
        #expect(judge("AXTextArea", same: false) == .elsewhere, "another field of the same app")
        #expect(judge("AXTextArea", same: false, rebuilt: true) == .ready)
        #expect(judge("AXButton", same: false, rebuilt: true) == .elsewhere)
        for rebuilt in [false, true] { #expect(judge("AXTextField", password: true, same: false, rebuilt: rebuilt) == .elsewhere) }
        #expect(judge("AXTextField", password: true, same: nil) == .elsewhere)
        #expect(judge("AXTextField", password: true, same: true) == .ready, "dictating a password on purpose")
        // Terminals and games say little, and still take a paste.
        #expect(judge("AXWindow", same: true) == .ready && judge("", same: nil) == .ready)
        #expect(judge("AXImage", same: true) == .notText && judge("AXImage", same: false) == .elsewhere)
        #expect(judge("AXGroup", ours: true, same: true) == .notText)
    }

    @Test func aClosedAppGivesAReason() async {
        self.mine.copy("old")
        let inserter = self.inserter { Issue.record("no paste expected"); return false }
        let outcome = await inserter.insert("dictated", into: Destination(appName: "Notes", processID: 999_999))
        let reason = TypingAccess.isGranted ? "Notes was closed." : "Talkspun is not allowed to type in other apps yet."
        #expect(outcome == .copied(reason: "\(reason) The text is copied. Press ⌘V to paste it."))
        #expect(self.mine.text == "dictated")
    }

    // MARK: - Keys

    /// Reads the layouts that ship with macOS. None is enabled or selected.
    @Test(arguments: [
        ("com.apple.keylayout.US", 9), ("com.apple.keylayout.French", 9), ("com.apple.keylayout.Dvorak", 47),
        ("com.apple.keylayout.DVORAK-QWERTYCMD", 9), ("com.apple.keylayout.Russian", 9),
        ("com.apple.keylayout.Ukrainian-PC", 9), ("com.apple.keylayout.Colemak", 9),
    ]) func pasteKeyFollowsTheLayout(_ name: String, _ key: Int) throws {
        let layouts = TISCreateInputSourceList([kTISPropertyInputSourceID: name] as CFDictionary, true)
            .takeRetainedValue() as? [TISInputSource]
        let layout = try #require(layouts?.first, "macOS has no layout \(name)")
        let pointer = try #require(TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        #expect(PasteKey.code(inLayout: data) == CGKeyCode(key))
    }

    @Test func unknownLayoutsFallBackToTheUsualKey() {
        #expect(PasteKey.code(inLayout: nil) == 9 && PasteKey.code(inLayout: Data()) == 9)
    }

    /// The events are only built, never posted.
    @Test func pasteEventsAreCommandVAndThenLetGoOfCommand() {
        let events = PasteKey.events(key: 47, held: .maskShift)
        #expect(events.map(\.type) == [.keyDown, .keyUp, .flagsChanged])
        #expect(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [47, 47, 55])
        let command = CGEventFlags.maskCommand.rawValue | 0x8
        #expect(events.map(\.flags.rawValue) == [command, command, CGEventFlags.maskShift.rawValue])
        #expect(events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == EventTap.ownEventMark })
    }

    @Test func lineBreaksNeverBecomeKeystrokes() {
        for line in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}"] {
            #expect(PasteKey.chunks(of: "one" + line + "two").isEmpty)
        }
    }

    @Test func typedTextIsNeverCutInsideACharacter() {
        let text = String(repeating: "ab👨‍👩‍👧‍👦", count: 90)
        let chunks = PasteKey.chunks(of: text)
        #expect(chunks.count > 1 && chunks.allSatisfy { $0.count <= 200 })
        #expect(chunks.map { String(utf16CodeUnits: $0, count: $0.count) }.joined() == text)
        #expect(chunks.allSatisfy { String(utf16CodeUnits: $0, count: $0.count).allSatisfy { "ab👨‍👩‍👧‍👦".contains($0) } })
        #expect(PasteKey.chunks(of: "").isEmpty)
    }
}

extension SystemPasteTests {
    @Test func unavailableClipboardSurvivesMultiline() async {
        let item = NSPasteboardItem()
        item.setData(Data(count: ClipboardLoan.largestSavedItem + 1), forType: .tiff)
        self.mine.board.clearContents()
        self.mine.board.writeObjects([item])
        let count = self.mine.board.changeCount
        let outcome = await self.insert("one\ntwo", with: self.inserter { Issue.record("Unexpected paste"); return false })
        #expect(self.mine.board.changeCount == count)
        guard case let .copied(reason) = outcome else { Issue.record("Missing reason"); return }
        #expect(reason.contains("clipboard") && !reason.contains("is copied"))
    }

    @Test func terminalNamesAreWhole() async {
        for (name, terminal) in [("cmux", true), ("Rio", true), ("Hyperdrive", false), ("Shellfish", false)] {
            let outcome = await self.inserter { false }.insert("one\ntwo", into: Destination(appName: name))
            guard case let .copied(reason) = outcome else { Issue.record("Missing reason"); return }
            #expect(reason.contains("command") == terminal)
        }
    }
}
