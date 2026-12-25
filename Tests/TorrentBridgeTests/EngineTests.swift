import TorrentBridge
import XCTest

/// Two sessions on this Mac that talk to each other and to nobody else: no DHT, no trackers, only 127.0.0.1.
@MainActor final class EngineTests: XCTestCase {
    private final class Listener: NSObject, EngineDelegate {
        var statuses: [String: TorrentStatus] = [:], stats: EngineStats?, saved: [String: Data] = [:]
        var finished: [String] = [], metadata: [String] = [], removed: [String] = [], moved: [String] = []
        func engineDidUpdate(_ changed: [TorrentStatus], stats: EngineStats) {
            changed.forEach { statuses[$0.identifier] = $0 }
            self.stats = stats
        }
        func engineDidRemove(_ identifier: String) { removed.append(identifier); statuses[identifier] = nil }
        func engineDidFinish(_ identifier: String) { finished.append(identifier) }
        func engineDidReceiveMetadata(_ identifier: String) { metadata.append(identifier) }
        func engineDidMove(_ identifier: String, error: String?) { if error == nil { moved.append(identifier) } }
        func engineDidSave(_ resumeData: Data, identifier: String) { saved[identifier] = resumeData }
        func engineDidFailListening(_ message: String) {}
    }

    private var folder: URL!
    private var engines: [Engine] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("magnetar-\(UUID().uuidString)")
        for name in ["source/Pack/sub", "target", "moved"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
    }

