// Whether a paste arrived, judged by the text field itself.
//
// Somebody reading the clipboard is not proof: clipboard managers such as Alfred and Raycast read every new entry within
// a moment, and macOS does not say who read. Taking that for the paste and restoring the clipboard is how other
// dictation apps end up pasting the user's old clipboard (Handy issue 502).

/// What a text field says about itself, in UTF-16 units.
enum FieldReading: Equatable, Sendable {
    case text(length: Int, cursor: Int, selected: Int)
    /// Games, terminals drawn on the graphics card and some browsers tell nothing.
    case unreadable
    /// The app did not answer in time, so it has not handled the paste either.
    case hung
}

enum Arrival: Equatable, Sendable {
    case arrived
    /// The field works and shows that nothing happened.
    case missing
    case hung
    /// The field cannot tell. The clipboard read is then the best sign there is.
    case unknown

    static func judge(_ text: String, before: FieldReading, now: FieldReading) -> Arrival {
        if now == .hung { return .hung }
        guard case let .text(oldLength, oldCursor, selected) = before, case let .text(length, cursor, _) = now
        else { return .unknown }
        // VS Code, Google Docs and web terminals keep a hidden field that is always empty. It proves nothing.
        if now == before { return length > 0 ? .missing : .unknown }
        // Apps count emoji differently and may add or trim a space.
        let expected = text.count - 1...text.utf16.count + 1
        let isThere = expected.contains(length - oldLength + selected) || expected.contains(cursor - oldCursor)
        return isThere ? .arrived : .unknown
    }
}
