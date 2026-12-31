// The one signature shape: a spun thread that a voice sets swinging and that comes to rest as a straight line.
// The window, the overlay, the menu bar icon and scripts/make_icon.swift all draw it with this file.
import CoreGraphics

/// The path the thread takes: one swing after another, each with its own height.
struct ThreadCurve: Equatable {
    /// Width of one swing along the baseline.
    var pitch: CGFloat = 48
    /// Height of a swing at full level.
    var height: CGFloat = 88
    /// How far the thread falls below the baseline between two swings, as a share of the lower one.
    var dip: CGFloat = 0.15
    /// How far a swing leans forward, as a share of its height.
    var lean: CGFloat = 0.16

    /// Points along the thread, starting with `origin`. Swings are joined at their feet, so the line is smooth everywhere.
    /// - Parameter levels: 0...1 for each swing, from left to right.
    func points(from origin: CGPoint, levels: [CGFloat], steps: Int = 28) -> [CGPoint] {
        var points = [origin]
        points.reserveCapacity(levels.count * steps + 1)
        for (index, level) in levels.enumerated() {
            let top = self.height * level
            let before = index > 0 ? self.height * levels[index - 1] : 0
            let after = index + 1 < levels.count ? self.height * levels[index + 1] : 0
            let left = -self.dip * min(before, top), right = -self.dip * min(top, after)
            let start = origin.x + CGFloat(index) * self.pitch
            for step in 1...steps {
                let along = CGFloat(step) / CGFloat(steps)
                let lift = (1 - cos(along * 2 * .pi)) / 2
                let foot = along < 0.5 ? left : right
                points.append(CGPoint(x: start + along * self.pitch + self.lean * top * lift, y: origin.y + foot + (top - foot) * lift))
            }
        }
        return points
    }
}

/// How the thread looks at one place: two strands of the given width that swing around each other.
struct ThreadLook {
    var strand: CGFloat
    /// How far each strand leaves the middle. 0 draws a plain line.
    var spread: CGFloat
    var light: CGColor
    var dark: CGColor
}

enum Thread {
    /// Length of one full turn of the strands.
    static let turn: CGFloat = 24

    /// Draws the two strands half a turn at a time, so the one in front changes at every half turn.
    /// - Parameters:
    ///   - start: length of thread that lies before the first point, so neighbouring pieces twist without a seam.
    ///   - look: asked once per half turn with its position.
    static func draw(_ points: [CGPoint], in context: CGContext, turn: CGFloat = Thread.turn, start: CGFloat = 0,
                     look: (CGFloat) -> ThreadLook) {
        guard let first = points.first else { return }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let half = turn / 2
        var length = start, previous = first
        var section = Int(((length + half / 2) / half).rounded(.down))
        var style = look(first.x)
        var above: [CGPoint] = [], below: [CGPoint] = []

        func finish() {
            guard above.count > 1 else { return }
            let front = section.isMultiple(of: 2)
            for (strand, color) in front ? [(below, style.dark), (above, style.light)] : [(above, style.light), (below, style.dark)] {
                context.addLines(between: strand)
                context.setStrokeColor(color)
                context.setLineWidth(style.strand)
                context.strokePath()
            }
        }

        for point in points.dropFirst() {
            let distance = hypot(point.x - previous.x, point.y - previous.y)
            guard distance > 0.001 else { continue }
            let direction = CGPoint(x: (point.x - previous.x) / distance, y: (point.y - previous.y) / distance)
            let pieces = max(1, Int((distance / 3).rounded(.up)))
            for piece in 1...pieces {
                let share = distance * CGFloat(piece) / CGFloat(pieces), here = length + share
                let offset = style.spread * sin(here * 2 * .pi / turn)
                let middle = CGPoint(x: previous.x + direction.x * share, y: previous.y + direction.y * share)
                let up = CGPoint(x: middle.x - direction.y * offset, y: middle.y + direction.x * offset)
                let down = CGPoint(x: middle.x + direction.y * offset, y: middle.y - direction.x * offset)
                above.append(up)
                below.append(down)
                let next = Int(((here + half / 2) / half).rounded(.down))
                if next != section {
                    finish()
                    // Each piece begins where the last one ended, so no gap opens between them.
                    above = [up]
                    below = [down]
                    section = next
                    style = look(middle.x)
                }
            }
            length += distance
            previous = point
        }
        finish()
    }
}
