// "Open at login". macOS owns the setting, so it is always read from there and never remembered.
import ServiceManagement

public enum LoginItem {
    public enum State: Equatable, Sendable {
        case on, off
        /// The user switched it off in System Settings, and only they can switch it on again there.
        case needsApproval
    }

    public static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    /// Returns the state macOS ended up with. Opens System Settings when the user has to allow it there.
    @discardableResult
    public static func set(_ isOn: Bool) throws -> State {
        let service = SMAppService.mainApp
        if isOn, self.state == .off { try service.register() }
        if !isOn, self.state != .off { try service.unregister() }
        if isOn, self.state == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
        return self.state
    }
}
