// Choosing and downloading a language pack. Used in the welcome steps, on Dictate and in Settings.
import LiltpadModel
import SwiftUI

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
                HStack(spacing: 10) {
                    switch pack.state {
                    case let .downloading(value):
                        Text(Phrases.list(pack.languages)).font(.system(size: 15, weight: .medium)).foregroundStyle(.ink)
                        Text("\(Phrases.size(Int64(Double(pack.downloadBytes) * value))) of \(Phrases.size(pack.downloadBytes))")
                            .font(.system(size: 15).monospacedDigit()).foregroundStyle(.quiet)
                    case .failed:
                        PackMenu(model: self.model, chosen: pack)
                        Button("Try again") { self.model.actions.installPack(pack.id) }.buttonStyle(.app(.primary))
                    default:
                        PackMenu(model: self.model, chosen: pack)
                        Button("Download, \(Phrases.size(pack.downloadBytes))") { self.model.actions.installPack(pack.id) }
                            .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }

    private func explanation(_ pack: LanguagePack) -> Text {
        switch pack.state {
        case .downloading: Text("This happens once. After that \(Brand.name) works without the internet.")
        case let .failed(reason): Text(reason)
        default: Text("Each pack covers a few languages, and \(Brand.name) hears which one you are speaking. You can add more in Settings.")
        }
    }
}

/// The language names of one pack, with the whole catalog behind them.
private struct PackMenu: View {
    @Bindable var model: AppModel
    let chosen: LanguagePack

    var body: some View {
        Menu {
            ForEach(self.model.packs) { pack in
                Button(Phrases.list(pack.languages)) { self.model.preferences.packs = [pack.id] }
            }
        } label: {
            MenuLabel(text: Phrases.list(self.chosen.languages))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.app(.secondary))
        .fixedSize()
        .accessibilityLabel("Languages: \(Phrases.list(self.chosen.languages))")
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
