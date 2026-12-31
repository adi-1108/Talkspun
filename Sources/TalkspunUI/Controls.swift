// Buttons, keycaps, switches and the ruled text field. Button metrics and roles come from BloodUI.
import AppKit
import SwiftUI
import TalkspunModel

struct AppButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, danger }
    enum Size { case small, medium }

    var kind = Kind.secondary
    var size = Size.medium

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: self.kind, size: self.size, isEnabled: self.isEnabled)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let size: Size
        let isEnabled: Bool
        @WrapperState private var hovering = false

        var body: some View {
            let metrics = self.size == .small ? BloodTokens.sm : BloodTokens.md
            let shape = RoundedRectangle.soft(self.size == .small ? 8 : 9)
            self.configuration.label
                .font(.system(size: self.size == .small ? 13 : 14, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(self.foreground)
                .padding(.horizontal, self.size == .small ? 12 : 16)
                .frame(minWidth: metrics.height, minHeight: metrics.height)
                .background(shape.fill(self.background))
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .opacity(self.configuration.isPressed ? BloodTokens.pressed : 1)
                .scaleEffect(self.configuration.isPressed ? BloodTokens.scale : 1)
                .onHover { self.hovering = $0 }
        }

        private var role: (bg: BloodTokens.Ink, fg: BloodTokens.Ink, border: CGFloat) {
            switch self.kind {
            case .primary: BloodTokens.defaultRole
            case .secondary: BloodTokens.secondaryRole
            case .ghost, .danger: BloodTokens.ghostRole
            }
        }

        private var foreground: Color {
            // A faded primary button turns into a muddy slab in dark mode, so a button that is off is simply quiet.
            if !self.isEnabled { return .quiet }
            // Red only when the pointer is on it. A page full of red bins would shout.
            if self.kind == .danger { return self.hovering ? .danger : .quiet }
            return switch self.role.fg {
            case .primary_foreground: .paper
            default: .ink
            }
        }

        private var background: Color {
            if !self.isEnabled { return self.role.bg == .clear ? .clear : .fill }
            let active = self.hovering
            return switch self.role.bg {
            case .primary: active ? .ink.mix(with: .paper, by: 0.14) : .ink
            case .secondary: active ? .fill.mix(with: .ink, by: 0.07) : .fill
            default: active ? .fill : .clear
            }
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(_ kind: AppButtonStyle.Kind = .secondary, _ size: AppButtonStyle.Size = .medium) -> AppButtonStyle {
        AppButtonStyle(kind: kind, size: size)
    }
}

extension Color {
    /// Only for deleting things.
    static let danger = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: 0xFF8A8A) : NSColor(hex: 0xB3261E)
    })
}

/// A copy button that says so for a moment.
struct CopyButton: View {
    var title = "Copy"
    let text: String
    let model: AppModel
    var kind = AppButtonStyle.Kind.secondary
    var size = AppButtonStyle.Size.medium

    @WrapperState private var copied = false

    var body: some View {
        Button {
            self.model.actions.copy(self.text)
            self.copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                self.copied = false
            }
        } label: {
            // Both labels take part in layout, so the button never changes width.
            ZStack {
                Text(self.title).opacity(self.copied ? 0 : 1)
                Text("Copied").opacity(self.copied ? 1 : 0)
            }
        }
        .buttonStyle(.app(self.kind, self.size))
        .accessibilityLabel(self.copied ? "Copied" : self.title)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Image(systemName: self.symbol).font(.system(size: 13, weight: .medium)).frame(width: 8)
        }
        .buttonStyle(.app(self.danger ? .danger : .ghost, .small))
        .accessibilityLabel(self.label)
        .help(self.label)
    }
}

// MARK: - Selection

struct StandingWord: View {
    let text: String
    let chosen: Bool
    var size: CGFloat = 14
    /// With it, one line moves from word to word.
    var line: Namespace.ID?

    var body: some View {
        Text(self.text)
            .font(.system(size: self.size, weight: .medium))
            .foregroundStyle(self.chosen ? .ink : .quiet)
            .frame(minHeight: 30)
            .overlay(alignment: .bottom) {
                if self.chosen {
                    let rule = Rectangle().fill(.ink).frame(height: 2)
                    if let line { rule.matchedGeometryEffect(id: "line", in: line) } else { rule.transition(.opacity) }
                }
            }
            .contentShape(.rect)
    }
}

/// A row of words. The chosen one stands on a line, like the text on the page.
struct WordPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    let label: String

    @Namespace private var line

    var body: some View {
        HStack(spacing: 18) {
            ForEach(self.options, id: \.value) { option in
                let chosen = option.value == self.selection
                Button {
                    withAnimation(.settle) { self.selection = option.value }
                } label: {
                    StandingWord(text: option.title, chosen: chosen, line: self.line)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.label)
    }
}

struct AppToggleStyle: ToggleStyle {
    var showsLabel = false

    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.settle) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 12) {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Color.ink : Color.rule)
                    Circle().fill(configuration.isOn ? Color.paper : Color.white).padding(2.5)
                }
                .frame(width: 38, height: 22)
                .contentShape(.focusEffect, Capsule())
                if self.showsLabel { configuration.label }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: - Writing

