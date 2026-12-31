// Opens the real interface on demo data. `--render <folder> [name]` writes every screen as an image
// instead, and `--overlay <folder>` only the recording overlay. `--check` measures.
import AppKit
import SwiftUI
import TalkspunModel
import TalkspunUI

@main enum Preview {
    static func main() throws {
        let arguments = CommandLine.arguments
        let app = NSApplication.shared
        if let flag = arguments.firstIndex(of: "--render"), arguments.indices.contains(flag + 1) {
            app.setActivationPolicy(.accessory)
            try Renderer.run(folder: URL(fileURLWithPath: arguments[flag + 1]),
                             only: arguments.indices.contains(flag + 2) ? arguments[flag + 2] : nil)
            return
        }
        if let flag = arguments.firstIndex(of: "--overlay"), arguments.indices.contains(flag + 1) {
            app.setActivationPolicy(.accessory)
            return try Renderer.run(folder: URL(fileURLWithPath: arguments[flag + 1]), only: nil, overlayOnly: true)
        }
        if let flag = arguments.firstIndex(of: "--check") {
            app.setActivationPolicy(.accessory)
            return Checks.run(only: arguments.indices.contains(flag + 1) ? arguments[flag + 1] : nil)
        }
        app.setActivationPolicy(.regular)
        let stage = LiveDemo(welcome: arguments.contains("--welcome"), rows: arguments.contains("--thousands") ? 5_000 : nil)
        app.delegate = stage
        app.run()
    }
}

/// The interactive preview: every action works on the demo data, and dictation plays an invented voice.
private final class LiveDemo: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private var everything: [TranscriptRecord]
    private lazy var overlay = RecordingOverlay(model: self.model)
    private var window: NSWindow?
    private var speech: Task<Void, Never>?

    init(welcome: Bool, rows: Int?) {
        self.everything = rows.map(Demo.thousands) ?? Demo.transcripts
        self.model = Scene.model {
            guard welcome else { return }
            $0.preferences.welcomed = false
            $0.microphone = .undecided
            $0.typing = .undecided
            $0.packs[0].state = .available
        }
        super.init()
        self.model.transcripts = welcome ? [] : self.everything
        self.wire()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: RootView(model: self.model))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func wire() {
        let model = self.model
        model.actions.toggleDictation = { [weak self] in self?.toggle() }
        model.actions.cancelDictation = { [weak self] in self?.stop(deliver: false) }
        model.actions.requestMicrophone = { model.microphone = .granted }
        model.actions.requestTyping = { model.typing = .granted }
        model.actions.search = { [weak self] query in
            guard let everything = self?.everything else { return }
            let words = query.split(separator: " ")
            model.transcripts = everything.filter { record in words.allSatisfy { record.text.localizedStandardContains($0) } }
        }
        model.actions.saveTranscript = { [weak self] record in
            if let index = self?.everything.firstIndex(where: { $0.id == record.id }) { self?.everything[index] = record }
            model.actions.search(model.query)
        }
        model.actions.deleteTranscripts = { ids in model.transcripts.removeAll { ids.contains($0.id) } }
        model.actions.deleteAllTranscripts = { model.transcripts = [] }
        model.actions.saveVocabulary = { entry in
            let known = model.vocabulary.filter { $0.id != entry.id }.flatMap(\.spoken)
            if let double = entry.spoken.first(where: known.contains) {
                model.notice = "“\(double)” is already in your vocabulary."
                return
            }
            if let index = model.vocabulary.firstIndex(where: { $0.id == entry.id }) { model.vocabulary[index] = entry } else {
                model.vocabulary.insert(entry, at: 0)
            }
        }
        model.actions.deleteVocabulary = { id in model.vocabulary.removeAll { $0.id == id } }
        model.actions.transcribeFiles = { urls in model.files += urls.map { .init(name: $0.lastPathComponent, state: .working(0.3)) } }
        model.actions.clearFiles = { model.files = [] }
        model.actions.removePack = { id in if let index = model.packs.firstIndex(where: { $0.id == id }) { model.packs[index].state = .available } }
        model.actions.installPack = { id in
            Task {
                guard let index = model.packs.firstIndex(where: { $0.id == id }) else { return }
                for step in 0...50 {
                    model.packs[index].state = .downloading(Double(step) / 50)
                    try? await Task.sleep(for: .milliseconds(60))
                }
                model.packs[index].state = .ready
            }
        }
    }

    private func toggle() {
        if self.model.phase == .listening { return self.stop(deliver: true) }
        guard !self.model.phase.isActive else { return }
        self.model.latest = nil
        self.model.draft = ""
        self.model.levels = Array(repeating: 0, count: 64)
        self.model.phase = .starting
        self.overlay.show()
        self.speech = Task { [model] in
            // Opening a real microphone takes about this long.
            try? await Task.sleep(for: .milliseconds(180))
            if Task.isCancelled { return }
            model.phase = .listening
            model.listeningSince = .now
            var voice = Demo.Voice(seed: 42)
            let words = Demo.hero.text.split(separator: " ")
            for tick in 0... {
                try? await Task.sleep(for: .milliseconds(33))
                if Task.isCancelled { return }
                model.levels = model.levels.dropFirst() + [voice.next()]
                // The draft follows the voice with the delay a real recognizer has.
                let heard = max(0, min(words.count, (tick - 25) / 11))
                let draft = words.prefix(heard).joined(separator: " ")
                if draft != model.draft { model.draft = draft }
            }
        }
    }

    private func stop(deliver: Bool) {
        self.speech?.cancel()
        self.model.phase = deliver ? .finishing : .idle
        guard deliver else { return self.overlay.hide() }
        Task { [model, overlay] in
            try? await Task.sleep(for: .milliseconds(240))
            var record = Demo.hero
            record.id = UUID()
            record.date = .now
            model.latest = record
            model.transcripts.insert(record, at: 0)
            model.phase = .idle
            try? await Task.sleep(for: .seconds(1.4))
            overlay.hide()
        }
    }
}
