// Installs and removes language packs. This is the only file in Talkspun that uses the network: it downloads model files
// from one pinned commit on Hugging Face and refuses anything whose SHA-256 is not in `PackCatalog`.
import CryptoKit
import Foundation
import TalkspunModel
import zlib

public final class PackStore: PackManaging, @unchecked Sendable {
    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Talkspun/Models", directoryHint: .isDirectory)
    }

    private let files: PackFolder
    private let source: URL
    private let packs: [PackCatalog.Pack]
    private let helpers: [PackCatalog.Archive]
    /// Before the second try, and twice as long before the third.
    private let retrySeconds: Double
    private let lock = NSLock()
    /// Packs that are being installed or failed to. Everything else is read from disk.
    private var states: [String: LanguagePack.State] = [:]
    /// Installs run one after the other, so two packs never fetch the same helper file at once.
    private var queue: Task<Void, Never>?

    public convenience init(folder: URL = PackStore.defaultFolder) {
        let source = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(PackCatalog.revision)/models"
        self.init(folder: folder, source: URL(string: source)!)
    }

    /// Tests use a local server and small files.
    init(folder: URL, source: URL, packs: [PackCatalog.Pack] = PackCatalog.packs,
         helpers: [PackCatalog.Archive] = PackCatalog.helpers, retrySeconds: Double = 1) {
        self.files = PackFolder(root: folder)
        self.source = source
        self.packs = packs
        self.helpers = helpers
        self.retrySeconds = retrySeconds
    }

    public func catalog() -> [LanguagePack] {
        let states = self.lock.withLock { self.states }
        let helpers = self.missingHelpers().reduce(0) { $0 + $1.bytes }
        return self.packs.map { pack in
            let isReady = self.files.hasPack(pack.id)
            return LanguagePack(id: pack.id, languages: pack.languages,
                                downloadBytes: pack.bytes + (isReady ? 0 : helpers),
                                state: states[pack.id] ?? (isReady ? .ready : .available))
        }
    }

    public func install(_ id: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let pack = self.packs.first(where: { $0.id == id }) else { throw PackError.unknown(id) }
        self.setState(.downloading(0), of: id)
        let turn = self.lock.withLock { () -> Task<Void, any Error> in
            let before = self.queue
            let task = Task {
                await before?.value
                try await self.fetch(pack) { share in
                    self.setState(.downloading(share), of: id)
                    progress(share)
                }
            }
            self.queue = Task { _ = try? await task.value }
            return task
        }
        do {
            try await withTaskCancellationHandler { try await turn.value } onCancel: { turn.cancel() }
            self.setState(nil, of: id)
        } catch {
            let isCancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            self.setState(isCancelled ? nil : .failed(error.localizedDescription), of: id)
            throw isCancelled ? CancellationError() : error
        }
    }

    /// The helper files stay: other packs need them, and they are small.
    public func remove(_ id: String) throws {
        guard self.packs.contains(where: { $0.id == id }) else { throw PackError.unknown(id) }
        if case .downloading = self.lock.withLock({ self.states[id] }) { throw PackError.busy(id) }
        self.setState(nil, of: id)
        let folder = self.files.model(id).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func setState(_ state: LanguagePack.State?, of id: String) { self.lock.withLock { self.states[id] = state } }

    // MARK: - Download and unpack

    private func missingHelpers() -> [PackCatalog.Archive] {
        self.helpers.filter { !PackFolder.hasBytes(self.files.root.appending(path: $0.name)) }
    }

    private func fetch(_ pack: PackCatalog.Pack, progress: @escaping @Sendable (Double) -> Void) async throws {
        var wanted = self.missingHelpers().map { ($0, self.files.root.appending(path: $0.name)) }
        // The pack goes last: once its model is there, everything it needs is there.
        if !PackFolder.hasBytes(self.files.model(pack.id)) { wanted.append((pack.archive, self.files.model(pack.id))) }
        let total = Double(wanted.reduce(0) { $0 + $1.0.bytes })
        var done = 0.0
        progress(0)
        // Partial downloads stay here after a failure, and the next try goes on from there.
        let partials = self.files.root.appending(path: ".downloads", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: partials, withIntermediateDirectories: true)
        for (archive, destination) in wanted {
            try Task.checkCancellation()
            let partial = partials.appending(path: archive.name + ".gz")
            let before = done
            try await self.download(archive, to: partial) { bytes in progress(min(1, (before + Double(bytes)) / total)) }
            try Self.unpack(partial, to: destination)
            try? FileManager.default.removeItem(at: partial)
            done += Double(archive.bytes)
        }
        progress(1)
    }

    /// Leaves a complete, checked archive at `file`.
    private func download(_ archive: PackCatalog.Archive, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        for attempt in 1... {
            do {
                let transfer = try PackTransfer(file: file, size: archive.bytes, progress: progress)
                try await transfer.run(self.source.appending(path: archive.name + ".gz"))
                guard try Self.sha256(of: file) == archive.sha256 else { throw PackError.damaged(archive.name) }
                return
            } catch {
                if case PackError.damaged = error { try? FileManager.default.removeItem(at: file) }
                if Task.isCancelled { throw CancellationError() }
                guard attempt < 3 else { throw error }
                try await Task.sleep(for: .seconds(self.retrySeconds * Double(attempt)))
            }
        }
    }

    private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Unpacks next to the destination and renames, so a model file is either complete or not there.
    static func unpack(_ archive: URL, to destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unfinished = folder.appending(path: ".\(destination.lastPathComponent).unfinished")
        defer { try? FileManager.default.removeItem(at: unfinished) }
        guard let input = gzopen(archive.path, "rb") else { throw PackError.damaged(archive.lastPathComponent) }
        defer { gzclose(input) }
        guard FileManager.default.createFile(atPath: unfinished.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: unfinished)
        defer { try? output.close() }
        var buffer = [UInt8](repeating: 0, count: 1 << 18)
        while true {
            let count = gzread(input, &buffer, UInt32(buffer.count))
            if count == 0 { break }
            guard count > 0 else { throw PackError.damaged(archive.lastPathComponent) }
            try output.write(contentsOf: buffer[0..<Int(count)])
        }
        try output.synchronize()
        guard rename(unfinished.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

enum PackError: LocalizedError, Equatable {
    case unknown(String), busy(String), damaged(String), server(Int)

    var errorDescription: String? {
        switch self {
        case let .unknown(id): "There is no language pack called \(id)."
        case let .busy(id): "The language pack \(id) is still downloading."
        case let .damaged(name): "The downloaded file \(name) is damaged. Please try again."
        case let .server(status): "The download server answered with error \(status). Please try again later."
        }
    }
}

/// One download, written to disk as it arrives. Goes on after the bytes that are already in the file.
private final class PackTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: URL
    private let size: Int64
    private let progress: @Sendable (Int64) -> Void
    private let output: FileHandle
    private var received: Int64
    private var failure: (any Error)?
    private var completion: CheckedContinuation<Void, any Error>?

    init(file: URL, size: Int64, progress: @escaping @Sendable (Int64) -> Void) throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        self.file = file
        self.size = size
        self.progress = progress
        self.output = try FileHandle(forWritingTo: file)
        self.received = Int64(try self.output.seekToEnd())
        super.init()
        if self.received > size { try self.restart() }
    }

    private func restart() throws {
        try self.output.truncate(atOffset: 0)
        self.received = 0
    }

    func run(_ url: URL) async throws {
        defer { try? self.output.close() }
        guard self.received < self.size else { return }
        // Nothing is sent but the file name: no cookies, no cache, no identifiers.
        let settings = URLSessionConfiguration.ephemeral
        settings.httpAdditionalHeaders = ["User-Agent": "Talkspun", "Accept-Encoding": "identity"]
        settings.timeoutIntervalForRequest = 30
        settings.waitsForConnectivity = false
        var request = URLRequest(url: url)
        if self.received > 0 { request.setValue("bytes=\(self.received)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                self.completion = $0
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            switch status {
            case 206: break
            case 200: try self.restart() // The server sends the whole file again.
            default:
                // A partial file the server cannot continue would fail every time.
                if status == 416 { try self.restart() }
                throw PackError.server(status)
            }
            return .allow
        } catch {
            self.failure = error
            return .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            guard self.received + Int64(data.count) <= self.size else { throw PackError.damaged(self.file.lastPathComponent) }
            try self.output.write(contentsOf: data)
            self.received += Int64(data.count)
            self.progress(self.received)
        } catch {
            self.failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error = self.failure ?? error {
            self.completion?.resume(throwing: error)
        } else if self.received < self.size {
            self.completion?.resume(throwing: URLError(.networkConnectionLost))
        } else {
            self.completion?.resume()
        }
        self.completion = nil
    }
}