/// A field is a line to write on. The line turns to ink while it has the focus.
struct RuledField: View {
    let prompt: String
    @Binding var text: String
    var size: CGFloat = 15
    var weight = Font.Weight.regular
    var symbol: String?
    /// Changing this number moves the cursor into the field.
    var focusRequest = 0
    var submit: () -> Void = {}

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: self.size - 1, weight: .medium)).foregroundStyle(.quiet)
            }
            TextField("", text: self.$text)
                .textFieldStyle(.plain)
                .foregroundStyle(.ink)
                .focused(self.$focused)
                .onSubmit(self.submit)
                .accessibilityLabel(self.prompt)
                // The system draws its own prompt too pale to read on paper.
                .background(alignment: .leading) {
                    if self.text.isEmpty { Text(self.prompt).foregroundStyle(.quiet).lineLimit(1).accessibilityHidden(true) }
                }
                .font(.system(size: self.size, weight: self.weight))
        }
        .padding(.bottom, 7)
        .overlay(alignment: .bottom) {
            Rectangle().fill(self.focused ? Color.ink : Color.quiet).frame(height: self.focused ? 2 : 1)
        }
        .contentShape(.rect)
        .onTapGesture { self.focused = true }
        .onChange(of: self.focusRequest) { self.focused = true }
    }
}

/// Progress is the line being drawn.
struct ProgressRule: View {
    let value: Double
    let label: String

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Rectangle().fill(.rule)
                Rectangle().fill(.ink).frame(width: area.size.width * min(1, max(0, self.value)))
            }
        }
        .frame(height: 2)
        .animation(.linear(duration: 0.2), value: self.value)
        .accessibilityElement()
        .accessibilityLabel(self.label)
        .accessibilityValue(Text(self.value, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Keycaps

/// The shortcut as the keys on the keyboard, with Apple's own legends.
struct Keycaps: View {
    enum Size { case small, large }

    let shortcut: Shortcut
    var size = Size.small
    /// Pressed keys sit lower and light up while the microphone is live.
    var pressed = false

    var body: some View {
        HStack(spacing: self.size == .large ? 8 : 5) {
            ForEach(Array(KeyLegend.legends(for: self.shortcut).enumerated()), id: \.offset) { _, legend in
                Keycap(legend: legend, size: self.size, pressed: self.pressed)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(KeyLegend.spoken(self.shortcut))
    }
}

struct KeyLegend: Hashable {
    var symbol: String
    /// "right option". Nil for keys that carry only their letter.
    var name: String?

    static func legends(for shortcut: Shortcut) -> [KeyLegend] {
        let order: [Shortcut.Modifier] = [.function, .leftControl, .rightControl, .leftOption, .rightOption,
                                          .leftShift, .rightShift, .leftCommand, .rightCommand]
        var legends = order.filter(shortcut.modifiers.contains).map { key in
            KeyLegend(symbol: key.symbol, name: key.side.map { "\($0.lowercased()) \(self.name(of: key))" })
        }
        if shortcut.keyCode != nil { legends.append(KeyLegend(symbol: shortcut.keyLabel ?? "?")) }
        return legends
    }

    static func spoken(_ shortcut: Shortcut) -> String {
        self.legends(for: shortcut).map { $0.name ?? ($0.symbol == "fn" ? "Function" : $0.symbol) }.joined(separator: " and ")
    }

    private static func name(of key: Shortcut.Modifier) -> String {
        switch key {
        case .leftControl, .rightControl: "control"
        case .leftOption, .rightOption: "option"
        case .leftShift, .rightShift: "shift"
        case .leftCommand, .rightCommand: "command"
        case .function: "function"
        }
    }
}

private struct Keycap: View {
    let legend: KeyLegend
    let size: Keycaps.Size
    let pressed: Bool

    var body: some View {
        let large = self.size == .large
        let lip: CGFloat = large ? 4 : 2
        let radius: CGFloat = large ? 11 : 6
        self.face
            .foregroundStyle(self.pressed ? .ember : .ink)
            .frame(minWidth: large ? 60 : 26, minHeight: large ? 56 : 24)
            .background(RoundedRectangle.soft(radius).fill(.raised))
            .overlay(RoundedRectangle.soft(radius).strokeBorder(Color.ink.opacity(0.14), lineWidth: 1))
            .offset(y: self.pressed ? lip - 1 : 0)
            .padding(.bottom, lip)
            // The side of the key, seen from slightly above.
            .background(RoundedRectangle.soft(radius).fill(Color.rule))
            .animation(.easeOut(duration: 0.08), value: self.pressed)
    }

    @ViewBuilder private var face: some View {
        switch (self.size, self.legend.name) {
        case (.large, let name?):
            VStack(alignment: .trailing, spacing: 0) {
                Text(self.legend.symbol).font(.system(size: 18, weight: .medium))
                Spacer(minLength: 0)
                Text(name).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: 104, height: 56)
        case (.large, nil):
            Text(self.legend.symbol).font(.system(size: self.legend.symbol.count > 1 ? 16 : 22, weight: .medium)).padding(.horizontal, 14)
        case (.small, let name?):
            Text("\(self.legend.symbol) \(name)").font(.system(size: 12, weight: .medium)).padding(.horizontal, 8)
        case (.small, nil):
            Text(self.legend.symbol).font(.system(size: 12, weight: .medium)).padding(.horizontal, 7)
        }
    }
}
