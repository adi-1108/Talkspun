// Installs language packs from a server on this Mac that behaves as badly as real ones do.
import CryptoKit
import Foundation
import TalkspunModel
import Network
import Testing
@testable import TalkspunCore

/// Serves files from memory over HTTP, on 127.0.0.1 only.
private final class PackServer: @unchecked Sendable {
    struct File {
        var data: Data
        /// Drops the connection once the client has stored this many more bytes, for the first requests only.
        var cuts: [Int] = []
        var ignoresRange = false
        var status = 200
        /// Seconds between blocks, for a download that is still running when it is cancelled.
        var delay = 0.0
    }

    private let lock = NSLock()
    private var files: [String: File] = [:]
    private var log: [(name: String, range: Int?, headers: String)] = []
    private let listener: NWListener
    private let partials: URL
    private let queue = DispatchQueue(label: "pack server", attributes: .concurrent)

    /// `partials` is where the client keeps unfinished files.
    init(partials: URL) async throws {
        self.partials = partials
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        self.listener = try NWListener(using: settings)
        self.listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                self.answer(String(decoding: data ?? Data(), as: UTF8.self), on: connection)
            }
        }
        await withCheckedContinuation { continuation in
            self.listener.stateUpdateHandler = { if case .ready = $0 { continuation.resume() } }
            self.listener.start(queue: self.queue)
        }
    }

    deinit { self.listener.cancel() }

    var url: URL { URL(string: "http://127.0.0.1:\(self.listener.port!.rawValue)")! }
    var requests: [(name: String, range: Int?, headers: String)] { self.lock.withLock { self.log } }
    func set(_ file: File, for name: String) { self.lock.withLock { self.files[name] = file } }

    private func answer(_ request: String, on connection: NWConnection) {
        let name = String(request.split(separator: " ").dropFirst().first?.dropFirst() ?? "")
        let range = request.lowercased().split(separator: "range: bytes=").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) }
        let (file, cut) = self.lock.withLock { () -> (File?, Int?) in
            self.log.append((name, range, request))
            return (self.files[name], self.files[name]?.cuts.isEmpty == false ? self.files[name]?.cuts.removeFirst() : nil)
        }
        guard let file, file.status == 200 else {
            let head = "HTTP/1.1 \(file?.status ?? 404) No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            return connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        let start = file.ignoresRange ? 0 : range ?? 0
        let body = Data(file.data.dropFirst(start))
        let head = "HTTP/1.1 \(start > 0 ? "206 Partial Content" : "200 OK")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        self.send(Data(body.prefix(cut ?? body.count)), delay: file.delay, on: connection) {
            if let cut { self.waitUntilStored(name, bytes: start + cut) }
            connection.cancel()
        }
    }

    private func send(_ rest: Data, delay: Double, on connection: NWConnection, then close: @escaping @Sendable () -> Void) {
        guard !rest.isEmpty else {
            // Closes only after everything has left, or the client loses the end of it.
            return self.queue.asyncAfter(deadline: .now() + 0.05, execute: close)
        }
        connection.send(content: rest.prefix(16384), completion: .contentProcessed { error in
            guard error == nil else { return connection.cancel() }
            self.queue.asyncAfter(deadline: .now() + delay) { self.send(Data(rest.dropFirst(16384)), delay: delay, on: connection, then: close) }
        })
    }

    /// Bytes that are still on their way are lost when a connection breaks. A busy Mac would make that a matter of luck.
    private func waitUntilStored(_ name: String, bytes: Int) {
        let path = self.partials.appending(path: name).path
        for _ in 0..<1000 {
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int ?? 0
            if size >= bytes { return }
            usleep(10_000)
        }
    }
}

private final class Shares: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ value: Double) { self.lock.withLock { self.values.append(value) } }
    var all: [Double] { self.lock.withLock { self.values } }
}

