// Writes the real windows as 2x PNGs by drawing their view tree into a bitmap. No Screen Recording permission needed.
import AppKit
import SwiftUI
import TalkspunModel
import TalkspunUI

enum Renderer {
    static func run(folder: URL, only: String?, overlayOnly: Bool = false) throws {
        // Pictures show the thin scroll bar, whatever the Mac that makes them is set to.
        UserDefaults.standard.setVolatileDomain(["AppleShowScrollBars": "WhenScrolling"], forName: UserDefaults.argumentDomain)
        self.voice = Demo.Voice(seed: 23)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for scene in overlayOnly ? [] : Scene.all where only.map(scene.name.contains) ?? true {
            for appearance in [Preferences.Appearance.light, .dark] {
                try self.window(scene, appearance).write(to: folder.appending(path: "\(scene.name)-\(appearance.rawValue).png"))
            }
        }
        if overlayOnly || only.map("overlay".contains) ?? true { try self.overlays(folder) }
        if !overlayOnly, only.map("menubar".contains) ?? true { try self.menuBar(folder) }
    }

    // MARK: Windows

    private static func window(_ scene: Scene, _ appearance: Preferences.Appearance) throws -> Data {
        let model = scene.model()
        model.preferences.appearance = appearance
        let window = self.parked(RootView(model: model, welcomeStep: scene.welcomeStep), stillThread: scene.stillThread, size: scene.size,
                                 appearance: NSAppearance(named: appearance == .dark ? .darkAqua : .aqua))
        self.settle(0.35, model)
        window.setFrame(CGRect(origin: window.frame.origin, size: scene.size), display: true)
        scene.act(window)
        self.settle(0.6, model)
        defer { window.close() }
        guard let frame = window.contentView?.superview, let image = self.bitmap(of: frame), let rounded = self.rounded(image, buttons: self.windowButtons(window)),
              let data = rounded.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    /// A window with this content, far outside every screen.
    static func parked(_ root: some View, stillThread: Bool = false, size: CGSize, appearance: NSAppearance? = nil) -> NSWindow {
        let window = ParkedWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let host = NSHostingView(rootView: root.environment(\.reducesMotion, stillThread))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        return window
    }

    /// The view tree is drawn with square corners. The window server rounds the real window.
    private static func rounded(_ image: NSBitmapImageRep, buttons: [CGRect], radius: CGFloat = 20) -> NSBitmapImageRep? {
        guard let result = self.canvas(image.size) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: result)
        let area = CGRect(origin: .zero, size: image.size)
        NSBezierPath(cgPath: RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: area).cgPath).addClip()
        image.draw(in: area)
        // A window that is off the screen counts as inactive and gets grey buttons. These are the colours of the front window.
        for (button, color) in zip(buttons, [0xFF5F57, 0xFEBC2E, 0x28C840]) {
            NSColor(srgbRed: CGFloat(color >> 16) / 255, green: CGFloat(color >> 8 & 255) / 255, blue: CGFloat(color & 255) / 255, alpha: 1).setFill()
            NSBezierPath(ovalIn: button).fill()
        }
        return result
    }

    private static func windowButtons(_ window: NSWindow) -> [CGRect] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { type in
            guard let button = window.standardWindowButton(type), let frame = window.contentView?.superview else { return nil }
            let area = button.convert(button.bounds, to: frame)
            return CGRect(x: area.midX - 6.25, y: (frame.isFlipped ? frame.bounds.height - area.midY : area.midY) - 6.25, width: 12.5, height: 12.5)
        }
    }

    /// Lets the window finish its work. A listening scene keeps hearing a voice meanwhile, as the real app would.
    static func settle(_ seconds: Double, _ model: AppModel? = nil) {
        guard let model, model.phase == .listening else { return RunLoop.main.run(until: .now.addingTimeInterval(seconds)) }
        for _ in 0..<Int(seconds * 30) {
            model.levels = Array(model.levels.dropFirst()) + [self.voice.next()]
            RunLoop.main.run(until: .now.addingTimeInterval(1.0 / 30))
        }
    }

    private static var voice = Demo.Voice(seed: 23)

    private static func bitmap(of view: NSView, scale: Int = 2) -> NSBitmapImageRep? {
        guard let image = self.canvas(view.bounds.size, scale: scale) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }

    private static func canvas(_ size: CGSize, scale: Int = 2) -> NSBitmapImageRep? {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        image?.size = size
        return image
    }

    // MARK: Overlay

    static let overlayStates: [(name: String, change: (AppModel) -> Void)] = [
        ("listening", Scene.listening(Demo.draft)),
        ("listening-first-words", Scene.listening("Good morning")),
        ("listening-start", Scene.listening("", seed: 5)),
        ("starting", { $0.phase = .starting }),
        ("finishing", { $0.phase = .finishing; $0.draft = Demo.draft }),
        ("list", { $0.latest = Demo.list }),
        ("done", { $0.latest = Demo.hero }),
        ("notice", { $0.latest = Demo.hero; $0.notice = "Copied. Press ⌘V to paste" }),
        ("failed", { $0.phase = .failed("The microphone was unplugged") }),
    ]

    /// Each state in both appearances over a white and a black page, because the overlay cannot choose what is under it.
    private static func overlays(_ folder: URL) throws {
        for state in self.overlayStates {
            let sheet = VStack(spacing: 0) {
                ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                    HStack(spacing: 0) {
                        ForEach([Color.white, .black], id: \.self) { ground in
                            RecordingOverlay.content(model: Scene.model(state.change))
                                .environment(\.colorScheme, scheme)
                                .environment(\.reducesMotion, false)
                                .padding(12)
                                .background(ground)
                        }
                    }
                }
            }
            try self.view(sheet, to: folder.appending(path: "overlay-\(state.name).png"))
        }
    }

    // MARK: Menu bar

    private static func menuBar(_ folder: URL) throws {
        let states: [(Phase, Float)] = [(.idle, 0), (.starting, 0), (.listening, 0.1), (.listening, 0.5), (.listening, 1), (.finishing, 0)]
        let sheet = VStack(spacing: 0) {
            ForEach([Color.white, .black], id: \.self) { ground in
                HStack(spacing: 28) {
                    ForEach(states.indices, id: \.self) { index in
                        Image(nsImage: MenuBarIcon.image(for: states[index].0, level: states[index].1)).renderingMode(.template)
                    }
                }
                .foregroundStyle(ground == .white ? .black : .white)
                .padding(.horizontal, 28).padding(.vertical, 8)
                .background(ground)
            }
        }
        try self.view(sheet, to: folder.appending(path: "menubar-icon.png"), scale: 4)
    }

    private static func view(_ content: some View, to url: URL, scale: Int = 2) throws {
        let host = NSHostingView(rootView: content)
        let window = ParkedWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.settle(0.3)
        defer { window.close() }
        guard let data = self.bitmap(of: host, scale: scale)?.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url)
    }
}

/// Stays where it is put. macOS would otherwise move a window with a title bar back onto the screen.
private final class ParkedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: frameRect.size), display: flag)
    }
    override var canBecomeKey: Bool { true }
    // Draws the window buttons and controls as in the front window.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
