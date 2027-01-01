// Every screen and state the renderer writes. Each scene is a fresh model, so none depends on another.
import AppKit
import TalkspunModel
import TalkspunUI

struct Scene {
    var name: String
    var size = CGSize(width: 1000, height: 680)
    var welcomeStep = 0
    /// Shows the scene as people see it who asked macOS for less motion.
    var stillThread = false
    var model: () -> AppModel
    /// Runs in the finished window, for states that only a user can reach.
    var act: (NSWindow) -> Void = { _ in }

    static let small = CGSize(width: 760, height: 520)
    static let large = CGSize(width: 1440, height: 900)

    /// A set up app with some history.
    static func model(_ change: (AppModel) -> Void = { _ in }) -> AppModel {
        let model = AppModel()
        model.microphone = .granted
        model.typing = .granted
        model.packs = Demo.packs
        model.microphones = Demo.microphones
        model.transcripts = Demo.transcripts
        model.vocabulary = Demo.vocabulary
        model.stats = UsageStats(wordsToday: 48, wordsTotal: 2_310, week: [212, 340, 96, 410, 188, 265, 48], wordsPerMinute: 134,
                                 medianLatencyMilliseconds: 240)
        model.preferences.welcomed = true
        model.preferences.mutedLanguages = ["uk"]
        change(model)
        return model
    }

    static func listening(_ draft: String, seed: UInt64 = 11, seconds: TimeInterval = 6) -> (AppModel) -> Void {
        { model in
            model.phase = .listening
            model.draft = draft
            model.levels = Demo.Voice.window(seed: seed)
            model.listeningSince = .now.addingTimeInterval(-seconds)
        }
    }

    private static func finished(_ record: TranscriptRecord) -> (AppModel) -> Void {
        { model in
            model.latest = record
            model.transcripts.insert(record, at: 0)
        }
    }

    private static func fresh(_ model: AppModel) { model.transcripts = [] }

    static let all: [Scene] = dictate + welcome + pages + sizes

    static let dictate: [Scene] = [
        Scene(name: "dictate-listening") { model(listening(Demo.draft)) },
        Scene(name: "dictate-listening-first-words") { model(listening("Good morning", seed: 4, seconds: 1)) },
        Scene(name: "dictate-listening-reduced-motion", stillThread: true) { model(listening(Demo.draft)) },
        Scene(name: "dictate-listening-long") { model(listening(Demo.longDraft, seed: 5, seconds: 24)) },
        Scene(name: "dictate-list") { model(finished(Demo.list)) },
        Scene(name: "dictate-finished") { model(finished(Demo.hero)) },
        Scene(name: "dictate-finished-long") {
            model(finished(TranscriptRecord(date: Demo.now, text: Demo.long, heard: Demo.longHeard, place: "Notes", audioSeconds: 58, latencyMilliseconds: 540)))
        },
        Scene(name: "dictate-finished-german") { model(finished(Demo.german)) },
        Scene(name: "dictate-starting") { model { $0.phase = .starting } },
        Scene(name: "dictate-finishing") { model { $0.phase = .finishing; $0.draft = Demo.draft + " for the bees" } },
        Scene(name: "dictate-empty") { model(fresh) },
        Scene(name: "dictate-clipboard") {
            model {
                finished(Demo.hero)($0)
                $0.typing = .denied
                $0.notice = "Copied. Press ⌘V to paste"
            }
        },
        Scene(name: "dictate-needs-microphone") { model { fresh($0); $0.microphone = .undecided } },
        Scene(name: "dictate-microphone-denied") { model { $0.microphone = .denied } },
        Scene(name: "dictate-needs-language") { model { fresh($0); $0.packs[0].state = .available } },
        Scene(name: "dictate-language-downloading") { model { fresh($0); $0.packs[0].state = .downloading(0.44) } },
        Scene(name: "dictate-needs-typing") { model { fresh($0); $0.typing = .undecided } },
        Scene(name: "dictate-typing-problem") { model { finished(Demo.hero)($0); $0.typing = .denied; $0.typingProblem = Demo.typingProblem } },
        Scene(name: "dictate-typing-problem-first") { model { fresh($0); $0.typing = .denied; $0.typingProblem = Demo.typingProblem } },
        Scene(name: "dictate-failed") { model { $0.phase = .failed("The microphone was unplugged") } },
    ]

