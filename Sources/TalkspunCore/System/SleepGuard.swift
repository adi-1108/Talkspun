// Keeps the Mac awake and Talkspun at full speed while it exists. Hold one during a recording or a file import.
import Foundation

public final class SleepGuard: @unchecked Sendable {
    private let activity: NSObjectProtocol

    /// macOS shows `reason` in Activity Monitor. The display may still turn off, and closing the lid still sleeps.
    public init(_ reason: String) {
        // Also switches off App Nap, which would slow down a menu bar app without a window.
        self.activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
    }

    deinit { ProcessInfo.processInfo.endActivity(self.activity) }
}
