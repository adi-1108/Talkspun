// The text field the user is in, read through Accessibility. Every call here talks to another app and may wait for it,
// so nothing in this file belongs on the main thread. Questions to Talkspun's own windows go there by themselves.
import AppKit
import ApplicationServices

struct FocusedField: @unchecked Sendable {
    var process: pid_t
    /// Nil without access, and in apps that do not say what is focused.
    var element: AXUIElement?
    var window: AXUIElement?

    /// macOS waits about six seconds by default. One hung app would hold up every dictation for that long.
    static func limitWaiting(to seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    /// Asks for the focused element first, because launchers such as Spotlight take text without being the front app.
    static func current() -> FocusedField? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let system = AXUIElementCreateSystemWide()
        // The short way through `system` does not say in advance that the answer comes from our own window.
        let isOurs = (system.element(kAXFocusedApplicationAttribute)?.process ?? front) == getpid()
        let focused = (isOurs ? nil : system.element(kAXFocusedUIElementAttribute))
            ?? (isOurs ? getpid() : front).flatMap {
                AXUIElementCreateApplication($0).element(kAXFocusedUIElementAttribute)
            }
        guard let process = focused?.process ?? (isOurs ? getpid() : front) else { return nil }
        let app = AXUIElementCreateApplication(process)
        return FocusedField(
            process: process, element: focused,
            window: focused?.element(kAXWindowAttribute) ?? app.element(kAXFocusedWindowAttribute)
        )
    }

    var windowTitle: String? { self.window?.string(kAXTitleAttribute) }

    /// An editor or browser can host a terminal in an otherwise ordinary window.
    var mayRunCommands: Bool {
        guard let element else { return false }
        // A browser's window and web area can both use the page title.
        let role = element.string(kAXRoleAttribute)
        if role?.localizedCaseInsensitiveContains("terminal") == true { return true }
        let fieldTitle = role != kAXWindowRole && role != "AXWebArea" && window.map { CFEqual(element, $0) } != true
        let attributes = [kAXRoleDescriptionAttribute, kAXDescriptionAttribute] + (fieldTitle ? [kAXTitleAttribute] : [])
        return attributes.contains {
            element.string($0)?.localizedCaseInsensitiveContains("terminal") == true
        }
    }

