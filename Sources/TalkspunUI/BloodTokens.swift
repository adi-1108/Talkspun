// Generated from Vendor/BloodUI by native.py. MIT, Denish Navadiya.
import SwiftUI
enum BloodTokens {
    static let sm: (height: CGFloat, icon: CGFloat, gap: CGFloat) = (32.0, 16.0, 6.0)
    static let md: (height: CGFloat, icon: CGFloat, gap: CGFloat) = (36.0, 18.0, 7.0)
    static let lg: (height: CGFloat, icon: CGFloat, gap: CGFloat) = (40.0, 20.0, 8.0)
    static let pressed = 0.92
    static let disabled = 0.45
    static let scale = 0.98
    static let defaultRole: (bg: Ink, fg: Ink, border: CGFloat) = (.primary, .primary_foreground, 0.0)
    static let secondaryRole: (bg: Ink, fg: Ink, border: CGFloat) = (.secondary, .secondary_foreground, 0.0)
    static let ghostRole: (bg: Ink, fg: Ink, border: CGFloat) = (.clear, .foreground, 0.0)
    static let outlineRole: (bg: Ink, fg: Ink, border: CGFloat) = (.clear, .foreground, 1.0)
    enum Ink { case primary, primary_foreground, secondary, secondary_foreground, clear, foreground }
}
