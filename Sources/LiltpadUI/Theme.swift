// The few colours, sizes and type styles every view uses. Paper and ink are neutral; ember only ever means "the microphone is live".
import AppKit
import SwiftUI

/// With Command Line Tools alone, `@State` resolves to a macro whose plugin only ships with Xcode. The wrapper type always works.
typealias WrapperState<Value> = SwiftUI.State<Value>

enum Palette {
    static let paper = dynamic(light: 0xF5F5F4, dark: 0x171615)
    /// Things that lie on the paper: keycaps, the open transcript, the overlay.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x242221)
    /// Hovered, selected and secondary button fills.
    static let fill = dynamic(light: 0xE6E5E3, dark: 0x34312E)
    /// The thread at rest, and its shaded strand.
    static let rule = dynamic(light: 0xBAB7B4, dark: 0x5A5652)
    static let ruleDeep = dynamic(light: 0x98948F, dark: 0x403D3A)
    static let quiet = dynamic(light: 0x625E5A, dark: 0xA8A39E)
    static let ink = dynamic(light: 0x1C1A19, dark: 0xF1EFED)
    /// The thread while the microphone is live, and its shaded strand.
    static let ember = dynamic(light: 0xC24114, dark: 0xFF9670)
    static let emberDeep = dynamic(light: 0xA0350E, dark: 0xDE7049)

    private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .init(hex: dark) : .init(hex: light)
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    static let paper = Color(nsColor: Palette.paper)
    static let raised = Color(nsColor: Palette.raised)
    static let fill = Color(nsColor: Palette.fill)
    static let rule = Color(nsColor: Palette.rule)
    static let quiet = Color(nsColor: Palette.quiet)
    static let ink = Color(nsColor: Palette.ink)
    static let ember = Color(nsColor: Palette.ember)
}

extension ShapeStyle where Self == Color {
    static var paper: Color { .init(nsColor: Palette.paper) }
    static var raised: Color { .init(nsColor: Palette.raised) }
    static var rule: Color { .init(nsColor: Palette.rule) }
    static var quiet: Color { .init(nsColor: Palette.quiet) }
    static var ink: Color { .init(nsColor: Palette.ink) }
    static var ember: Color { .init(nsColor: Palette.ember) }
}

/// Page geometry. The margin narrows in small windows so the text keeps its width.
struct PageMetrics: Equatable {
    var width: CGFloat
    var height: CGFloat

    static let titlebar: CGFloat = 52
    var margin: CGFloat { self.width < 860 ? 32 : 56 }
    /// The text column. What is left on the right belongs to the voice.
    var column: CGFloat { min(860, (self.width - self.margin) * 0.72) }
    /// Type size of the one large sentence, and with it the size of the thread.
    var hero: CGFloat {
        if self.width < 860 || self.height < 600 { return 32 }
        return self.width >= 1200 && self.height >= 800 ? 56 : 44
    }
    /// Reading width for lists and settings.
    var content: CGFloat { min(860, self.width - self.margin * 2) }
}

extension Animation {
    /// One curve for everything that moves: quick start, long calm end, no overshoot.
    static let settle = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.35)
}

private struct ReducesMotionKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    /// Overrides the system's Reduce Motion setting. The renderer needs it, so pictures do not depend on the Mac that makes them.
    public var reducesMotion: Bool? {
        get { self[ReducesMotionKey.self] }
        set { self[ReducesMotionKey.self] = newValue }
    }
}

/// Everything changes at once for people who asked for less motion.
struct CalmMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.reducesMotion) private var chosen

    func body(content: Content) -> some View {
        content.transaction { if self.chosen ?? self.system { $0.animation = nil } }
    }
}

extension RoundedRectangle {
    static func soft(_ radius: CGFloat) -> RoundedRectangle { .init(cornerRadius: radius, style: .continuous) }
}