    /// Up to `limit` characters before the cursor. Empty when the app does not tell, and always for passwords.
    func textBeforeCursor(limit: Int = 200) -> String {
        guard let element = self.element, element.string(kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
              let cursor = element.range(kAXSelectedTextRangeAttribute)?.location, cursor > 0
        else { return "" }
        let start = max(0, cursor - limit)
        if let text = element.string(in: CFRange(location: start, length: cursor - start)) {
            // The first character can be the second half of an emoji.
            return String(text.drop { $0 == "\u{FFFD}" })
        }
        // Reading everything is only fine when it is short.
        guard let length = element.number(kAXNumberOfCharactersAttribute), length <= 60_000,
              let all = element.string(kAXValueAttribute) as NSString?, cursor <= all.length
        else { return "" }
        return String(all.substring(with: NSRange(location: start, length: cursor - start)).drop { $0 == "\u{FFFD}" })
    }

    /// Electron apps describe their content only after somebody asks for it. Other apps ignore this.
    func askForWebContent() {
        AXUIElementCreateApplication(self.process).set("AXManualAccessibility", to: kCFBooleanTrue)
    }

    /// Read before and after a paste. Asks whatever is focused in the app now, because web apps replace their fields.
    func reading() -> FieldReading {
        let app = AXUIElementCreateApplication(self.process)
        guard app.isAnswering else { return .hung }
        guard let element = app.element(kAXFocusedUIElementAttribute),
              let length = element.number(kAXNumberOfCharactersAttribute),
              let selection = element.range(kAXSelectedTextRangeAttribute)
        else { return .unreadable }
        return .text(length: length, cursor: selection.location, selected: selection.length)
    }

    // MARK: - Coming back

    enum Focus { case ready, elsewhere, notText }

    /// Whether a paste right now would reach this field.
    func check() -> Focus {
        guard let now = Self.current(), now.process == self.process else { return .elsewhere }
        guard let element = now.element else { return self.element == nil ? .ready : .elsewhere }
        return Self.judge(
            role: element.string(kAXRoleAttribute) ?? "", isPassword: element.string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole,
            isOurs: now.process == getpid(), isSame: self.element.map { CFEqual($0, element) }
        ) {
            guard let original = self.element else { return false }
            return original.isGone || (original.frame != nil && original.frame == element.frame)
        }
    }

    /// `isSame` is nil when the app did not say where recording started. `isRebuilt`: web apps replace their fields all the
    /// time, and then the old one is gone or the new one is in the same place. If not, the user went to another field.
    static func judge(role: String, isPassword: Bool, isOurs: Bool, isSame: Bool?, isRebuilt: () -> Bool) -> Focus {
        // What was said for another field must never end up in a password.
        if isPassword, isSame != true { return .elsewhere }
        // Recording can be started from Talkspun's own window, where a paste would go nowhere.
        if self.neverText.contains(role) || (isOurs && !["AXTextField", "AXTextArea"].contains(role)) {
            return isSame == false ? .elsewhere : .notText
        }
        return isSame != false || (self.maybeText.contains(role) && isRebuilt()) ? .ready : .elsewhere
    }

    /// Asks for the app, the window and the field to be in front. They follow a moment later, so `check` again.
    func bringBack() {
        let app = AXUIElementCreateApplication(self.process)
        app.set(kAXFrontmostAttribute, to: kCFBooleanTrue)
        if let window = self.window {
            window.perform(kAXRaiseAction)
            app.set(kAXMainWindowAttribute, to: window)
        }
        self.element?.set(kAXFocusedAttribute, to: kCFBooleanTrue)
    }

    private static let maybeText: Set<String> = [
        "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXWebArea", "AXGroup",
    ]
    // Adapted from FluidVoice (GPLv3), DeliveryTargetAssessment.swift.
    /// Only roles that are certain. Terminals, games and remote desktops report a plain window and still take a paste,
    /// spreadsheets report a cell, and some chat apps draw their text box as a button.
    private static let neverText: Set<String> = [
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenu", "AXMenuBar",
        "AXMenuBarItem", "AXStaticText", "AXImage", "AXLink", "AXDisclosureTriangle", "AXScrollBar", "AXSlider",
        "AXIncrementor", "AXTabGroup", "AXToolbar", "AXSplitter", "AXDockItem",
    ]
}

private extension AXUIElement {
    /// A question to our own app is answered by its AppKit code on the calling thread, and AppKit ends the app when that
    /// is not the main thread.
    func ask<Answer>(_ question: () -> Answer) -> Answer {
        guard !Thread.isMainThread, self.process == getpid() else { return question() }
        return DispatchQueue.main.sync(execute: question)
    }

    var isAnswering: Bool {
        var role: CFTypeRef?
        return self.ask { AXUIElementCopyAttributeValue(self, kAXRoleAttribute as CFString, &role) } != .cannotComplete
    }

    /// The app has taken this element out of its window.
    var isGone: Bool {
        var role: CFTypeRef?
        return self.ask { AXUIElementCopyAttributeValue(self, kAXRoleAttribute as CFString, &role) } == .invalidUIElement
    }

    var frame: CGRect? {
        guard let value = self.value("AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        return AXValueGetValue(value as! AXValue, .cgRect, &frame) ? frame : nil
    }

    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = self.ask { AXUIElementCopyAttributeValue(self, attribute as CFString, &value) }
        return result == .success ? value : nil
    }

    func set(_ attribute: String, to value: CFTypeRef) {
        _ = self.ask { AXUIElementSetAttributeValue(self, attribute as CFString, value) }
    }

    func perform(_ action: String) {
        _ = self.ask { AXUIElementPerformAction(self, action as CFString) }
    }

    func string(_ attribute: String) -> String? { self.value(attribute) as? String }
    func number(_ attribute: String) -> Int? { (self.value(attribute) as? NSNumber)?.intValue }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = self.value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func range(_ attribute: String) -> CFRange? {
        guard let value = self.value(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    func string(in range: CFRange) -> String? {
        var range = range
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        let name = kAXStringForRangeParameterizedAttribute as CFString
        let result = self.ask { AXUIElementCopyParameterizedAttributeValue(self, name, parameter, &value) }
        return result == .success ? value as? String : nil
    }

    var process: pid_t? {
        var process: pid_t = 0
        return AXUIElementGetPid(self, &process) == .success && process > 0 ? process : nil
    }
}
