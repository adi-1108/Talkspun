import Foundation
import TalkspunModel

/// Keeps `Preferences` in one JSON file. Missing and unknown keys are fine, see `Preferences.init(from:)`.
public final class PreferencesStore: Sendable {
    private let file: JSONFile<Preferences>

    public init(url: URL) { self.file = JSONFile(url: url) }

    /// The defaults when there is no file, or when it was damaged. A damaged file stays in the folder under another name.
    public func load() -> Preferences { self.file.load().value ?? Preferences() }

    public func save(_ preferences: Preferences) throws { try self.file.save(preferences) }
}
