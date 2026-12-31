import TalkspunModel
import Testing
@testable import TalkspunUI

struct CorrectionTests {
    @Test func rememberTheNameWithoutItsPossessive() throws {
        let record = TranscriptRecord(text: "Read Sidharth’s note.", heard: "Read Sidharth's note.")
        let fix = try #require(Correction(record, edited: "Read Siddharth’s note."))
        let entry = fix.entry(in: [])
        #expect(entry.spoken == ["Sidharth"])
        #expect(entry.written == "Siddharth")
    }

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

extension CorrectionTests {
    @Test func keepOnlyWordsThatCanBeRemembered() {
        let record = TranscriptRecord(text: "Ask Kaverry today", heard: "ask um Kavery today")
        #expect(Correction(record, edited: "Ask Kaveri today")?.spoken == "Kavery")
        for (old, new) in [("the", "a"), ("there", "their"), ("he's", "she's"), ("she’s here", "he’s here")] {
            #expect(Correction(TranscriptRecord(text: old, heard: old), edited: new) == nil)
        }
    }

    @Test func commandsAreFormatting() {
        let record = TranscriptRecord(text: "- Milk\n- Tea\n- Jam", heard: "bullet point milk bullet point tea bullet point jam")
        #expect(record.words == 3)
        #expect(WordDiff(heard: record.heard, written: record.text).summary == "Written word for word as heard")
        let plan = WordDiff(heard: "Number one try it number two buy it new paragraph done",
                            written: "1. Try it\n2. Buy it\n\nDone")
        #expect(plan.summary == "Written word for word as heard")
    }
}

extension CorrectionTests {
    @Test func draftSurvivesAnotherRowAndFailedSave() {
        let model = AppModel()
        let a = TranscriptRecord(text: "One", heard: "one"), b = TranscriptRecord(text: "Two", heard: "two")
        model.corrections[a.id] = "Changed"
        model.corrections[b.id] = "Another"
        model.corrections[b.id] = nil
        struct Failure: Error {}
        model.actions.saveTranscript = { _ in throw Failure() }
        var attempted = a
        attempted.text = "Changed"
        #expect(model.save(attempted, remembering: nil) != nil)
        #expect(model.corrections[a.id] == "Changed")
    }

    @Test func saveIsPrimaryForRealWords() {
        let known = TranscriptRecord(text: "flower", heard: "flower")
        let unknown = TranscriptRecord(text: "Kavery", heard: "Kavery")
        #expect(Correction(known, edited: "flour")?.preferRemember == false)
        #expect(Correction(unknown, edited: "Kaveri")?.preferRemember == true)
    }
}

extension CorrectionTests {
    @Test func listSummaryStillCountsRealCorrections() {
        let diff = WordDiff(heard: "one, tea, two, toast, three, juice", written: "1. Tea\n2. Toast\n3. Milk")
        #expect(diff.summary == "1 word changed")
        #expect(WordDiff(heard: "new line hello", written: "\nHello").summary == "Written word for word as heard")
    }
}
