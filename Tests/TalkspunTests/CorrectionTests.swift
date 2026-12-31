import TalkspunModel
import Testing
@testable import TalkspunUI

struct CorrectionTests {
    @Test func comparisonPreservesLinesAndNumbering() {
        let written = "Plan:\n1. Buy seeds\n2. Plant them\n\nWe can start."
        let diff = WordDiff(heard: "plan number one buy seeds number two plant them new paragraph we can start", written: written)
        #expect(diff.sentences.count == 1)
        #expect(String(WordDiff.text(diff.written) { _ in }.characters) == written)
    }

    @Test func oneFixKeepsTheHeardWords() throws {
        let record = TranscriptRecord(text: "Try Talkspan, please.", heard: "try talk span please")
        let fix = try #require(Correction(record, edited: "Try Talkspun, please."))
        #expect(fix.spoken == "talk span")
        #expect(fix.written == "Talkspun")
        let old = VocabularyEntry(spoken: ["tock spool"], written: "Talkspun")
        let merged = fix.entry(in: [old])
        #expect(merged.id == old.id && merged.spoken == ["tock spool", "talk span"])
        #expect(fix.entry(in: [merged]) == merged)
        #expect(fix.entry(in: []).spoken == ["talk span"])
    }

    @Test func rememberOnlyOnRequest() throws {
        let model = AppModel()
        let record = TranscriptRecord(text: "Help Talkspan.", heard: "help Talkspan")
        var saved: TranscriptRecord?
        model.actions.saveTranscript = { saved = $0 }
        model.actions.saveVocabulary = { model.vocabulary = [$0] }
        var edited = record
        edited.text = "Help Talkspun."
        let fix = try #require(Correction(record, edited: edited.text))
        #expect(model.save(edited, remembering: nil) == nil)
        #expect(model.vocabulary.isEmpty && saved == edited)
        #expect(model.save(edited, remembering: fix) == nil)
        #expect(model.vocabulary.first?.spoken == ["Talkspan"])
        #expect(model.vocabulary.first?.written == "Talkspun")
    }

    @Test func learnOneSpellingAtATime() throws {
        let record = TranscriptRecord(text: "Meet Kavery Nayar today.", heard: "um meet Kavery Nayar today")
        let fix = try #require(Correction(record, edited: "Meet Kaveri Nair today."))
        #expect(fix.spoken == "Kavery Nayar" && fix.written == "Kaveri Nair")
        let old = VocabularyEntry(written: "Kaveri Nair")
        #expect(fix.entry(in: [old]).id == old.id)
        #expect(Correction(record, edited: record.text) == nil)
        #expect(Correction(record, edited: "Meet today.") == nil)
        #expect(Correction(record, edited: "Meet Kavery Nayar today!") == nil)
        #expect(Correction(record, edited: "Call Kavery Nayar tomorrow.") == nil)
    }
}
