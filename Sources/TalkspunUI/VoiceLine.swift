// The live line. New sound enters at the right edge as swings of the thread, travels left, shrinks to the size of the
// writing and comes to rest as the baseline of the text. Redraws only while there is something to move.
import AppKit
import SwiftUI
import TalkspunModel

struct VoiceLine: View {
    let model: AppModel
    var shape = LineShape()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.reducesMotion) private var chosen

    var body: some View {
        let live = self.model.phase == .listening
        // Only this small view reads `levels`, so 30 updates a second never touch the text around it.
        LineHost(levels: live ? self.model.levels : [], live: live, shape: self.shape, still: self.chosen ?? self.reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Where the line runs, in points from the left and bottom of its view.
struct LineShape: Equatable {
    /// The baseline of the text. The thread lies just under it.
    var baseline: CGFloat = 24
    /// Where the last word ends. Left of it the line is at rest.
    var textEnd: CGFloat = 0
    /// Swings stay below the previous line of text until here, then reach full height.
    var columnEnd: CGFloat = 0
    var textHeight: CGFloat = 24
    var curve = ThreadCurve()
    /// 1 is the thread of the main window.
    var weight: CGFloat = 1
    /// The thread stands in still waves, which shows what it is before anyone speaks. It lies down when this ends.
    var standing = false
    /// During setup and downloads the resting line is drawn in ink up to this share of the width.
    var progress: CGFloat = 0
}

private struct LineHost: NSViewRepresentable {
    var levels: [Float]
    var live: Bool
    var shape: LineShape
    var still: Bool

    func makeNSView(context: Context) -> LineView {
        let view = LineView()
        self.updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: LineView, context: Context) {
        view.still = self.still
        view.shape = self.shape
        view.feed(self.levels, live: self.live)
    }
}

private struct ShadeState: Equatable {
    var energy: CGFloat, warmth: CGFloat, weight: CGFloat
    var appearance: NSAppearance.Name
}

final class LineView: NSView {
    /// About one swing per spoken syllable at 30 levels a second.
    private static let levelsPerSwing = 6
    private static let levelRate = 30.0

    var shape = LineShape() {
        didSet {
            guard self.shape != oldValue else { return }
            if self.shape.standing, !oldValue.standing { self.stand() }
            self.needsDisplay = true
            self.wake()
        }
    }
    var still = false

    /// Levels by absolute index, oldest first. `first` is the index of `history[0]`.
    private var history: [CGFloat] = []
    private var first = 0
    private var previous: [Float] = []
    /// The level index now at the right edge. Follows the newest level smoothly between updates.
    private var cursor = 0.0
    private var heights: [Int: CGFloat] = [:]
    /// The loudness of about the last second, for people who asked for less motion.
    private var calm: CGFloat = 0
    private var live = false
    /// How far the thread swings: 1 while the microphone is live, 0 at rest.
    private var energy: CGFloat = 0
    /// How coral the thread is. It cools after it has stopped swinging, so the eye sees it lie down first.
    private var warmth: CGFloat = 0
    private var textEnd: CGFloat?
    private var columnEnd: CGFloat?
    private var progress: CGFloat?
    private var link: CADisplayLink?
    /// Mixing colours costs more than drawing with them, and they stay the same for as long as somebody talks.
    private var mixed: (state: ShadeState, looks: [ThreadLook])?
    private var lastFrame = 0.0

    private var head: Int { self.first + self.history.count }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window == nil { return self.sleep() }
        self.wake()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        self.needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.needsDisplay = true
    }

    // MARK: Input

    func feed(_ levels: [Float], live: Bool) {
        if live, !self.live {
            // A new dictation starts with a clean line, and a view that appears mid-sentence starts complete.
            self.history = levels.map { CGFloat($0) }
            self.first = 0
            self.previous = levels
            self.cursor = Double(self.head)
            self.heights = [:]
            if levels.contains(where: { $0 > 0 }) { (self.energy, self.warmth) = (1, 1) }
            for swing in 0...(self.head / Self.levelsPerSwing) { self.heights[swing] = self.level(of: swing) }
            self.calm = self.recent
        } else if live, levels != self.previous {
            self.append(Self.new(in: levels, after: self.previous))
            self.previous = levels
        }
        if live != self.live { self.needsDisplay = true }
        self.live = live
        self.wake()
    }

    private func stand() {
        // From the right edge toward the text: a voice that gets quieter until it is a line to write on.
        let voice: [CGFloat] = [0.5, 0.9, 0.4, 0.7, 1, 0.35, 0.6, 0.25, 0.45, 0.6, 0.2, 0.3, 0.14, 0.2]
        self.first = 0
        self.history = []
        self.heights = [:]
        for swing in 0..<40 {
            let fromEdge = 39 - swing
            self.history += Array(repeating: fromEdge < voice.count ? voice[fromEdge] : 0.1, count: Self.levelsPerSwing)
            self.heights[swing] = self.level(of: swing)
        }
        self.cursor = Double(self.head)
        // On a page that opens like this nothing has to move.
        if self.window == nil || self.still { self.energy = 1 }
    }

    /// The model keeps a sliding window of levels. This finds how many of them arrived since the last update.
    static func new(in levels: [Float], after previous: [Float]) -> [Float] {
        guard levels.count == previous.count else { return levels }
        for shift in 1...4 where levels.count > shift && levels.dropLast(shift).elementsEqual(previous.dropFirst(shift)) {
            return Array(levels.suffix(shift))
        }
        return levels.suffix(1)
    }

    private func append(_ new: [Float]) {
        self.history.append(contentsOf: new.map { CGFloat($0) })
        let surplus = self.history.count - 320
        guard surplus > 0 else { return }
        self.history.removeFirst(surplus)
        self.first += surplus
        self.heights = self.heights.filter { ($0.key + 1) * Self.levelsPerSwing >= self.first }
    }

    private func level(of swing: Int) -> CGFloat {
        let start = max(self.first, swing * Self.levelsPerSwing), end = min(self.head, (swing + 1) * Self.levelsPerSwing)
        guard start < end else { return 0 }
        return Self.height(for: self.history[(start - self.first)..<(end - self.first)])
    }

    private var recent: CGFloat { Self.height(for: self.history.suffix(30)) }

    private static func height(for part: ArraySlice<CGFloat>) -> CGFloat {
        guard !part.isEmpty else { return 0 }
        // The peak alone makes every syllable look the same, the average alone hides the short ones.
        let loudness = ((part.max() ?? 0) + part.reduce(0, +) / CGFloat(part.count)) / 2
        // Quiet speech should still show, so the lower half of the range gets a little more height.
        return min(1, pow(loudness, 0.75) * 1.15)
    }

    // MARK: Clock

    private func wake() {
        if self.still, !self.live { self.energy = self.target }
        guard self.link == nil, self.window != nil, self.live || self.isMoving else { return }
        self.lastFrame = 0
        let link = self.displayLink(target: self, selector: #selector(self.frame(_:)))
        // 60 frames look as smooth as 120 for a line this calm, at half the work beside a speech model.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 40, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func sleep() {
        self.link?.invalidate()
        self.link = nil
    }

    private var target: CGFloat { self.live || self.shape.standing ? 1 : 0 }

    private var isMoving: Bool {
        self.warmth > 0 || self.energy != self.target || abs((self.textEnd ?? self.shape.textEnd) - self.shape.textEnd) > 0.5
            || abs((self.progress ?? self.shape.progress) - self.shape.progress) > 0.0005
    }

    @objc private func frame(_ link: CADisplayLink) {
        let step = self.lastFrame == 0 ? 1.0 / 60 : min(0.05, link.timestamp - self.lastFrame)
        self.lastFrame = link.timestamp
        self.advance(step)
        self.needsDisplay = true
        if !self.live, !self.isMoving { self.sleep() }
    }

    private func advance(_ step: Double) {
        func approach(_ value: CGFloat, _ target: CGFloat, _ time: Double) -> CGFloat {
            target + (value - target) * CGFloat(exp(-step / time))
        }
        self.energy = approach(self.energy, self.target, self.live ? 0.08 : self.warmth > 0 ? 0.13 : 0.55)
        self.warmth = approach(self.warmth, self.live ? 1 : 0, self.live ? 0.05 : 0.3)
        if self.live, self.warmth > 0.99 { self.warmth = 1 }
        if !self.live, self.warmth < 0.01 { self.warmth = 0 }
        if abs(self.energy - self.target) < 0.004 { self.energy = self.target }
        self.textEnd = approach(self.textEnd ?? self.shape.textEnd, self.shape.textEnd, 0.07)
        self.columnEnd = approach(self.columnEnd ?? self.shape.columnEnd, self.shape.columnEnd, 0.12)
        self.progress = self.still ? self.shape.progress
            : approach(self.progress ?? self.shape.progress, self.shape.progress, 0.18)
        guard self.live || (self.energy > 0.01 && !self.shape.standing) else { return }

        // The scroll runs on the clock and leans toward the newest level, so uneven updates never show.
        let lag = Double(self.head) - self.cursor - 1.5
        self.cursor += step * Self.levelRate * (1 + max(-1, min(1, lag * 0.2)))
        if self.live, self.cursor > Double(self.head) { self.append([0]) }
        self.calm = approach(self.calm, self.recent, 0.4)
        for swing in (self.first / Self.levelsPerSwing)...(self.head / Self.levelsPerSwing) {
            self.heights[swing] = approach(self.heights[swing] ?? 0, self.level(of: swing), 0.06)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, self.bounds.width > 0 else { return }
        let width = self.bounds.width, weight = self.shape.weight
        // A little air under the letters, so the thread carries them and does not cut them.
        let y = self.shape.baseline - 3.4 * weight
        let end = min(width, self.textEnd ?? self.shape.textEnd)
        let rest = ThreadLook(strand: 1.7 * weight, spread: 0.7 * weight, light: Palette.rule.cgColor, dark: Palette.ruleDeep.cgColor)

        guard self.warmth > 0 || self.energy > 0 else {
            Thread.draw([CGPoint(x: -4, y: y), CGPoint(x: width + 4, y: y)], in: context) { _ in rest }
            let progress = width * (self.progress ?? self.shape.progress)
            if progress > 0 {
                let drawn = ThreadLook(strand: 2.2 * weight, spread: 0.8 * weight, light: Palette.ink.cgColor, dark: Palette.quiet.cgColor)
                Thread.draw([CGPoint(x: -4, y: y), CGPoint(x: progress, y: y)], in: context) { _ in drawn }
            }
            return
        }

        // Overlaps the voice a little, so no gap shows between the two.
        Thread.draw([CGPoint(x: -4, y: y), CGPoint(x: end + 2, y: y)], in: context) { _ in rest }
        let shades = self.shades()
        Thread.draw(self.voice(from: end, to: width, y: y), in: context, start: end + 4) { x in
            shades[Int((12 * Self.ramp(x, from: end, over: 64 * weight)).rounded())]
        }
    }

    /// The thread grows, twists open and warms from resting to coral over a short way after the last word.
    private func shades() -> [ThreadLook] {
        let state = ShadeState(energy: self.energy, warmth: self.warmth, weight: self.shape.weight, appearance: self.effectiveAppearance.name)
        if let mixed = self.mixed, mixed.state == state { return mixed.looks }
        let weight = self.shape.weight
        let looks = (0...12).map { step -> ThreadLook in
            let share = CGFloat(step) / 12, live = share * self.warmth, open = share * max(self.warmth, self.energy)
            // Without a voice, a thread that stands up is a little stronger than one that lies flat.
            let quiet = 0.4 * share * self.energy * (1 - self.warmth)
            func shade(_ resting: NSColor, _ warm: NSColor) -> CGColor {
                (resting.blended(withFraction: quiet, of: Palette.quiet)?.blended(withFraction: live, of: warm) ?? warm).cgColor
            }
            return ThreadLook(strand: (1.7 + 2.3 * open) * weight, spread: (0.7 + open) * weight,
                              light: shade(Palette.rule, Palette.ember), dark: shade(Palette.ruleDeep, Palette.emberDeep))
        }
        self.mixed = (state, looks)
        return looks
    }

    private func voice(from end: CGFloat, to width: CGFloat, y: CGFloat) -> [CGPoint] {
        let curve = self.shape.curve

        /// Nothing at the last word, writing size inside the column, full height in the margin.
        func room(_ x: CGFloat) -> CGFloat {
            let small = Self.ramp(x, from: end + 6, over: 80) * min(1, self.shape.textHeight / curve.height)
            let full = Self.ramp(x, from: max(end, self.columnEnd ?? self.shape.columnEnd), over: 120)
            return (small + (1 - small) * full) * self.energy
        }

        if self.still, self.live {
            // Reduce Motion: the swings stay where they are and only their height slowly follows the voice.
            let pattern: [CGFloat] = [0.5, 0.9, 0.6, 1, 0.45, 0.8, 0.65]
            let levels = (0...Int((width - end) / curve.pitch)).map { index in
                self.calm * pattern[index % pattern.count] * room(end + (CGFloat(index) + 0.5) * curve.pitch)
            }
            return curve.points(from: CGPoint(x: end, y: y), levels: levels)
        }

        let perLevel = curve.pitch / CGFloat(Self.levelsPerSwing)
        let left = self.cursor - Double((width - end) / perLevel)
        let firstSwing = Int((left / Double(Self.levelsPerSwing)).rounded(.up))
        let lastSwing = max(firstSwing, Int(self.cursor) / Self.levelsPerSwing)
        let start = width - CGFloat(self.cursor - Double(firstSwing * Self.levelsPerSwing)) * perLevel
        let levels = (firstSwing...lastSwing).map { swing in
            (self.heights[swing] ?? 0) * room(start + (CGFloat(swing - firstSwing) + 0.5) * curve.pitch)
        }
        return [CGPoint(x: end, y: y)] + curve.points(from: CGPoint(x: start, y: y), levels: levels)
    }

    private static func ramp(_ x: CGFloat, from start: CGFloat, over length: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - start) / length))
        return t * t * (3 - 2 * t)
    }
}