    static let welcome: [Scene] = [
        Scene(name: "welcome-1") { first() },
        Scene(name: "welcome-2-microphone", welcomeStep: 1) { first() },
        Scene(name: "welcome-3-typing", welcomeStep: 2) { first { $0.microphone = .granted } },
        Scene(name: "welcome-4-language", welcomeStep: 3) { first { $0.microphone = .granted; $0.typing = .granted } },
        Scene(name: "welcome-4-downloading", welcomeStep: 3) {
            first { $0.microphone = .granted; $0.typing = .granted; $0.packs[0].state = .downloading(0.62) }
        },
        Scene(name: "welcome-4-try", welcomeStep: 3) { ready() },
        Scene(name: "welcome-4-listening", welcomeStep: 3) { ready(listening("Hello, this is my first")) },
        Scene(name: "welcome-4-done", welcomeStep: 3) {
            ready { $0.latest = TranscriptRecord(text: "Hello, this is my first sentence.", heard: "hello this is my first sentence") }
        },
    ]

    private static func first(_ change: (AppModel) -> Void = { _ in }) -> AppModel {
        model {
            $0.preferences.welcomed = false
            $0.microphone = .undecided
            $0.typing = .undecided
            $0.packs[0].state = .available
            fresh($0)
            change($0)
        }
    }

    private static func ready(_ change: (AppModel) -> Void = { _ in }) -> AppModel {
        first {
            $0.microphone = .granted
            $0.typing = .granted
            $0.packs[0].state = .ready
            change($0)
        }
    }

