// What macOS lets Talkspun do, and the way to the right switch in System Settings.
import AppKit
import ApplicationServices
import AVFoundation
import TalkspunModel

public final class Permissions: PermissionChecking, @unchecked Sendable {
    /// macOS shows its own prompt once per app. After that only System Settings helps.
    static let promptedKey = "askedForTypingAccess"

    private let defaults: UserDefaults
    private let version: OperatingSystemVersion
    private let prompt: @MainActor () -> Void
    private let open: @MainActor (URL) -> Void

    public convenience init() {
        self.init(
            defaults: .standard, version: ProcessInfo.processInfo.operatingSystemVersion,
            prompt: TypingAccess.prompt, open: { NSWorkspace.shared.open($0) }
        )
    }

    /// Tests ask nothing and open nothing.
    init(
        defaults: UserDefaults, version: OperatingSystemVersion,
        prompt: @escaping @MainActor () -> Void, open: @escaping @MainActor (URL) -> Void
    ) {
        self.defaults = defaults
        self.version = version
        self.prompt = prompt
        self.open = open
    }

    public var microphone: PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .undecided
        default: .denied
        }
    }

    public var typing: PermissionState {
        if TypingAccess.isGranted { return .granted }
        return self.defaults.bool(forKey: Self.promptedKey) ? .denied : .undecided
    }

    /// Why typing does not work although Talkspun is in the list, or nil. macOS 27.3 suggests "Choose Apps", and then no
    /// global shortcut ever arrives. It does not tell that apart from other limited access, so the words fit both.
    public var typingProblem: String? { TypingAccess.isPartial ? Self.partialAccess : nil }

    static let partialAccess = """
        Talkspun may only work in some apps, so macOS holds back its shortcut. In System Settings, under Privacy & \
        Security > System & App Protection Override, change Talkspun from "Choose Apps" to "Override System Protections".
        """

    public func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    @MainActor public func requestTyping() {
        guard self.typing != .granted else { return }
        self.askForTyping()
    }

    @MainActor func askForTyping() {
        let isFirst = !self.defaults.bool(forKey: Self.promptedKey)
        if isFirst {
            self.defaults.set(true, forKey: Self.promptedKey)
            // Asked from the running app, so macOS lists exactly this copy.
            self.prompt()
        }
        // People report that macOS 27.3 sometimes shows no prompt. The button must not look dead then.
        if !isFirst || (self.version.majorVersion, self.version.minorVersion) >= (27, 3) {
            self.open(SettingsPane.typing.url)
        }
    }

    @MainActor public func openMicrophoneSettings() {
        self.open(SettingsPane.microphone.url)
    }
}

/// A list in System Settings > Privacy & Security.
public enum SettingsPane: Sendable {
    case microphone
    case typing

    /// The same links work on macOS 15, 26 and 27. On 27.3 a new list, `Privacy_AccessibilityApps`, took over the name
    /// "Accessibility". It is only for screen readers and the like, and Talkspun never appears there.
    public var url: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .typing: "Privacy_Accessibility"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    /// The English name of the list, for telling the user what to look for.
    public func name(on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        switch self {
        case .microphone: return "Microphone"
        case .typing:
            let version = (version.majorVersion, version.minorVersion)
            if version >= (27, 3) { return "System & App Protection Override" }
            return version >= (27, 0) ? "Device Control and Data Access" : "Accessibility"
        }
    }
}

/// The Accessibility permission. It covers both watching the shortcut and pasting into other apps.
enum TypingAccess {
    // kAXTrustedCheckOptionTargetBundleIdentifier and kAXTrustedCheckTargetAllApplications, spelled out because the names
    // only exist in the 27.3 SDK and Talkspun should build with older tools too.
    private static let target = "AXTrustedCheckOptionTargetBundleIdentifier" as CFString
    private static let everyApp = "*" as CFString

    /// True when Talkspun may work in every app. Since macOS 27.3 the user can allow single apps only, and then the
    /// plain `AXIsProcessTrusted` already says yes, although a global shortcut needs all of them.
    static var isGranted: Bool {
        if #available(macOS 27.3, *) { return self.check(self.everyApp) }
        return AXIsProcessTrusted()
    }

    /// True when Talkspun may paste into this app.
    static func allows(_ bundleID: String?) -> Bool {
        if #available(macOS 27.3, *), let bundleID, !self.isGranted { return self.check(bundleID as CFString) }
        return self.isGranted
    }

    /// The user allowed some apps, but not all.
    static var isPartial: Bool { AXIsProcessTrusted() && !self.isGranted }

    static func prompt() {
        var options: [CFString: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
        if #available(macOS 27.3, *) {
            options[self.target] = self.everyApp
        }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    @available(macOS 27.3, *)
    private static func check(_ app: CFString) -> Bool {
        AXIsProcessTrustedWithOptions([self.target: app] as CFDictionary)
    }
}
