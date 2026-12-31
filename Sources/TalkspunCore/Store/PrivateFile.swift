import Foundation

// Everything the user said or typed into Talkspun is stored in files that only they can read.

enum PrivateFile {
    /// Makes an empty file, and its folder when that is missing. An existing file only gets its access rights checked.
    static func create(at url: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !files.fileExists(atPath: url.path),
           !files.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Replaces the file in one step. A crash leaves either the old or the new content.
    static func write(_ data: Data, to url: URL) throws {
        let draft = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        try self.create(at: draft)
        do {
            let file = try FileHandle(forWritingTo: draft)
            try file.write(contentsOf: data)
            try file.synchronize()
            try file.close()
            guard rename(draft.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
    }

    /// Renames a damaged file, so a new one can take its place and nothing is lost. `companions` are endings such as "-wal".
    static func moveAside(_ url: URL, companions: [String] = []) throws -> URL {
        let time = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", locale: .init(identifier: "en_US_POSIX"), timeZone: .current, calendar: .init(identifier: .gregorian)))
        let name = "\(self.damagedName(of: url)) \(time) \(UUID().uuidString.prefix(4))"
        let target = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        try FileManager.default.moveItem(at: url, to: target)
        for ending in companions where FileManager.default.fileExists(atPath: url.path + ending) {
            try FileManager.default.moveItem(atPath: url.path + ending, toPath: target.path + ending)
        }
        return target
    }

    static func removeMovedAside(_ url: URL) throws {
        let folder = url.deletingLastPathComponent(), start = "\(self.damagedName(of: url)) "
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasPrefix(start) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private static func damagedName(of url: URL) -> String { "\(url.deletingPathExtension().lastPathComponent) damaged" }
}

/// One value in one readable JSON file.
struct JSONFile<Value: Codable> {
    let url: URL

    /// Nil when there is no file yet. A file that is not valid JSON is moved aside and also gives nil.
    func load() -> (value: Value?, damaged: URL?) {
        guard let data = try? Data(contentsOf: self.url) else { return (nil, nil) }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return (value, nil) }
        return (nil, try? PrivateFile.moveAside(self.url))
    }

    func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try PrivateFile.write(encoder.encode(value), to: self.url)
    }
}
