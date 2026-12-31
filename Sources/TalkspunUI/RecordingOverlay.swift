// The strip of paper that floats over other apps while you talk. It never takes the focus or a click.
import AppKit
import SwiftUI
import TalkspunModel

public final class RecordingOverlay {
    private let model: AppModel
    private var panel: NSPanel?
    private var generation = 0

    public init(model: AppModel) {
        self.model = model
    }

    /// Appears on the screen of the active window. Does nothing when the user has hidden the overlay.
    public func show() {
        guard self.model.preferences.overlay != .hidden, let screen = Self.activeScreen() else { return }
        self.generation += 1
        let panel = self.panel ?? self.makePanel()
        self.panel = panel
        panel.appearance = self.model.preferences.appearance.native
        panel.setFrameOrigin(Self.origin(on: screen.visibleFrame, place: self.model.preferences.overlay))
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        self.fade(panel, to: 1, duration: 0.12)
    }

    public func hide() {
        guard let panel, panel.isVisible else { return }
        self.generation += 1
        let generation = self.generation
        self.fade(panel, to: 0, duration: 0.2) { [weak self] in
            // A new dictation may have started during the fade.
            guard self?.generation == generation else { return }
            panel.orderOut(nil)
        }
    }

    /// The overlay on its own, for the preview.
    public static func content(model: AppModel) -> some View { OverlayStrip(model: model) }
    /// The strip plus the room its shadow needs.
    public static let size = CGSize(width: 520, height: 124)

    private func makePanel() -> NSPanel {
        let panel = QuietPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(rootView: OverlayStrip(model: self.model))
        return panel
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, duration: Double, done: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { done?() }
        }
    }

    private static func origin(on area: CGRect, place: Preferences.OverlayPlace) -> CGPoint {
        // The shadow margin is part of the window, so the strip itself sits 24 points from the edge.
        CGPoint(x: (area.midX - self.size.width / 2).rounded(), y: place == .top ? area.maxY - self.size.height + 8 : area.minY - 8)
    }

    /// `NSScreen.main` follows our own windows. The user is looking at the front window of the front app.
    private static func activeScreen() -> NSScreen? {
        let fallback = NSScreen.main ?? NSScreen.screens.first
        guard let app = NSWorkspace.shared.frontmostApplication, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let front = windows.first(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
              }),
              let bounds = front[kCGWindowBounds as String] as? NSDictionary,
              var frame = CGRect(dictionaryRepresentation: bounds) else { return fallback }
        // Window lists count from the top of the primary screen, AppKit from the bottom.
        frame.origin.y = primary.frame.maxY - frame.maxY
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return NSScreen.screens.max { overlap($0) < overlap($1) } ?? fallback
    }
}

private final class QuietPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct OverlayStrip: View {
    let model: AppModel

    private static let width: CGFloat = 456
    private static let height: CGFloat = 60
    private static let margin: CGFloat = 20
    private static let column: CGFloat = 280
    private static let baseline: CGFloat = 23

    var body: some View {
        // The strip is one line high. Show the breaks without hiding earlier rows above the window.
        let words = self.words.replacingOccurrences(of: "\n", with: " ↵ ")
        let measured = Self.measure(words)
        let shown = min(measured, self.column)
        let shape = RoundedRectangle.soft(14)
        ZStack(alignment: .bottomLeading) {
            VoiceLine(model: self.model, shape: LineShape(
                baseline: Self.baseline, textEnd: words.isEmpty ? 0 : Self.margin + shown + 8, columnEnd: 0, textHeight: 32,
                curve: ThreadCurve(pitch: 28, height: 32), weight: 0.72))
            Text(words)
                .font(.system(size: 16, weight: .medium)).foregroundStyle(self.isWaiting ? .quiet : .ink)
                .fixedSize()
                // The newest words stay in view. Older ones leave through a soft left edge.
                .frame(width: self.column, alignment: measured > self.column ? .trailing : .leading)
                .mask(alignment: .leading) {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [measured > self.column ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 36)
                        Color.black
                    }
                }
                .alignmentGuide(.bottom) { $0[.lastTextBaseline] + Self.baseline }
                .padding(.leading, Self.margin)
            if let outcome {
                Text(outcome).font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.quiet)
                    .fixedSize()
                    .alignmentGuide(.bottom) { $0[.lastTextBaseline] + Self.baseline }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, Self.margin)
            }
        }
        .frame(width: Self.width, height: Self.height)
        .background(shape.fill(Color.raised))
        .clipShape(shape)
        // One edge for dark windows and one shadow for light ones.
        .overlay(shape.strokeBorder(Color.ink.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.26), radius: 14)
        .frame(width: RecordingOverlay.size.width, height: RecordingOverlay.size.height)
        .accessibilityElement()
        .accessibilityLabel(self.spoken)
    }

    private var spoken: String {
        if let outcome { return "\(self.words), \(outcome)" }
        if self.isMessage { return self.words }
        return self.isWaiting ? "\(Brand.name) is getting ready" : "\(Brand.name) is listening"
    }

    private var isWaiting: Bool { self.model.phase == .starting }

    private var isMessage: Bool {
        if case .failed = self.model.phase { return true }
        return !self.model.phase.isActive && self.model.notice != nil
    }

    /// A notice needs the room of the voice, which is silent by then.
    private var column: CGFloat {
        if self.isMessage { return Self.width - Self.margin * 2 }
        guard let outcome else { return Self.column }
        return Self.width - Self.margin * 2 - 24 - (outcome as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width
    }

    private var words: String {
        if case let .failed(message) = self.model.phase { return message }
        if self.model.phase == .starting { return "Getting ready" }
        if self.model.phase.isActive { return self.model.draft }
        return self.model.notice ?? self.model.latest?.text ?? ""
    }

    private var outcome: String? {
        guard !self.model.phase.isActive, !self.isMessage, let latest = self.model.latest else { return nil }
        return latest.latencyMilliseconds > 0 ? "Done in \(Phrases.seconds(latest.latencyMilliseconds / 1000))" : "Done"
    }

    private static func measure(_ text: String) -> CGFloat {
        // Only the end is visible, so long drafts are not measured in full.
        (String(text.suffix(120)) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium)]).width.rounded(.up)
    }
}
