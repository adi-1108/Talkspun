// Talkspun on the command line: the same speech and text code as the app, for scripts and measurements.
import Foundation
import TalkspunCore
import TalkspunModel

@main
struct CLI {
    static let usage = """
    talkspun-cli transcribe [--json] [--clean] [--accurate] [--packs a,b] <audio or video files...>
    talkspun-cli packs [--json]
    talkspun-cli install <pack>
    talkspun-cli bench [--clean] [--accurate] [--packs a,b] <folder with .wav or .flac files and a .tsv of file<TAB>reference>

    --clean     also run the cleanup that the app runs on dictated text
    --accurate  let Apple's transcriber write the English, if its model is on this Mac
    --json      one JSON object per line
    --packs     language packs to choose from; without it all installed ones
    --models    folder of the language packs, if not \(PackStore.defaultFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))

    Everything runs on this Mac. Only install uses the network.
    """

    struct Problem: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { self.errorDescription = text }
    }

    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0) // A line is out as soon as it is done, also into a file.
        do {
            try await self.run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            self.complain(error.localizedDescription)
            exit(1)
        }
    }

    static func complain(_ text: String) { FileHandle.standardError.write(Data("talkspun-cli: \(text)\n".utf8)) }

    static func run(_ arguments: [String]) async throws {
        let options = try Options(arguments)
        let store = PackStore(folder: options.models)
        switch options.command {
        case "transcribe" where !options.names.isEmpty:
            try await self.transcribe(options, store)
        case "packs" where options.names.isEmpty:
            try self.list(store.catalog(), asJSON: options.json)
        case "install" where options.names.count == 1:
            try await self.install(options.names[0], store)
        case "bench" where options.names.count == 1:
            try await Bench(options: options, store: store).run()
        case "help", "--help", "-h", nil:
            print(self.usage)
        default:
            throw Problem("This is not how it works.\n\n\(self.usage)")
        }
    }

    static func recognizer(_ options: Options, _ store: PackStore) async throws -> AccurateSpeech {
        let packs = options.packs ?? store.catalog().filter { $0.state == .ready }.map(\.id)
        guard !packs.isEmpty else { throw Problem("No language pack is installed. Get one with: talkspun-cli install en-ru-uk") }
        let speech = AccurateSpeech(TinySpeech(models: options.models))
        try await speech.prepare(packs: packs, muted: [])
        if options.accurate {
            guard await AppleSpeech.state() == .ready else { throw Problem("Apple's English model is not on this Mac. Switch it on in Talkspun's settings.") }
            speech.isAccurate = true
        }
        return speech
    }

    static func write(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    // MARK: - Commands

    struct Transcript: Encodable {
        var file: String
        var text: String
        /// What was heard, when `text` was cleaned up.
        var heard: String?
        var words: [RecognizedSpeech.Word]
        var pack: String?
        /// Length of the audio.
        var seconds: Double
        /// Time it took, without reading the file.
        var milliseconds: Double
    }

    static func transcribe(_ options: Options, _ store: PackStore) async throws {
        let speech = try await self.recognizer(options, store)
        let finisher = options.clean ? Cleanup() : nil
        var failures = 0
        for name in options.names {
            do {
                let samples = try await AudioFile.samples(of: URL(fileURLWithPath: name))
                let start = ContinuousClock.now
                let result = try await speech.transcribe(samples, progress: nil)
                let text = finisher?.apply(to: result) ?? result.text
                let time = (ContinuousClock.now - start).milliseconds
                if options.json {
                    try self.write(Transcript(file: name, text: text, heard: finisher == nil ? nil : result.text, words: result.words,
                                              pack: result.packID, seconds: (Double(samples.count) / 16).rounded() / 1000, milliseconds: time))
                } else {
                    if options.names.count > 1 { print("\(name):") }
                    print(text)
                }
            } catch {
                failures += 1
                self.complain(error.localizedDescription)
            }
        }
        if failures > 0 { throw Problem("\(failures) of \(options.names.count) files failed.") }
    }

    static func list(_ packs: [LanguagePack], asJSON: Bool) throws {
        struct Row: Encodable { var id: String; var languages: [String]; var installed: Bool; var bytes: Int64 }
        let width = packs.map(\.id.count).max() ?? 0
        for pack in packs {
            if asJSON {
                try self.write(Row(id: pack.id, languages: pack.languages, installed: pack.state == .ready, bytes: pack.downloadBytes))
            } else {
                let size = pack.state == .ready ? "installed" : pack.downloadBytes.formatted(.byteCount(style: .file))
                let columns = [(pack.id, width), (size, 10)].map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }
                print("\(columns.joined(separator: "  "))  \(pack.languages.joined(separator: ", "))")
            }
        }
    }

    static func install(_ id: String, _ store: PackStore) async throws {
        let isTerminal = isatty(STDERR_FILENO) != 0
        try await store.install(id) { done in
            if isTerminal { FileHandle.standardError.write(Data("\r\(Int(done * 100)) %".utf8)) }
        }
        if isTerminal { FileHandle.standardError.write(Data("\r".utf8)) }
        print("\(id) is installed.")
    }
}

/// The cleanup step of the app, with its standard settings and no vocabulary.
struct Cleanup {
    private let finisher = TextFinisher()
    private let preferences: Preferences = {
        var preferences = Preferences()
        preferences.cleanup = true
        return preferences
    }()

    init() { self.finisher.warmUp() }

    func apply(to heard: RecognizedSpeech) -> String {
        self.finisher.finish(heard.text, language: heard.language, destination: Destination(), vocabulary: [], preferences: self.preferences)
    }
}

struct Options {
    var command: String?
    var names: [String] = []
    var json = false
    var clean = false
    var accurate = false
    var packs: [String]?
    var models = PackStore.defaultFolder

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        func value(of option: String) throws -> String {
            guard let value = rest.popFirst() else { throw CLI.Problem("\(option) needs a value.") }
            return value
        }
        while let next = rest.popFirst() {
            switch next {
            case "--json": self.json = true
            case "--clean": self.clean = true
            case "--accurate": self.accurate = true
            case "--packs": self.packs = try value(of: next).split(separator: ",").map(String.init)
            case "--models": self.models = URL(fileURLWithPath: try value(of: next), isDirectory: true)
            case "--": self.names += rest; rest = []
            case _ where self.command == nil: self.command = next
            case _ where next.hasPrefix("--"): throw CLI.Problem("There is no option \(next).")
            default: self.names.append(next)
            }
        }
    }
}

extension Duration {
    var milliseconds: Double {
        let (seconds, atto) = self.components
        return ((Double(seconds) * 1000 + Double(atto) / 1e15) * 10).rounded() / 10
    }
}
