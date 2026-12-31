// The mark in the menu bar: the thread at rest with one last swing, swinging while listening, almost flat while finishing.
import AppKit
import TalkspunModel

public enum MenuBarIcon {
    private static var cache: [[CGFloat]: NSImage] = [:]

    /// A template image, so macOS colours it. `level` is 0...1 and only matters while listening.
    public static func image(for phase: Phase, level: Float = 0) -> NSImage {
        // Six steps are all that can be seen at this size, and they keep the menu bar from redrawing 30 times a second.
        let step = CGFloat((max(0, min(1, level)) * 5).rounded()) / 5
        let (levels, description) = self.state(phase, voice: 0.4 + 0.6 * step)
        if let image = self.cache[levels] { return image }
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let curve = ThreadCurve(pitch: 20 / CGFloat(levels.count), height: 11.5, dip: 0.12, lean: 0.1)
            // One strand is all that fits, so the twist is left out.
            context.addLines(between: curve.points(from: CGPoint(x: 1, y: 4.5), levels: levels))
            context.setLineWidth(1.75)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        self.cache[levels] = image
        return image
    }

    private static func state(_ phase: Phase, voice: CGFloat) -> ([CGFloat], String) {
        switch phase {
        case .listening: ([0.55 * voice, voice, 0.7 * voice], "\(Brand.name), listening")
        case .starting: ([0.12, 0.12, 0.12], "\(Brand.name), getting ready")
        case .finishing: ([0, 0.3, 0.12], "\(Brand.name), finishing")
        case .idle, .failed: ([0, 0.45, 0.95], Brand.name)
        }
    }
}