@Suite(.serialized) struct SpeechPackStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "talkspun-packs-\(UUID().uuidString)", directoryHint: .isDirectory)

    private struct Setup {
        var server: PackServer
        var store: PackStore
        var archives: [String: Data]
        var contents: [String: Data]
    }

    /// Two packs and two helpers of a few hundred kilobytes that do not compress away.
    private func setup() async throws -> Setup {
        let server = try await PackServer(partials: self.folder.appending(path: ".downloads"))
        var archives: [String: Data] = [:], contents: [String: Data] = [:]
        func archive(_ name: String, _ size: Int) throws -> PackCatalog.Archive {
            let content = Data((0..<size).map { _ in UInt8.random(in: 0...255) })
            let packed = try Self.gzip(content)
            (contents[name], archives[name]) = (content, packed)
            server.set(.init(data: packed), for: name + ".gz")
            return .init(name: name, bytes: Int64(packed.count), sha256: SHA256.hash(data: packed).map { String(format: "%02x", $0) }.joined())
        }
        let helpers = [try archive("silero_vad.onnx", 60_000), try archive("tinylid.bin", 40_000)]
        let packs = try ["en-ru-uk", "zh"].map { id in
            let file = try archive("\(id).tzf", 300_000)
            return PackCatalog.Pack(id: id, bytes: file.bytes, sha256: file.sha256)
        }
        let store = PackStore(folder: self.folder, source: server.url, packs: packs, helpers: helpers, retrySeconds: 0.05)
        return Setup(server: server, store: store, archives: archives, contents: contents)
    }

    private static func gzip(_ data: Data) throws -> Data {
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        var packed = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]) + deflated
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        for value in [~crc, UInt32(data.count)] { withUnsafeBytes(of: value.littleEndian) { packed.append(contentsOf: $0) } }
        return packed
    }

    private func installed(_ path: String) -> Data? { try? Data(contentsOf: self.folder.appending(path: path)) }
    private var leftovers: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: self.folder.appending(path: ".downloads").path)) ?? []).sorted()
    }
    private func state(_ id: String, _ store: PackStore) -> LanguagePack.State? { store.catalog().first { $0.id == id }?.state }

    @Test func installsAPackWithItsHelpersAndReportsRealProgress() async throws {
        let setup = try await self.setup()
        let sizes = setup.archives.mapValues { Int64($0.count) }
        #expect(setup.store.catalog().map(\.state) == [.available, .available])
        #expect(setup.store.catalog()[0].downloadBytes == sizes["en-ru-uk.tzf"]! + sizes["silero_vad.onnx"]! + sizes["tinylid.bin"]!)
        let shares = Shares()
        try await setup.store.install("en-ru-uk") { shares.add($0) }

        #expect(self.installed("en-ru-uk/model.tzf") == setup.contents["en-ru-uk.tzf"])
        #expect(self.installed("silero_vad.onnx") == setup.contents["silero_vad.onnx"])
        #expect(self.installed("tinylid.bin") == setup.contents["tinylid.bin"])
        #expect(self.leftovers.isEmpty)
        #expect(shares.all.first == 0 && shares.all.last == 1)
        #expect(shares.all == shares.all.sorted())
        #expect(shares.all.contains { $0 > 0.3 && $0 < 0.9 })
        #expect(self.state("en-ru-uk", setup.store) == .ready)
        // The next pack needs only itself.
        #expect(setup.store.catalog()[1].downloadBytes == sizes["zh.tzf"])
        // Nothing but the file name goes out.
        for request in setup.server.requests {
            #expect(request.headers.contains("User-Agent: Talkspun\r\n"))
            #expect(!request.headers.lowercased().contains("cookie"))
        }
    }

    @Test func goesOnWhereTheConnectionBroke() async throws {
        let setup = try await self.setup()
        setup.server.set(.init(data: setup.archives["zh.tzf"]!, cuts: [100_000, 50_000]), for: "zh.tzf.gz")
        try await setup.store.install("zh") { _ in }
        #expect(self.installed("zh/model.tzf") == setup.contents["zh.tzf"])
        let ranges = setup.server.requests.filter { $0.name == "zh.tzf.gz" }.map(\.range)
        #expect(ranges == [nil, 100_000, 150_000])
    }

    @Test func goesOnAfterItFailedAndWasStartedAgain() async throws {
        let setup = try await self.setup()
        setup.server.set(.init(data: setup.archives["zh.tzf"]!, cuts: [90_000, 0, 0]), for: "zh.tzf.gz")
        await #expect(throws: URLError.self) { try await setup.store.install("zh") { _ in } }
        guard case .failed = self.state("zh", setup.store) else { Issue.record("not shown as failed"); return }
        #expect(self.leftovers == ["zh.tzf.gz"])
        #expect(self.installed("zh/model.tzf") == nil)

        let shares = Shares()
        try await setup.store.install("zh") { shares.add($0) }
        #expect(setup.server.requests.last?.range == 90_000)
        #expect(self.installed("zh/model.tzf") == setup.contents["zh.tzf"])
        #expect(self.state("zh", setup.store) == .ready)
    }

    @Test func startsOverWhenTheServerCannotContinue() async throws {
        let setup = try await self.setup()
        setup.server.set(.init(data: setup.archives["zh.tzf"]!, cuts: [100_000], ignoresRange: true), for: "zh.tzf.gz")
        try await setup.store.install("zh") { _ in }
        #expect(self.installed("zh/model.tzf") == setup.contents["zh.tzf"])
    }

    @Test func refusesFilesThatAreNotTheExpectedOnes() async throws {
        let setup = try await self.setup()
        var wrong = setup.archives["zh.tzf"]!
        wrong[wrong.count / 2] ^= 1
        setup.server.set(.init(data: wrong), for: "zh.tzf.gz")
        await #expect(throws: PackError.damaged("zh.tzf")) { try await setup.store.install("zh") { _ in } }
        #expect(self.installed("zh/model.tzf") == nil)
        #expect(self.leftovers.isEmpty)
        #expect(setup.server.requests.filter { $0.name == "zh.tzf.gz" }.map(\.range) == [nil, nil, nil])

        // Too long: stops before it fills the disk.
        setup.server.set(.init(data: setup.archives["zh.tzf"]! + Data(count: 100_000)), for: "zh.tzf.gz")
        await #expect(throws: PackError.self) { try await setup.store.install("zh") { _ in } }
        setup.server.set(.init(data: Data(), status: 503), for: "zh.tzf.gz")
        await #expect(throws: PackError.server(503)) { try await setup.store.install("zh") { _ in } }
        #expect(self.installed("zh/model.tzf") == nil)
    }

    @Test func canBeCancelled() async throws {
        let setup = try await self.setup()
        setup.server.set(.init(data: setup.archives["zh.tzf"]!, delay: 0.1), for: "zh.tzf.gz")
        let shares = Shares()
        let task = Task { try await setup.store.install("zh") { shares.add($0) } }
        while (shares.all.last ?? 0) < 0.4 { try await Task.sleep(for: .milliseconds(5)) }
        guard case .downloading = self.state("zh", setup.store) else { Issue.record("not shown as downloading"); return }
        #expect(throws: PackError.busy("zh")) { try setup.store.remove("zh") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(self.state("zh", setup.store) == .available)
        #expect(self.installed("zh/model.tzf") == nil)
        #expect(self.leftovers == ["zh.tzf.gz"]) // Kept for the next try.
    }

    @Test func installsTwoPacksAtOnceAndSharesTheHelpers() async throws {
        let setup = try await self.setup()
        async let first: Void = setup.store.install("en-ru-uk") { _ in }
        async let second: Void = setup.store.install("zh") { _ in }
        _ = try await (first, second)
        #expect(setup.store.catalog().map(\.state) == [.ready, .ready])
        #expect(setup.server.requests.map(\.name).sorted() == ["en-ru-uk.tzf.gz", "silero_vad.onnx.gz", "tinylid.bin.gz", "zh.tzf.gz"])

        try setup.store.remove("en-ru-uk")
        #expect(setup.store.catalog().map(\.state) == [.available, .ready])
        #expect(!FileManager.default.fileExists(atPath: self.folder.appending(path: "en-ru-uk").path))
        #expect(self.installed("silero_vad.onnx") == setup.contents["silero_vad.onnx"])
        try setup.store.remove("en-ru-uk") // Twice is fine.
        #expect(throws: PackError.unknown("../zh")) { try setup.store.remove("../zh") }
        await #expect(throws: PackError.unknown("xx")) { try await setup.store.install("xx") { _ in } }
    }

    @Test func bringsBackAMissingHelper() async throws {
        let setup = try await self.setup()
        try await setup.store.install("zh") { _ in }
        try FileManager.default.removeItem(at: self.folder.appending(path: "silero_vad.onnx"))
        #expect(self.state("zh", setup.store) == .available)
        try await setup.store.install("zh") { _ in }
        #expect(self.state("zh", setup.store) == .ready)
        #expect(setup.server.requests.filter { $0.name == "zh.tzf.gz" }.count == 1)
    }

    @Test func knowsEveryPack() {
        let packs = PackCatalog.packs
        #expect(packs.count == 38)
        #expect(packs.first?.id == "en-ru-uk")
        #expect(packs.dropFirst().map(\.id) == packs.dropFirst().map(\.id).sorted())
        #expect(Set(packs.map(\.id)).count == 38)
        for file in packs.map(\.archive) + PackCatalog.helpers {
            #expect(file.sha256.count == 64 && file.sha256.allSatisfy(\.isHexDigit) && file.bytes > 500_000)
        }
        for code in packs.flatMap({ PackCatalog.languageCodes(of: $0.id) }) { #expect(PackCatalog.languageNames[code] != nil, "\(code)") }
        #expect(PackCatalog.bestPack(for: "en", among: ["en-ru-uk", "fr-de"]) == "en-ru-uk")
        #expect(PackCatalog.bestPack(for: "xx", among: ["en-ru-uk"]) == nil)
    }
}
