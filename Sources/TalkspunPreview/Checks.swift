// `--check`: drives the real window off the screen and prints what pictures cannot show: clicks in the title bar,
// command keys, the processor time at rest and while listening, and the cost of scrolling 5,000 transcripts.
import AppKit
import SwiftUI
import TalkspunModel
import TalkspunUI

enum Checks {
    /// `only` picks one part: clicks, rest, listening or scrolling.
    static func run(only: String? = nil) {
        func wants(_ part: String) -> Bool { only == nil || only == part }
        if wants("clicks") { self.navigation() }
        if wants("rest") {
            self.load("At rest", Scene.model())
            self.load("Welcome, thread standing", Scene.model { $0.preferences.welcomed = false })
            self.load("Settings", Scene.model { $0.page = .settings })
            self.load("At rest, large window", Scene.model(), size: Scene.large)
        }
        if wants("listening") {
            self.load("Listening", Scene.model(Scene.listening(Demo.draft)))
            self.load("Listening, large window", Scene.model(Scene.listening(Demo.draft)), size: Scene.large)
            let overlay = Scene.model(Scene.listening(Demo.draft))
            self.load("Listening, overlay alone", overlay, in: Renderer.parked(RecordingOverlay.content(model: overlay), size: CGSize(width: 544, height: 148)))
        }
        if wants("scrolling") { self.scrolling() }
    }

    private static func navigation() {
        let model = Scene.model()
        let window = Renderer.parked(RootView(model: model), size: CGSize(width: 1000, height: 680))
        defer { window.close() }
        // The middle of each word, from the left and top of the window.
        let words: [(AppModel.Page, CGFloat)] = [(.dictate, 120), (.transcripts, 203), (.vocabulary, 300), (.files, 375), (.settings, 944)]
        // From every page to every other one: what lies under the title bar differs from page to page.
        for start in AppModel.Page.allCases { for (page, x) in words where page != start {
            model.page = start
            self.wait(0.3)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: window.frame.height - 26), modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                // Queued first, because AppKit follows a press by asking for the next event.
                NSApp.postEvent(event, atStart: false)
            }
            while let event = NSApp.nextEvent(matching: .any, until: .now.addingTimeInterval(0.2), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            print("From \(start), click on \(page): \(model.page == page ? "works" : "FAILED, page is \(model.page)")")
        } }
        for (index, page) in AppModel.Page.allCases.enumerated() {
            let key = "\(index + 1)"
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: key,
                                               charactersIgnoringModifiers: key, isARepeat: false, keyCode: [18, 19, 20, 21, 23][index]) else { continue }
            _ = window.performKeyEquivalent(with: event)
            self.wait(0.15)
            print("Command \(key): \(model.page == page ? "works" : "FAILED, page is \(model.page)")")
        }
    }

    private static func load(_ name: String, _ model: AppModel, size: CGSize = CGSize(width: 1000, height: 680)) {
        self.load(name, model, in: Renderer.parked(RootView(model: model), size: size))
    }

    private static func load(_ name: String, _ model: AppModel, in window: NSWindow) {
        defer { window.close() }
        Renderer.settle(2, model)
        let seconds = 5.0, before = self.processorTime()
        Renderer.settle(seconds, model)
        print("\(name): \(((self.processorTime() - before) / seconds).formatted(.percent.precision(.fractionLength(2)))) of one core")
    }

    private static func scrolling() {
        let model = Scene.model { $0.page = .transcripts }
        model.transcripts = Demo.thousands(5_000)
        let clock = ContinuousClock()
        var window: NSWindow?
        let opening = clock.measure {
            window = Renderer.parked(RootView(model: model), size: CGSize(width: 1000, height: 680))
            window?.displayIfNeeded()
        }
        defer { window?.close() }
        print("Opening 5,000 transcripts: \(self.milliseconds(opening))")
        self.wait(0.5)
        guard let window, let scroll = self.scrollView(in: window.contentView), let page = scroll.documentView else { return print("FAILED, no scroll view") }
        var frames: [Duration] = []
        for step in 1...300 {
            frames.append(clock.measure {
                // A fast flick: 120 points a frame.
                scroll.contentView.scroll(to: CGPoint(x: 0, y: min(CGFloat(step) * 120, page.frame.height - scroll.bounds.height)))
                scroll.reflectScrolledClipView(scroll.contentView)
                RunLoop.main.run(until: .now)
                window.displayIfNeeded()
            })
        }
        frames.sort()
        print("Scrolling, 300 steps of 120 points: median \(self.milliseconds(frames[150])), 95% under \(self.milliseconds(frames[285])), slowest \(self.milliseconds(frames[299]))")
    }

    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews { if let found = self.scrollView(in: child) { return found } }
        return nil
    }

    private static func milliseconds(_ time: Duration) -> String {
        "\((time / .milliseconds(1)).formatted(.number.precision(.fractionLength(1)))) ms"
    }

    private static func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
    }

    private static func wait(_ seconds: Double) { RunLoop.main.run(until: .now.addingTimeInterval(seconds)) }
}
