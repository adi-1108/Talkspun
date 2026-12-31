// Two copies would both react to the shortcut and type everything twice, so a second copy hands over to the first.
import AppKit

public enum InstanceGuard {
    private static let handedOver = Notification.Name("Talkspun.secondCopyOpened")

    /// Call first thing at launch and quit when it returns true.
    @MainActor public static func handOver() -> Bool {
        let own = NSRunningApplication.current
        guard let bundleID = own.bundleIdentifier else { return false }
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map {
            Copy(process: $0.processIdentifier, launched: $0.launchDate, isFinished: $0.isTerminated)
        }
        guard let first = self.first(of: copies, before: own.processIdentifier) else { return false }
        self.announce()
        NSRunningApplication(processIdentifier: first)?.activate()
        return true
    }

    /// `show` runs in the first copy whenever a second one was opened. Without it a menu bar app would seem dead.
    @MainActor public static func onHandOver(_ show: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: self.handedOver, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { show() }
        }
    }

    static func announce() {
        DistributedNotificationCenter.default().postNotificationName(self.handedOver, object: nil, deliverImmediately: true)
    }

    struct Copy {
        var process: pid_t
        var launched: Date?
        var isFinished = false
    }

    /// The copy that keeps running, or nil when that is our own. Both copies must come to the same answer when they are
    /// started together, or both would quit.
    static func first(of copies: [Copy], before own: pid_t) -> pid_t? {
        let oldest = copies.filter { !$0.isFinished }.min {
            ($0.launched ?? .distantPast, $0.process) < ($1.launched ?? .distantPast, $1.process)
        }
        return oldest?.process == own ? nil : oldest?.process
    }
}
