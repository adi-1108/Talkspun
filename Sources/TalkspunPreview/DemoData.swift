// Invented data for the preview and the screenshots. No real people, companies or recordings.
import Foundation
import TalkspunModel
import TalkspunUI

enum Demo {
    /// Twenty past five this afternoon, so the pictures do not depend on when they are made.
    static let now = Calendar.current.startOfDay(for: .now).addingTimeInterval(17.34 * 3600)

    static let list = TranscriptRecord(date: now, text: "Things to buy:\n- Potting soil\n- Two tomato plants\n- Twine",
                                       heard: "Things to buy, bullet point potting soil, bullet point two tomato plants, bullet point twine",
                                       place: "Notes", language: "en", audioSeconds: 7, latencyMilliseconds: 220)

    static let packs: [LanguagePack] = [
        LanguagePack(id: "en-ru-uk", languages: ["English", "Russian", "Ukrainian"], downloadBytes: 33_400_935, state: .ready),
        LanguagePack(id: "fr-de", languages: ["French", "German"], downloadBytes: 32_274_593),
        LanguagePack(id: "en-es-it-pt", languages: ["English", "Spanish", "Italian", "Portuguese"], downloadBytes: 32_201_841),
        LanguagePack(id: "hi-mr-ur", languages: ["Hindi", "Marathi", "Urdu"], downloadBytes: 31_845_582),
        LanguagePack(id: "pl-cs-sk", languages: ["Polish", "Czech", "Slovak"], downloadBytes: 31_813_763),
        LanguagePack(id: "ja", languages: ["Japanese"], downloadBytes: 38_764_152),
    ]

    static let microphones = [
        Microphone(id: "built-in", name: "MacBook Pro Microphone"),
        Microphone(id: "desk", name: "Desk Microphone"),
    ]

    static let vocabulary = [
        VocabularyEntry(written: "Sunfold"),
        VocabularyEntry(spoken: ["merry gold lane", "marry gold lane"], written: "Marigold Lane"),
        VocabularyEntry(spoken: ["zoey"], written: "Zoë"),
        VocabularyEntry(spoken: ["odd let", "outlet cafe"], written: "Café Odlet"),
        VocabularyEntry(spoken: ["read me"], written: "README.md"),
        VocabularyEntry(spoken: ["my sign off"], written: "Warm wishes from the garden team"),
    ]

    static let hero = TranscriptRecord(
        date: now.addingTimeInterval(-40),
        text: "The tomatoes can go outside on Thursday, and bring the basil in before it rains.",
        heard: "The tomatoes can go outside on Wednesday, no, Thursday, and and bring the basil in before it rains.",
        place: "Messages", language: "en", audioSeconds: 7, latencyMilliseconds: 238)

    static let draft = "Let’s plant the beans along the south wall this year, and leave the corner"
    static let longDraft = "I walked the whole garden this morning and made a list. The gate needs a new hinge, the third bed is still too wet to dig, and somebody left the hose running behind the shed. If the weather holds we could paint the bench on Saturday, and I would like to try the tall sunflowers along the fence so the"

    static let long = "I walked the whole garden this morning and made a list. The gate needs a new hinge, the third bed is still too wet to dig, and somebody left the hose running behind the shed.\n\nIf the weather holds, we could paint the bench on Saturday. I would also like to try the tall sunflowers along the fence, so the neighbours can see them from the kitchen. The seeds are in the blue tin on the top shelf, next to the twine.\n\nFor the summer lunch we need about thirty chairs. The school offered to lend us twelve, and there are ten in the cellar, which leaves eight to find. I can ask at the library. Please write down anything I forgot, and let’s go through it together on Thursday evening."

    static let typingProblem = "\(Brand.name) may only work in some apps, so macOS holds back its shortcut. In System Settings, under Privacy & Security > System & App Protection Override, change \(Brand.name) from \"Choose Apps\" to \"Override System Protections\"."

    static let longHeard = "I walked the whole garden this morning and made a list. The gate needs a new hinge, the the third bed is still too wet to dig, and somebody left the hose running behind the shed. Literal new paragraph. If the weather holds, you know, we could paint the bench on Sunday, no, Saturday. I would also like to try the tall sunflowers along the fence, so the neighbours can see them from the kitchen. The seeds are in the blue tin on the top shelf, next to the twine. Literal new paragraph. For the summer lunch we need about twenty, sorry, thirty chairs. The school offered to lend us twelve, and there are ten in the cellar, which leaves eight to find. I can ask at the library. Please write down anything I forgot, and let’s go through it together on Thursday evening."

