// The shared composition of Dictate and Welcome: one large sentence lying on the thread, with everything else below it.
import AppKit
import SwiftUI

private struct PageMetricsKey: EnvironmentKey {
    static let defaultValue = PageMetrics(width: 1000, height: 680)
}

extension EnvironmentValues {
    var page: PageMetrics {
        get { self[PageMetricsKey.self] }
        set { self[PageMetricsKey.self] = newValue }
    }
}

/// Where the text leaves room for the voice, measured inside the text column.
struct HeroEnd: Equatable {
    /// End of the last word.
    var last: CGFloat = 0
    /// End of the longest line above it. Beyond that the thread may swing as high as it likes.
    var above: CGFloat = 0
}

struct Stage<Hero: View, Below: View>: View {
    let model: AppModel
    var heroEnd: HeroEnd
    var progress: CGFloat = 0
    /// The thread stands in still waves beside the text.
    var standing = false
    /// Scrolling text ends just above the line instead of standing on it.
    var scrolls: (CGFloat) -> Bool = { _ in false }
    /// The part under the line never gets smaller than this, so the line stays put from state to state.
    var belowHeight: CGFloat
    /// Gets the height the page has left for the text.
    @ViewBuilder var hero: (CGFloat) -> Hero
    @ViewBuilder var below: Below

    @Environment(\.page) private var page

    /// Room under the line for descenders and the dips of the thread.
    static var descent: CGFloat { 22 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { area in
                let room = area.size.height - Self.descent - 12
                ZStack(alignment: .bottomLeading) {
                    VoiceLine(model: self.model, shape: self.shape).frame(height: min(190, area.size.height))
                    self.hero(room)
                        .frame(width: self.page.column, alignment: .leading)
                        .alignmentGuide(.bottom) { size in
                            self.scrolls(room) ? size[.bottom] + Self.descent + 4 : size[.lastTextBaseline] + Self.descent
                        }
                        .padding(.leading, self.page.margin)
                }
                .frame(width: area.size.width, height: area.size.height, alignment: .bottomLeading)
                .mask { self.fade }
            }
            self.below
                .padding(.horizontal, self.page.margin)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, minHeight: self.belowHeight, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var shape: LineShape {
        // Larger pages get larger type, and the thread grows with it.
        let scale = 0.6 + 0.4 * self.page.hero / 44
        return LineShape(baseline: Self.descent, textEnd: self.page.margin + self.heroEnd.last + 10,
                         columnEnd: self.page.margin + self.heroEnd.above, textHeight: self.page.hero * 0.8,
                         curve: ThreadCurve(pitch: 48 * scale, height: 88 * scale), weight: scale, standing: self.standing, progress: self.progress)
    }

    /// Text that has outgrown the page fades out under the title bar.
    private var fade: some View {
        VStack(spacing: 0) {
            // Clear first: the tails of a line that has left must not hang under the title bar.
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 30)
            Color.black
        }
    }
}

/// Large text that reports where its last line ends, so the voice can start there.
struct HeroText: View {
    let text: String
    let size: CGFloat
    var color = Color.ink
    var ended: (HeroEnd) -> Void

    var body: some View {
        Text(self.text)
            .font(.system(size: self.size, weight: HeroMeasure.isReading(self.size) ? .regular : .medium))
            .lineSpacing(HeroMeasure.spacing(self.size))
            .foregroundStyle(self.color)
            .fixedSize(horizontal: false, vertical: true)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { area in
                    Color.clear.onChange(of: self.end(of: layouts, in: area), initial: true) { _, end in self.ended(end) }
                }
            }
    }

    private func end(of layouts: Text.LayoutKey.Value, in area: GeometryProxy) -> HeroEnd {
        guard let text = layouts.last else { return HeroEnd() }
        let ends = text.layout.map { (area[text.origin].x + $0.typographicBounds.rect.maxX).rounded() }
        return HeroEnd(last: ends.last ?? 0, above: ends.dropLast().max() ?? 0)
    }
}

enum HeroMeasure {
    /// Large type sits tight like a headline. Small type is there to be read, so it gets a lighter weight and more air.
    static func spacing(_ size: CGFloat) -> CGFloat { size * (size < 30 ? 0.22 : 0.03) }
    static func isReading(_ size: CGFloat) -> Bool { size < 24 }

    /// The largest type size that shows the whole text, or nil when it has to scroll.
    static func size(for text: String, page: PageMetrics, height: CGFloat, scale: CGFloat) -> CGFloat? {
        [1, 0.82, 0.66, 0.54, 0.44].map { max(18, (page.hero * $0).rounded()) * scale }
            .first { self.fits(text, size: $0, width: page.column, height: height) }
    }

    private static func fits(_ text: String, size: CGFloat, width: CGFloat, height: CGFloat) -> Bool {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = self.spacing(size)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: self.isReading(size) ? .regular : .medium), .paragraphStyle: style]
        // A long compound word must not break in the middle just to be shown larger.
        let words: [Substring] = text.split(whereSeparator: \.isWhitespace)
        let longest = String(words.max { $0.count < $1.count } ?? "")
        guard (longest as NSString).size(withAttributes: attributes).width <= width else { return false }
        return (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height <= height
    }
}

/// "Hold [key] and talk", with a real key standing on the line.
struct KeySentence: View {
    let model: AppModel
    var ending: String
    let size: CGFloat
    var ended: (HeroEnd) -> Void

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: self.size * 0.32) {
            Text(self.model.preferences.activation == .toggle ? "Press" : "Hold")
            Keycaps(shortcut: self.model.preferences.shortcut, size: .large, pressed: self.model.phase == .listening)
                .alignmentGuide(.lastTextBaseline) { $0[.bottom] }
            Text(self.ending)
        }
        .font(.system(size: self.size, weight: .medium))
        .foregroundStyle(.ink)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { self.ended(HeroEnd(last: $0)) }
        .accessibilityElement(children: .combine)
    }
}
