// Choosing and downloading a language pack. Used in the welcome steps, on Dictate and in Settings.
import SwiftUI
import TalkspunModel

struct PackChooser: View {
    @Bindable var model: AppModel

    static func sentence(_ model: AppModel) -> String {
        let loading = model.packs.contains { if case .downloading = $0.state { true } else { false } }
        return loading ? "Getting your languages" : "Which languages do you speak?"
    }

    private var pack: LanguagePack? {
        self.model.packs.first { if case .downloading = $0.state { true } else { false } }
            ?? self.model.packs.first { self.model.preferences.packs.contains($0.id) } ?? self.model.packs.first
    }

    var body: some View {
        if let pack {
            VStack(alignment: .leading, spacing: 18) {
                self.explanation(pack).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.quiet)
                    .frame(maxWidth: 520, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                SpokenLanguages(pack: pack, model: self.model)
                HStack(spacing: 10) {
                    switch pack.state {
                    case let .downloading(value):
                        Text("\(Phrases.size(Int64(Double(pack.downloadBytes) * value))) of \(Phrases.size(pack.downloadBytes))")
                            .font(.system(size: 15).monospacedDigit()).foregroundStyle(.quiet)
                    case .failed:
                        Button("Try again") { self.model.actions.installPack(pack.id) }.buttonStyle(.app(.primary))
                        PackMenu(model: self.model)
                    default:
                        Button("Download, \(Phrases.size(pack.downloadBytes))") { self.model.actions.installPack(pack.id) }
                            .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
                        PackMenu(model: self.model)
                    }
                }
            }
        }
    }

    private func explanation(_ pack: LanguagePack) -> Text {
        switch pack.state {
        case .downloading: Text("This happens once. After that \(Brand.name) works without the internet.")
        case let .failed(reason): Text(reason)
        default: Text(pack.languages.count > 1 ? "One download covers these. Turn off what you do not speak, and \(Brand.name) mishears you less. You can add more languages later."
            : "You can add more languages later, and \(Brand.name) hears which one you are speaking.")
        }
    }
}

/// The whole catalog.
private struct PackMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        Menu {
            ForEach(self.model.packs) { pack in
                Button(Phrases.list(pack.languages)) {
                    self.model.preferences.packs = [pack.id]
                    self.model.preferences.mutedLanguages = []
                }
            }
        } label: {
            MenuLabel(text: "Other languages")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.app(.secondary))
        .fixedSize()
    }
}

/// The languages of one pack. The ones the user speaks stand on a line, the others are never heard.
struct SpokenLanguages: View {
    let pack: LanguagePack
    @Bindable var model: AppModel

    var body: some View {
        if self.pack.languages.count == 1 {
            StandingWord(text: self.pack.languages[0], chosen: true, size: 15)
        } else {
            HStack(spacing: 18) {
                ForEach(Array(zip(self.pack.codes, self.pack.languages)), id: \.0) { code, name in
                    let spoken = !self.model.preferences.mutedLanguages.contains(code)
                    Button { withAnimation(.settle) { self.model.toggleLanguage(code, of: self.pack) } } label: { StandingWord(text: name, chosen: spoken, size: 15) }
                        .buttonStyle(.plain)
                        .accessibilityRepresentation {
                            Toggle(name, isOn: Binding { spoken } set: { _ in self.model.toggleLanguage(code, of: self.pack) })
                        }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Languages you speak")
        }
    }
}

extension AppModel {
    /// The last one of a pack stays on: a pack that listens for nothing makes no sense.
    func toggleLanguage(_ code: String, of pack: LanguagePack) {
        if self.preferences.mutedLanguages.remove(code) != nil { return }
        let others = pack.codes.filter { $0 != code && !self.preferences.mutedLanguages.contains($0) }
        if !others.isEmpty { self.preferences.mutedLanguages.insert(code) }
    }
}

struct MenuLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: BloodTokens.md.gap) {
            Text(self.text).lineLimit(1).truncationMode(.tail).frame(maxWidth: 300)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
        }
    }
}