    static let german = TranscriptRecord(
        date: now.addingTimeInterval(-40),
        text: "Die Grundstücksverkehrsgenehmigungszuständigkeit klären wir am Donnerstagnachmittag, und die Gartenbewässerungsanlage bleibt vorläufig ausgeschaltet.",
        heard: "äh die grundstücksverkehrsgenehmigungszuständigkeit klären wir am mittwoch nein am donnerstagnachmittag und die gartenbewässerungsanlage bleibt vorläufig ausgeschaltet",
        place: "Notes", language: "de", audioSeconds: 11, latencyMilliseconds: 312)

    /// Newest first, spread over the last days.
    static let transcripts: [TranscriptRecord] = {
        let lines: [(hoursAgo: Double, text: String, heard: String, place: String, seconds: Double, ms: Double)] = [
            (0.6, "Can we move lunch to half past one? I want to finish the drawings first.",
             "Can we move lunch to half past one, you know? I want to finish the drawings first.", "Messages", 5, 214),
            (1.4, "Things to buy: twine, two bags of compost, a new hinge for the gate.",
             "Things to buy, literal colon twine, two bags of compost, a new hinge for the the gate.", "Notes", 8, 251),
            (7.9, "Thank you for the photos. The one with the wheelbarrow made everybody laugh, and we would love to print it for the kitchen wall.",
             "Thank you for the photos. The one with the wheelbarrow made everybody laugh, you know, and we would love to print it for the kitchen wall.", "Mail", 11, 297),
            (25, "The bus leaves at 8:40, so let’s meet at the bakery ten minutes before.",
             "The bus leaves at 8:30, sorry, 8:40, so let’s meet at the bakery ten minutes before.", "Messages", 6, 226),
            (26.5, "Rename the folder to spring plans and delete the empty one.",
             "Rename the folder to spring plans and delete the empty one.", "Notes", 4, 189),
            (28, "The story opens with a lighthouse keeper who collects weather reports from places that do not exist.",
             "The story opens with, you know, a lighthouse keeper who collects weather reports from places that do not exist.", "Pages", 9, 262),
            (50, "Remind me on Tuesday to water the lemon tree while they are away.",
             "Remind me on Monday, no, Tuesday to water the lemon tree while they are away.", "Reminders", 6, 208),
            (52, "I like the second version better. The colours are calmer, and the title finally has room to breathe.",
             "I like the first, I mean, the second version better. The colours are calmer, and the title finally has room to breathe.", "Mail", 8, 243),
        ]
        return lines.map {
            TranscriptRecord(date: now.addingTimeInterval(-$0.hoursAgo * 3600), text: $0.text, heard: $0.heard, place: $0.place,
                             language: "en", audioSeconds: $0.seconds, latencyMilliseconds: $0.ms)
        }
    }()

    static func thousands(_ count: Int) -> [TranscriptRecord] {
        (0..<count).map { index in
            var record = self.transcripts[index % self.transcripts.count]
            record.id = UUID()
            record.date = .now.addingTimeInterval(-Double(index) * 2_700)
            return record
        }
    }

    static let files: [AppModel.FileJob] = [
        .init(name: "Garden meeting in March.m4a", state: .done(TranscriptRecord(
            text: "Welcome, everyone. We have three things on the list today: the new beds by the south wall, the summer lunch, and who takes the keys in July. Let’s start with the beds, because the soil arrives on Friday and somebody has to be here at eight.",
            heard: "", source: .file, place: "Garden meeting in March.m4a", audioSeconds: 19))),
        .init(name: "Interview with the lighthouse keeper.mov", state: .working(0.62)),
        .init(name: "Voice memo 14.wav", state: .waiting),
        .init(name: "Old tape, side B.mp3", state: .failed("This file has no sound in it.")),
    ]

    /// Levels like real speech: syllables in words, words in phrases, a breath now and then.
    struct Voice {
        private var seed: UInt64
        private var pending: [Float] = []

        init(seed: UInt64 = 11) { self.seed = seed }

        private mutating func random() -> Float {
            self.seed = self.seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float((self.seed >> 33) % 10_000) / 10_000
        }

        mutating func next() -> Float {
            while self.pending.isEmpty {
                let syllables = Int(self.random() * 3) + 1, loud = 0.35 + self.random() * 0.65
                for index in 0..<syllables {
                    let length = 4 + Int(self.random() * 4), peak = loud * (index == 0 ? 1 : 0.4 + self.random() * 0.45)
                    for step in 0..<length {
                        self.pending.append(0.05 + peak * sin(Float.pi * (Float(step) + 0.5) / Float(length)) * 0.95)
                    }
                }
                let pause = self.random() < 0.16 ? 14 : 2
                for _ in 0..<pause { self.pending.append(0.02 + self.random() * 0.03) }
            }
            return self.pending.removeFirst()
        }

        static func window(seed: UInt64 = 11) -> [Float] {
            var voice = Voice(seed: seed)
            return (0..<64).map { _ in voice.next() }
        }
    }
}