    override func tearDown() async throws {
        for engine in engines { _ = await withCheckedContinuation { done in engine.shutdown { done.resume(returning: $0) } } }
        engines = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> URL { folder.appendingPathComponent(name) }

    private func engine(_ change: (EngineSettings) -> Void = { _ in }) -> (Engine, Listener) {
        let settings = EngineSettings()
        settings.port = 0
        settings.allowsLoopback = true
        settings.usesDHT = false
        settings.usesLocalDiscovery = false
        settings.usesPortMapping = false
        change(settings)
        let engine = Engine(settings: settings, state: nil), listener = Listener()
        engine.updateInterval = 0.1
        engine.delegate = listener
        engines.append(engine)
        objc_setAssociatedObject(engine, "listener", listener, .OBJC_ASSOCIATION_RETAIN)
        return (engine, listener)
    }

    private func wait(_ what: String, seconds: Double = 15, until condition: () -> Bool) async throws {
        let limit = Date() + seconds
        while !condition() {
            if Date() > limit { return XCTFail("timed out: \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func random(_ size: Int) -> Data { Data((0..<size).map { _ in UInt8.random(in: 0...255) }) }

    /// A torrent of three files, and an engine that has them all.
    private func seeder(size: Int = 3_000_000) async throws -> (source: TorrentSource, port: Int, listener: Listener, engine: Engine) {
        try random(size).write(to: path("source/Pack/video.bin"))
        try random(70_000).write(to: path("source/Pack/sub/notes.txt"))
        try random(40_000).write(to: path("source/Pack/skip.bin"))
        let made = await withCheckedContinuation { (done: CheckedContinuation<(Data?, String?), Never>) in
            TorrentMaker.make(from: path("source/Pack").path, pieceSize: 65_536, trackers: [], webSeeds: [], comment: "hola", isPrivate: false, progress: { _ in }, completion: { done.resume(returning: ($0, $1)) })
        }
        let source = try TorrentSource(data: XCTUnwrap(made.0, made.1 ?? ""))
        let (engine, listener) = engine()
        let options = AddOptions()
        options.savePath = path("source").path
        let problem = await engine.add(source, options: options)
        XCTAssertNil(problem)
        try await wait("seeding") { listener.statuses[source.identifier]?.state == .seeding && (listener.stats?.port ?? 0) > 0 }
        return (source, listener.stats!.port, listener, engine)
    }

    private func same(_ name: String, in target: String = "target") throws -> Bool {
        try Data(contentsOf: path("source/Pack/\(name)")) == Data(contentsOf: path("\(target)/Pack/\(name)"))
    }

    func testSourceDescribesTheTorrent() async throws {
        let seed = try await seeder()
        XCTAssertEqual(seed.source.name, "Pack")
        XCTAssertEqual(seed.source.comment, "hola")
        XCTAssertEqual(seed.source.size, 3_110_000)
        XCTAssertEqual(Set(seed.source.files.map(\.path)), ["Pack/video.bin", "Pack/sub/notes.txt", "Pack/skip.bin"])
        XCTAssertThrowsError(try TorrentSource(data: Data("nope".utf8)))
        XCTAssertThrowsError(try TorrentSource(magnet: "magnet:?dn=nothing"))
    }

    func testMagnetDraftListsFilesThenDownloadsOnlyWhatWasChosen() async throws {
        let seed = try await seeder(), link = await seed.engine.magnet(seed.source.identifier)
        XCTAssertTrue(link.hasPrefix("magnet:?xt=urn:btih:"))
        let (engine, listener) = engine(), id = seed.source.identifier
        let options = AddOptions()
        options.savePath = path("target").path
        options.isDraft = true
        _ = await engine.add(try TorrentSource(magnet: link), options: options)
        engine.connect(id, host: "127.0.0.1", port: seed.port)
        try await wait("metadata") { listener.metadata == [id] }
        try await Task.sleep(for: .milliseconds(500))
        let draft = await engine.files(id)
        XCTAssertEqual(draft.count, 3)
        XCTAssertEqual(draft.reduce(0) { $0 + $1.done }, 0, "a draft downloads nothing")

        let skipped = try XCTUnwrap(draft.first { $0.path.hasSuffix("skip.bin") })
        options.isDraft = false
        options.priorities = [NSNumber(value: skipped.index): 0]
        engine.confirm(id, options: options)
        try await wait("download") { listener.finished == [id] }
        XCTAssertTrue(try same("video.bin") && same("sub/notes.txt"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("target/Pack/skip.bin").path))
        let files = await engine.files(id)
        XCTAssertEqual(files.first { $0.index == skipped.index }?.priority, 0)
        let pieces = await engine.pieces(id)
        XCTAssertTrue(pieces.contains(3) && !pieces.contains(0))
    }

    func testResumeDataBringsTheTorrentBackWithoutChecking() async throws {
        let seed = try await seeder(), id = seed.source.identifier
        let (first, listener) = engine()
        let options = AddOptions()
        options.savePath = path("target").path
        _ = await first.add(seed.source, options: options)
        first.connect(id, host: "127.0.0.1", port: seed.port)
        try await wait("download") { listener.finished == [id] }
        XCTAssertTrue(try same("skip.bin"))
        first.setLimits(download: 5000, upload: 7000, [id])
        first.pause([id])
        try await wait("paused") { listener.statuses[id]?.isPaused == true }
        _ = await withCheckedContinuation { done in first.shutdown { done.resume(returning: $0) } }
        engines.removeAll { $0 === first }

        let (second, again) = engine()
        let restored = await second.restore(try XCTUnwrap(listener.saved[id]), identifier: nil, torrentFile: nil, paused: false)
        XCTAssertEqual(restored.0, id)
        XCTAssertNil(restored.1)
        try await wait("restored") { again.statuses[id]?.progress == 1 }
        let status = try XCTUnwrap(again.statuses[id])
        XCTAssertTrue(status.isPaused && !status.isAutoManaged)
        XCTAssertEqual(status.uploadLimit, 7000)
        XCTAssertEqual(status.downloadLimit, 5000)
        XCTAssertEqual(again.finished, [], "coming back complete is not news")
        let twice = await second.add(seed.source, options: options)
        XCTAssertEqual(twice, "duplicate")
    }

    func testReadsAFileWhileItDownloads() async throws {
        let seed = try await seeder(size: 6_000_000), id = seed.source.identifier
        let (engine, listener) = engine { $0.downloadLimit = 3_000_000 }
        let options = AddOptions()
        options.savePath = path("target").path
        _ = await engine.add(seed.source, options: options)
        let file = try XCTUnwrap(seed.source.files.first { $0.path.hasSuffix("video.bin") }), whole = try Data(contentsOf: path("source/Pack/video.bin"))
        engine.prepareStreaming(id, file: file.index)
        engine.connect(id, host: "127.0.0.1", port: seed.port)
        // The end first, the way players look for an index, and then the start.
        for offset in [5_900_000, 0] {
            var data = Data()
            while data.count < 90_000 {
                let part = await engine.read(id, file: file.index, offset: Int64(offset + data.count), length: 90_000 - data.count)
                data += try XCTUnwrap(part)
            }
            XCTAssertEqual(data, whole[offset..<offset + 90_000])
        }
        XCTAssertLessThan(listener.statuses[id]?.progress ?? 0, 1, "it was read before the download ended")
        let nothing = await engine.read(id, file: file.index, offset: 6_000_000, length: 10)
        XCTAssertNil(nothing)
    }

    func testMoveAndRemoveWithFiles() async throws {
        let seed = try await seeder(), id = seed.source.identifier
        let (engine, listener) = engine()
        let options = AddOptions()
        options.savePath = path("target").path
        _ = await engine.add(seed.source, options: options)
        engine.connect(id, host: "127.0.0.1", port: seed.port)
        try await wait("download") { listener.finished == [id] }
        engine.move(id, to: path("moved").path)
        try await wait("moved") { listener.moved == [id] }
        XCTAssertTrue(try same("video.bin", in: "moved"))
        engine.remove([id], deletingFiles: true)
        try await wait("removed") { listener.removed == [id] }
        try await wait("deleted") { !FileManager.default.fileExists(atPath: self.path("moved/Pack/video.bin").path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("source/Pack/video.bin").path), "the other session's files are untouched")
    }

    func testBlocklistFormats() async {
        let list = "# comment\n001.002.003.000 - 001.002.003.255 , 000 , Some: name\nBad guys: inc:10.0.0.0-10.0.0.255\n192.168.7.0/24\n8.8.8.8\nrubbish\n9.9.9.9-1.1.1.1\n"
        let (engine, _) = engine()
        let ranges = await engine.setBlocklist(Data(list.utf8))
        XCTAssertEqual(ranges, 4)
    }

    func testReadsOtherProgramsValues() {
        XCTAssertEqual(bencodedString(Data("d11:destination9:/tmp/algoe".utf8), key: "destination"), "/tmp/algo")
        XCTAssertNil(bencodedString(Data("le".utf8), key: "destination"))
    }
}
