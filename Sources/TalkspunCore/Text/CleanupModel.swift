import Foundation
import TalkspunStudent

// The cleanup model: removes fillers, repeats and corrected mistakes and writes punctuation. It runs in this process, needs
// microseconds and changes nothing when anything about the text or the answer looks wrong.

final class CleanupModel: @unchecked Sendable {
    /// The engine takes 512 words and marks. It hands longer text back as it is.
    private static let safeWords = 250
    private static let maximumBytes = 65536

    private let weights: URL?
    private let lock = NSLock()
    private var student: OpaquePointer?
    private var failed = false

    init(weights: URL? = CoreResources.url("student", "bin")) { self.weights = weights }

    deinit { self.student.map(student_close) }

    /// False when the weights are missing or damaged. Text then stays as heard.
    @discardableResult
    func warmUp() -> Bool { self.lock.withLock { self.open() != nil } }

    func clean(_ text: String) -> String {
        guard text.contains("\n"), !text.contains("`") else { return self.cleanLine(text) }
        // The engine takes one line at a time.
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { Self.isProse($0) ? self.cleanLine(String($0)) : String($0) }.joined(separator: "\n")
    }

    /// Short lines are greetings, headings or list items. They would get a period that nobody wants.
    private static func isProse(_ line: Substring) -> Bool {
        line.last.map(".?!".contains) ?? false || line.split(separator: " ").count > 8
    }

    private func cleanLine(_ text: String) -> String {
        let result = self.cleanPiece(text)
        guard result == text, text.utf8.count > Self.safeWords * 2 else { return result }
        let pieces = Self.pieces(of: text)
        return pieces.count > 1 ? pieces.map(self.cleanPiece).joined(separator: " ") : text
    }

    private func cleanPiece(_ text: String) -> String {
        guard let result = self.answer(to: text), result != text, !result.trimmed.isEmpty, Negation.isKept(from: text, in: result),
              ProtectedText.isKept(from: text, in: result) else { return text }
        return SmallNumbers.restoreWords(in: Self.withoutSecondStop(result, after: text), heard: text)
    }

    /// The engine does not see the end of a sentence behind marks like these: `He said «yes.»` would get a second period.
    private static func withoutSecondStop(_ text: String, after heard: String) -> String {
        guard text.hasSuffix("."), !heard.hasSuffix("."),
              let end = heard.last(where: { !"\"'”’»›)]}」』".contains($0) && !$0.isWhitespace }), ".?!…。？！".contains(end) else { return text }
        return String(text.dropLast())
    }

    private func answer(to text: String) -> String? {
        var text = text
        return text.withUTF8 { input in
            guard !input.isEmpty, input.count <= Self.maximumBytes,
                  memchr(input.baseAddress, 0, input.count) == nil else { return nil }
            return self.lock.withLock {
                guard let student = self.open() else { return nil }
                var count = 0
                // The answer lives in the student's own memory until the next call, so copy it inside the lock.
                guard let answer = student_clean(student, input.baseAddress, input.count, &count) else { return nil }
                if count == input.count, memcmp(answer, input.baseAddress, count) == 0 { return nil }
                return String(bytes: UnsafeRawBufferPointer(start: answer, count: count), encoding: .utf8)
            }
        }
    }

    private func open() -> OpaquePointer? {
        if self.student == nil, !self.failed {
            self.student = self.weights.flatMap { student_open($0.path) }
            self.failed = self.student == nil
            if self.failed { NSLog("Talkspun: the cleanup model did not load, so text stays as heard.") }
        }
        return self.student
    }

    /// Cuts after the first full sentence past 100 words, so every piece fits into the engine.
    private static func pieces(of text: String) -> [String] {
        var pieces: [String] = [], piece: [Substring] = []
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            if piece.count > 100, piece.last?.last.map(".?!".contains) == true, word.first?.isUppercase == true {
                pieces.append(piece.joined(separator: " "))
                piece = []
            }
            piece.append(word)
        }
        return pieces + [piece.joined(separator: " ")]
    }
}
