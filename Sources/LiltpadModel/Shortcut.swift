import Foundation

/// A global shortcut: a key with modifiers, or modifiers alone. Left and right modifiers are different keys.
public struct Shortcut: Codable, Hashable, Sendable {
    public enum Modifier: String, Codable, CaseIterable, Sendable {
        case leftControl, rightControl, leftOption, rightOption, leftShift, rightShift, leftCommand, rightCommand, function

        /// The virtual key code macOS reports for this modifier.
        public var keyCode: UInt16 {
            switch self {
            case .leftControl: 59
            case .rightControl: 62
            case .leftOption: 58
            case .rightOption: 61
            case .leftShift: 56
            case .rightShift: 60
            case .leftCommand: 55
            case .rightCommand: 54
            case .function: 63
            }
        }

        public var symbol: String {
            switch self {
            case .leftControl, .rightControl: "⌃"
            case .leftOption, .rightOption: "⌥"
            case .leftShift, .rightShift: "⇧"
            case .leftCommand, .rightCommand: "⌘"
            case .function: "fn"
            }
        }

        public var side: String? {
            switch self {
            case .leftControl, .leftOption, .leftShift, .leftCommand: "Left"
            case .rightControl, .rightOption, .rightShift, .rightCommand: "Right"
            case .function: nil
            }
        }
    }

    public enum Activation: String, Codable, CaseIterable, Sendable {
        /// A quick tap starts and stops. Holding the keys records until they are released.
        case automatic
        case hold
        case toggle
    }

    /// Nil for a modifiers-only shortcut.
    public var keyCode: UInt16?
    /// The key's label on the layout where it was recorded, for example "D" or "Space".
    public var keyLabel: String?
    public var modifiers: Set<Modifier>

    public init(keyCode: UInt16? = nil, keyLabel: String? = nil, modifiers: Set<Modifier>) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.modifiers = modifiers
    }

    /// Right Option on its own: free on every Mac keyboard, one thumb, no clash with typing.
    public static let standard = Shortcut(modifiers: [.rightOption])

    /// One label per key, in the order Apple prints them.
    public var keycaps: [String] {
        let order: [Modifier] = [.function, .leftControl, .rightControl, .leftOption, .rightOption,
                                 .leftShift, .rightShift, .leftCommand, .rightCommand]
        var caps = order.filter(self.modifiers.contains).map { modifier in
            modifier.side.map { "\($0) \(modifier.symbol)" } ?? modifier.symbol
        }
        if self.keyCode != nil { caps.append(self.keyLabel ?? "?") }
        return caps
    }

    /// A bare letter would fire while typing, so a plain key is only allowed for F-keys.
    public var isUsable: Bool {
        guard let keyCode else { return !self.modifiers.isEmpty }
        let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        return functionKeys.contains(keyCode) || !self.modifiers.subtracting([.leftShift, .rightShift]).isEmpty
    }
}
