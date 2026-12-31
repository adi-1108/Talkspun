// Turns presses and releases of the shortcut into commands. Pure and timed from outside, so every case is testable.
import Foundation
import TalkspunModel

public struct ShortcutGesture: Sendable {
    public enum Command: Equatable, Sendable { case start, stop, cancel }

    /// Shorter than this is a tap that leaves the recording running, longer is hold to talk.
    public static let tapLimit: TimeInterval = 0.4

    public var activation: Shortcut.Activation { didSet { if oldValue != self.activation { self.press = nil } } }
    private var press: (at: TimeInterval, wasRecording: Bool)?

    public init(activation: Shortcut.Activation) {
        self.activation = activation
    }

    /// `time` is seconds of system uptime, best taken from `ShortcutMonitor.eventTime`.
    /// `recording` is true from the moment the app accepts `start` until it begins to finish. The app is asked every
    /// time because a recording can also end on its own, and a remembered copy would go stale.
    public mutating func handle(_ event: ShortcutEvent, at time: TimeInterval, recording: Bool) -> Command? {
        switch event {
        case .pressed:
            // A press while another is open means its release was lost. The new one simply replaces it.
            self.press = (time, recording)
            // Toggle waits for the release: only then is it known that ⌥ was not the start of ⌥E.
            return self.activation == .toggle || recording ? nil : .start

        case .released:
            guard let press = self.press else { return nil }
            self.press = nil
            switch self.activation {
            case .toggle:
                // Different states mean the recording started or ended by itself during the press.
                guard press.wasRecording == recording else { return nil }
                return recording ? .stop : .start
            case .hold:
                return recording ? .stop : nil
            case .automatic:
                let isStartingTap = !press.wasRecording && time - press.at < Self.tapLimit
                return recording && !isStartingTap ? .stop : nil
            }

        case .cancelled:
            self.press = nil
            return recording ? .cancel : nil
        }
    }
}
