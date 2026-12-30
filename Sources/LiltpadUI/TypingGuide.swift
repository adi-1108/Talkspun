// How to give typing access. People give up here, so the page shows the exact dialog with the right answer marked.
import SwiftUI

enum TypingAccess {
    /// Since 27.3 macOS asks which apps may be controlled, and the answer it suggests is the wrong one.
    static var asksWhichApps: Bool { if #available(macOS 27.3, *) { true } else { false } }

    /// The list in System Settings under Privacy & Security. Apple renamed it twice within macOS 27.
    static var pane: String {
        if self.asksWhichApps { return "System & App Protection Override" }
        return if #available(macOS 27, *) { "Device Control and Data Access" } else { "Accessibility" }
    }

    static let reason = "macOS has one broad permission for this. \(Brand.name) uses it to notice your shortcut, to read the words just before the cursor so the spacing fits, and to type there."

    static let without = "Without it, start from this window or the menu bar. Your text then waits on the clipboard."
}

/// The steps in words next to a drawing of the dialog that macOS shows.
struct TypingGuide: View {
    /// What went wrong when access was given with the wrong answer. Takes the place of the steps.
    var problem: String?

    @Environment(\.page) private var page

    var body: some View {
        let narrow = self.page.width < 860
        HStack(alignment: .top, spacing: narrow ? 24 : 48) {
            VStack(alignment: .leading, spacing: 9) {
                if let problem {
                    Text(problem).font(.system(size: 15)).lineSpacing(3).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
                } else if TypingAccess.asksWhichApps {
                    self.step(1, Text("In \(self.strong(TypingAccess.pane)) click \(self.strong("+")) and choose \(self.strong(Brand.name))"))
                    self.step(2, Text("Choose \(self.strong("Override System Protections")), not “Choose Apps”"))
                    self.step(3, Text("Come back here"))
                } else {
                    self.step(1, Text("Find \(self.strong(Brand.name)) under \(self.strong(TypingAccess.pane))"))
                    self.step(2, Text("Switch it on"))
                    self.step(3, Text("Come back here"))
                }
            }
            .frame(maxWidth: narrow ? 270 : 320, alignment: .leading)
            if TypingAccess.asksWhichApps { DialogDrawing() } else { SwitchDrawing() }
        }
    }

    private func strong(_ text: String) -> Text { Text(text).foregroundStyle(.ink).fontWeight(.semibold) }

    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").monospacedDigit().foregroundStyle(.ink).fontWeight(.semibold)
            text.foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 15))
        .accessibilityElement(children: .combine)
    }
}

/// The question macOS 27 asks after an app was added, in its own words. A drawing, so nothing in it can be clicked.
private struct DialogDrawing: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose Apps for “\(Brand.name)” to Control").font(.system(size: 12, weight: .semibold)).foregroundStyle(.ink)
            HStack(spacing: 8) {
                Text("Choose Apps")
                    .strikethrough(color: .quiet).foregroundStyle(.quiet)
                    .frame(width: 96, height: 26)
                    .background(RoundedRectangle.soft(7).fill(Color.fill))
                Text("Override System Protections")
                    .foregroundStyle(.ink)
                    .frame(width: 188, height: 26)
                    .background(RoundedRectangle.soft(7).fill(Color.fill))
                    .padding(4)
                    .overlay(RoundedRectangle.soft(11).strokeBorder(Color.ink, lineWidth: 2))
            }
            .font(.system(size: 12, weight: .medium))
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, 16).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 10)
        .background(RoundedRectangle.soft(14).fill(Color.raised))
        .overlay(RoundedRectangle.soft(14).strokeBorder(Color.ink.opacity(0.12), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Drawing of the macOS dialog. Choose Override System Protections.")
    }
}

/// The row with the switch, as macOS showed it before version 27.
private struct SwitchDrawing: View {
    var body: some View {
        HStack(spacing: 60) {
            Text(Brand.name).font(.system(size: 13, weight: .medium)).foregroundStyle(.ink)
            ZStack(alignment: .trailing) {
                Capsule().fill(Color.ink)
                Circle().fill(Color.paper).padding(2.5)
            }
            .frame(width: 38, height: 22)
            .padding(4)
            .overlay(Capsule().strokeBorder(Color.ink, lineWidth: 2))
        }
        .padding(14)
        .background(RoundedRectangle.soft(14).fill(Color.raised))
        .overlay(RoundedRectangle.soft(14).strokeBorder(Color.ink.opacity(0.12), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel("Drawing of the row in System Settings with its switch on.")
    }
}
