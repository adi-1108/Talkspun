// Draws the app icon: the thread at rest on the left, set swinging by a voice on the right.
//
//   swiftc -O -parse-as-library scripts/make_icon.swift Sources/TalkspunUI/Brand.swift Sources/TalkspunUI/ThreadCurve.swift -o .build/make_icon
//   .build/make_icon packaging/AppIcon.icns docs/images/app-icon.png
//
// The second path is optional and gets the 1024 pixel picture.
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

@main
enum MakeIcon {
    static let ground = color(0x211D1B), coral = color(0xFF8A62), seam = color(0xB94A25)

    static func main() throws {
        let arguments = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard let icon = arguments.first, icon.pathExtension == "icns" else {
            print("Usage: make_icon <AppIcon.icns> [picture.png]")
            exit(2)
        }
        let set = FileManager.default.temporaryDirectory.appending(path: "\(Brand.name)-\(UUID().uuidString).iconset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: set) }
        for size in [16, 32, 128, 256, 512] {
            try self.write(self.draw(pixels: size, points: size), to: set.appending(path: "icon_\(size)x\(size).png"))
            try self.write(self.draw(pixels: size * 2, points: size), to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
        }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        tool.arguments = ["--convert", "icns", "--output", icon.path, set.path]
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        if arguments.count > 1 { try self.write(self.draw(pixels: 1024, points: 512), to: arguments[1]) }
    }

    /// Everything is measured on Apple's grid: a tile of 824 in a square of 1024.
    static func draw(pixels: Int, points: Int) -> CGImage {
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        context.addPath(RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath)
        context.clip()
        context.setFillColor(self.ground)
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))

        // Small sizes get a thicker thread without its twist, which would only look like dirt there.
        let small = points <= 32
        let curve = ThreadCurve(pitch: 500, height: small ? 176 : 164, dip: 0.7, lean: 0)
        let swings = curve.points(from: CGPoint(x: 226, y: 488), levels: [1, 1], steps: 160)
        let thread = [CGPoint(x: 60, y: 488)] + swings
        context.setLineWidth(small ? 92 : 76)
        context.setLineJoin(.round)
        context.setStrokeColor(self.coral)
        // Several times, because one pass leaves a hairline where the curve changes its direction.
        for _ in 0..<4 {
            context.addLines(between: thread)
            context.strokePath()
        }
        if !small { self.twist(thread, width: 76, in: context) }
        return context.makeImage()!
    }

    /// Where the two strands of the thread meet: one slanted seam per half turn.
    private static func twist(_ points: [CGPoint], width: CGFloat, in context: CGContext) {
        // One entry per unit of length, with the direction across the thread.
        var steps: [(point: CGPoint, across: CGPoint)] = []
        var next: CGFloat = 0
        for (from, to) in zip(points, points.dropFirst()) {
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { continue }
            let along = CGPoint(x: (to.x - from.x) / length, y: (to.y - from.y) / length)
            while next < length {
                steps.append((CGPoint(x: from.x + along.x * next, y: from.y + along.y * next), CGPoint(x: -along.y, y: along.x)))
                next += 1
            }
            next -= length
        }
        context.addLines(between: points)
        context.replacePathWithStrokedPath()
        context.clip()
        context.setLineWidth(11)
        context.setStrokeColor(self.seam)
        let reach = 118
        for start in stride(from: 10, to: steps.count - reach, by: 102) {
            context.addLines(between: (0...reach).map { step in
                let side = -cos(CGFloat(step) / CGFloat(reach) * .pi) * (width / 2 + 6)
                let (point, across) = steps[start + step]
                return CGPoint(x: point.x + across.x * side, y: point.y + across.y * side)
            })
            context.strokePath()
        }
    }

    private static func color(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
}
