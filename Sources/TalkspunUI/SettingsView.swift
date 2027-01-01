// Every preference on one page. Group names stand on the left, choices on the right.
import AppKit
import SwiftUI
import TalkspunModel

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.page) private var page
    @WrapperState private var confirmsDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                self.dictation
                self.languages
                self.writing
                self.app
                self.about
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, self.page.margin)
            .padding(.top, 24)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(AppToggleStyle())
        .confirmationDialog("Delete all transcripts?", isPresented: self.$confirmsDelete) {
            Button("Delete all", role: .destructive) { self.model.actions.deleteAllTranscripts() }
        } message: {
            Text("Every kept transcript is removed from this Mac. This cannot be undone.")
        }
    }

    // MARK: Groups

    private var dictation: some View {
        self.group("Dictation") {
            ShortcutRow(model: self.model)
            Row("How the key works", self.activationHelp) {
                WordPicker(selection: self.$model.preferences.activation,
                           options: [(.automatic, "Both"), (.hold, "Hold"), (.toggle, "Press")], label: "How the key works")
            }
            Row("Microphone") {
                Menu {
                    Picker("Microphone", selection: self.$model.preferences.microphoneID) {
                        Text("Same as the Mac").tag(String?.none)
                        ForEach(self.model.microphones) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    MenuLabel(text: self.microphoneName)
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.app(.secondary, .small)).fixedSize()
                .accessibilityLabel("Microphone: \(self.microphoneName)")
            }
            if self.model.typing != .granted || self.model.typingProblem != nil {
                VStack(alignment: .leading, spacing: 16) {
                    Row("Typing in other apps", self.model.typing == .granted ? self.model.typingProblem : TypingAccess.reason) {
                        if self.model.typing != .granted {
                            Button("Open System Settings") { self.model.actions.requestTyping() }.buttonStyle(.app(.secondary, .small))
                        }
                    }
                    if self.model.typing != .granted { TypingGuide(problem: self.model.typingProblem) }
                }
            }
        }
    }

    private var activationHelp: String {
        switch self.model.preferences.activation {
        case .automatic: "Hold it while you talk, or tap once to start and once to stop."
        case .hold: "\(Brand.name) listens as long as you hold the key."
        case .toggle: "Press once to start and once to stop."
        }
    }

    private var microphoneName: String {
        guard let id = self.model.preferences.microphoneID else { return "Same as the Mac" }
        return self.model.microphones.first { $0.id == id }?.name ?? "Not connected"
    }

    private var languages: some View {
        self.group("Languages") {
            ForEach(self.model.packs.filter { $0.state != .available }) { PackRow(pack: $0, model: self.model) }
            let more = self.model.packs.filter { $0.state == .available }
            if !more.isEmpty {
                Menu("Add languages") {
                    ForEach(more) { pack in
                        Button("\(Phrases.list(pack.languages)), \(Phrases.size(pack.downloadBytes))") {
                            self.model.actions.installPack(pack.id)
                        }
                    }
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.app(.secondary, .small)).fixedSize()
            }
            if let apple = self.model.appleModel { AccurateRow(state: apple, model: self.model) }
        }
    }

    private var writing: some View {
        self.group("Writing") {
            Row("Clean up what I say", "Leaves out “um”, “you know” and repeats, and follows your corrections. English only.") {
                Toggle("Clean up what I say", isOn: self.$model.preferences.cleanup)
            }
            Row("Lists and new lines", "Say “bullet point”, “number one”, “new line” or “new paragraph”. English only.") {
                Toggle("Lists and new lines", isOn: self.$model.preferences.lists)
            }
            Row("Write symbols I name", "Say “literal comma”, “literal question mark” or “fire emoji” to get the real thing.") {
                Toggle("Write symbols I name", isOn: self.$model.preferences.spokenSymbols)
            }
        }
    }

    private var app: some View {
        self.group("App") {
            Row("Live line over other apps") {
                WordPicker(selection: self.$model.preferences.overlay,
                           options: [(.bottom, "Bottom"), (.top, "Top"), (.hidden, "Hidden")], label: "Live line over other apps")
            }
            Row("Appearance") {
                WordPicker(selection: self.$model.preferences.appearance,
                           options: [(.system, "System"), (.light, "Light"), (.dark, "Dark")], label: "Appearance")
            }
            Row("Sounds", "A soft tone when listening starts and stops.") {
                Toggle("Sounds", isOn: self.$model.preferences.sounds)
            }
            Row("Open at login") { Toggle("Open at login", isOn: self.$model.preferences.launchAtLogin) }
            Row("Keep transcripts", "They stay in a database on this Mac. Switched off, nothing is written down.") {
                Toggle("Keep transcripts", isOn: self.$model.preferences.keepHistory)
            }
            if !self.model.transcripts.isEmpty {
                Button("Delete all transcripts") { self.confirmsDelete = true }.buttonStyle(.app(.danger, .small)).padding(.leading, -12)
            }
        }
    }

    private var about: some View {
        self.group("About") {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(Brand.name) \(self.model.version)").font(.system(size: 15, weight: .medium)).foregroundStyle(.ink)
                Text("Free and open source under the GNU General Public License, version 3. Speech recognition is TinyASR by Denis Karaush, Telegram (Apache 2.0). Parts of the dictation engine come from FluidVoice by altic-dev (GPL 3). Button design tokens come from BloodUI by Denish Navadiya (MIT).")
                    .font(.system(size: 13)).lineSpacing(4).foregroundStyle(.quiet).textSelection(.enabled)
                    .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                Button("Source code on GitHub") { self.model.actions.openSource() }.buttonStyle(.app(.secondary, .small))
            }
        }
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(title).font(.system(size: 20, weight: .medium)).foregroundStyle(.ink)
                .frame(width: self.page.width < 860 ? 136 : 200, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 20) { rows() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Row<Control: View>: View {
    let title: String
    let help: String?
    let control: Control

    init(_ title: String, _ help: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = help
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                Text(self.title).font(.system(size: 15, weight: .medium)).foregroundStyle(.ink)
                if let help {
                    Text(help).font(.system(size: 13)).lineSpacing(2).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            self.control
        }
        .frame(minHeight: 32)
    }
}

private struct AccurateRow: View {
    let state: LanguagePack.State
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Row("More accurate English", self.help) {
                HStack(spacing: 12) {
                    if self.needsDownload {
                        Button(self.state == .available ? "Download" : "Try again") { self.model.actions.installAppleModel() }
                            .buttonStyle(.app(.secondary, .small))
                    }
                    Toggle("More accurate English", isOn: self.$model.preferences.accurate)
                }
            }
            if case let .downloading(value) = self.state { ProgressRule(value: value, label: "Downloading Apple's English model") }
        }
    }

    /// Switching it on downloads the model. This is for when that failed, or macOS has removed the model since.
    private var needsDownload: Bool {
        guard self.model.preferences.accurate else { return false }
        if case .failed = self.state { return true }
        return self.state == .available
    }

    private var help: String {
        let use = "Apple's transcriber writes the final text. It makes fewer mistakes, but does not listen for your vocabulary."
        switch self.state {
        case .ready: return use
        case .available: return "\(use) macOS downloads it from Apple once, about 370 MB."
        case let .downloading(value): return "Downloading from Apple, \(value.formatted(.percent.precision(.fractionLength(0))))"
        case let .failed(reason): return reason
        }
    }
}