    static let pages: [Scene] = [
        Scene(name: "transcripts") { model { $0.page = .transcripts } },
        Scene(name: "transcripts-list", model: {
            model { $0.page = .transcripts; $0.transcripts.insert(Demo.list, at: 0) }
        }, act: { press($0, keys: [125, 36]) }),
        Scene(name: "transcripts-open", model: { model { $0.page = .transcripts } }, act: { press($0, keys: [125, 125, 125, 125, 36]) }),
        Scene(name: "transcripts-correction", model: {
            model {
                $0.page = .transcripts
                $0.transcripts.insert(TranscriptRecord(date: Demo.now, text: "Ask Sunfolde for the seed list.",
                                                       heard: "ask Sunfolde for the seed list"), at: 0)
            }
        }, act: { window in
            press(window, keys: [125, 36])
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: "e", charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14) else { return }
            _ = window.performKeyEquivalent(with: event)
            RunLoop.main.run(until: .now.addingTimeInterval(0.2))
            (window.firstResponder as? NSTextView)?.insertText("Sunfold", replacementRange: NSRange(location: 4, length: 8))
        }),
        Scene(name: "transcripts-open-long", model: {
            model {
                $0.page = .transcripts
                finished(TranscriptRecord(date: Demo.now, text: Demo.long, heard: Demo.longHeard, place: "Notes", language: "en",
                                          audioSeconds: 58, latencyMilliseconds: 540))($0)
                $0.latest = nil
            }
        }, act: { press($0, keys: [125, 36]) }),
        Scene(name: "transcripts-search") {
            model {
                $0.page = .transcripts
                $0.query = "the gate"
                $0.transcripts = $0.transcripts.filter { $0.text.contains("gate") }
            }
        },
        Scene(name: "transcripts-empty") { model { $0.page = .transcripts; fresh($0); $0.stats = UsageStats() } },
        Scene(name: "vocabulary") { model { $0.page = .vocabulary } },
        Scene(name: "vocabulary-name", model: { model { $0.page = .vocabulary } }, act: { type($0, ["Riverleaf"]) }),
        Scene(name: "vocabulary-example", model: { model { $0.page = .vocabulary } }, act: { type($0, ["Sunflower Field", "sun flour field"]) }),
        Scene(name: "vocabulary-duplicate", model: {
            model { model in
                model.page = .vocabulary
                model.actions.saveVocabulary = { model.notice = "“\($0.spoken[0])” is already in your vocabulary." }
            }
        }, act: { type($0, ["Read Me", "read me"]); press($0, keys: [36]) }),
        Scene(name: "vocabulary-empty") { model { $0.page = .vocabulary; $0.vocabulary = [] } },
        Scene(name: "files") { model { $0.page = .files; $0.files = Demo.files } },
        Scene(name: "files-empty") { model { $0.page = .files } },
        Scene(name: "settings-lists", size: CGSize(width: 1000, height: 1280)) {
            model { $0.page = .settings; $0.preferences.cleanup = false; $0.preferences.spokenSymbols = false }
        },
        Scene(name: "settings", size: CGSize(width: 1000, height: 1280)) {
            model { $0.page = .settings; $0.packs[1].state = .downloading(0.35); $0.appleModel = .ready; $0.preferences.accurate = true }
        },
        Scene(name: "settings-accurate-off", size: CGSize(width: 1000, height: 1280)) {
            model { $0.page = .settings; $0.appleModel = .available }
        },
        Scene(name: "settings-accurate-downloading", size: CGSize(width: 1000, height: 1280)) {
            model { $0.page = .settings; $0.appleModel = .downloading(0.4); $0.preferences.accurate = true }
        },
        Scene(name: "settings-accurate-failed", size: small) {
            model { $0.page = .settings; $0.appleModel = .failed("Apple's model could not be downloaded. The Internet connection appears to be offline."); $0.preferences.accurate = true }
        },
        Scene(name: "settings-typing-off") { model { $0.page = .settings; $0.typing = .denied } },
    ]

    static let sizes: [Scene] = [
        Scene(name: "small-dictate-listening", size: small) { model(listening(Demo.draft)) },
        Scene(name: "small-dictate-finished", size: small) { model(finished(Demo.hero)) },
        Scene(name: "small-dictate-german", size: small) { model(finished(Demo.german)) },
        Scene(name: "small-dictate-clipboard", size: small) {
            model { finished(Demo.hero)($0); $0.typing = .denied; $0.notice = "Copied. Press ⌘V to paste" }
        },
        Scene(name: "small-dictate-needs-typing", size: small) { model { fresh($0); $0.typing = .undecided } },
        Scene(name: "small-welcome-1", size: small) { first() },
        Scene(name: "small-welcome-3-typing", size: small, welcomeStep: 2) { first { $0.microphone = .granted } },
        // The pack with the longest row of names.
        Scene(name: "small-welcome-4-language", size: small, welcomeStep: 3) {
            first {
                $0.microphone = .granted
                $0.typing = .granted
                $0.packs[0] = LanguagePack(id: "bg-sr-hr-bs-sl-mk", languages: ["Bulgarian", "Serbian", "Croatian", "Bosnian", "Slovenian", "Macedonian"],
                                           downloadBytes: 36_792_910)
                $0.preferences.packs = ["bg-sr-hr-bs-sl-mk"]
                $0.preferences.mutedLanguages = ["sr", "mk"]
            }
        },
        Scene(name: "small-transcripts-open", size: small, model: { model { $0.page = .transcripts } }, act: { press($0, keys: [125, 36]) }),
        Scene(name: "small-vocabulary", size: small) { model { $0.page = .vocabulary } },
        Scene(name: "small-files", size: small) { model { $0.page = .files; $0.files = Demo.files } },
        Scene(name: "small-settings", size: small) { model { $0.page = .settings } },
        Scene(name: "large-dictate-listening", size: large) { model(listening(Demo.draft)) },
        Scene(name: "large-dictate-finished", size: large) { model(finished(Demo.hero)) },
        Scene(name: "large-transcripts", size: large) { model { $0.page = .transcripts } },
    ]

    // MARK: Input

    /// Key presses go straight to this window, never through the system.
    static func press(_ window: NSWindow, keys: [UInt16]) {
        let characters: [UInt16: String] = [125: "\u{F701}", 126: "\u{F700}", 36: "\r"]
        if let field = fields(in: window.contentView).first { window.makeFirstResponder(field) }
        for key in keys {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters[key] ?? "",
                    charactersIgnoringModifiers: characters[key] ?? "", isARepeat: false, keyCode: key) else { continue }
                window.sendEvent(event)
            }
            RunLoop.main.run(until: .now.addingTimeInterval(0.06))
        }
    }

    static func type(_ window: NSWindow, _ texts: [String]) {
        for (field, text) in zip(fields(in: window.contentView), texts) {
            window.makeFirstResponder(field)
            (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        }
    }

    private static func fields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []
        return own + view.subviews.flatMap { self.fields(in: $0) }
    }
}