private struct PackRow: View {
    let pack: LanguagePack
    @Bindable var model: AppModel

    var body: some View {
        let name = Phrases.list(self.pack.languages)
        VStack(alignment: .leading, spacing: 10) {
            if self.pack.state == .ready, self.pack.languages.count > 1, self.isUsed.wrappedValue {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        SpokenLanguages(pack: self.pack, model: self.model)
                        Text("\(self.help). Turn off what you do not speak.").font(.system(size: 13)).foregroundStyle(.quiet)
                    }
                    Spacer(minLength: 0)
                    self.controls(name)
                }
            } else {
                Row(name, self.help) { self.controls(name) }
            }
            if case let .downloading(value) = self.pack.state { ProgressRule(value: value, label: "Downloading \(name)") }
        }
    }

    @ViewBuilder private func controls(_ name: String) -> some View {
        switch self.pack.state {
        case .ready:
            if !self.isLast {
                HStack(spacing: 4) {
                    IconButton(symbol: "trash", label: "Remove \(name)", danger: true) { self.model.actions.removePack(self.pack.id) }
                    Toggle("Listen for \(name)", isOn: self.isUsed)
                }
            }
        case .failed:
            Button("Try again") { self.model.actions.installPack(self.pack.id) }.buttonStyle(.app(.secondary, .small))
        default: EmptyView()
        }
    }

    private var help: String {
        switch self.pack.state {
        case .ready: "On this Mac, \(Phrases.size(self.pack.downloadBytes))"
        case let .downloading(value): "Downloading, \(value.formatted(.percent.precision(.fractionLength(0))))"
        case let .failed(reason): reason
        case .available: Phrases.size(self.pack.downloadBytes)
        }
    }

    /// Without any pack in use there is nothing to dictate with, so the last one cannot be switched off.
    private var isLast: Bool {
        let used = self.model.packs.filter { $0.state == .ready && self.model.preferences.packs.contains($0.id) }
        return used.count == 1 && used[0].id == self.pack.id
    }

    private var isUsed: Binding<Bool> {
        Binding { self.model.preferences.packs.contains(self.pack.id) } set: { use in
            self.model.preferences.packs.removeAll { $0 == self.pack.id }
            if use { self.model.preferences.packs.append(self.pack.id) }
        }
    }
}
