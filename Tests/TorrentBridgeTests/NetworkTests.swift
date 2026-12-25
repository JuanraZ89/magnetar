import TorrentBridge
import XCTest

/// Against the real network, only when asked: MAGNETAR_NETWORK=1 swift test --filter NetworkTests
@MainActor final class NetworkTests: XCTestCase {
    private final class Listener: NSObject, EngineDelegate {
        var status: TorrentStatus?, stats: EngineStats?, hasMetadata = false
        func engineDidUpdate(_ changed: [TorrentStatus], stats: EngineStats) { status = changed.first ?? status; self.stats = stats }
        func engineDidRemove(_ identifier: String) {}
        func engineDidFinish(_ identifier: String) {}
        func engineDidReceiveMetadata(_ identifier: String) { hasMetadata = true }
        func engineDidMove(_ identifier: String, error: String?) {}
        func engineDidSave(_ resumeData: Data, identifier: String) {}
        func engineDidFailListening(_ message: String) { print("listen:", message) }
    }

    /// Sintel, a film by the Blender Foundation under Creative Commons.
    func testMagnetFromTheInternet() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MAGNETAR_NETWORK"] == "1", "needs MAGNETAR_NETWORK=1")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("magnetar-net-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = EngineSettings()
        settings.port = 0
        settings.usesPortMapping = false
        settings.uploadLimit = 200_000
        let engine = Engine(settings: settings, state: nil), listener = Listener()
        engine.delegate = listener
        let source = try TorrentSource(magnet: "magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10&dn=Sintel&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337&tr=https%3A%2F%2Ftracker.gbitt.info%3A443%2Fannounce")
        let options = AddOptions(), start = Date()
        options.savePath = folder.path
        options.isDraft = true
        _ = await engine.add(source, options: options)
        while !listener.hasMetadata, Date() < start + 45 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(listener.hasMetadata, "no metadata in 45 s")
        print("metadata after", Date().timeIntervalSince(start), "s; nodes", listener.stats?.dhtNodes ?? 0, "peers", listener.status?.peers ?? 0)
        let files = await engine.files(source.identifier)
        let film = try XCTUnwrap(files.max { $0.size < $1.size })
        options.isDraft = false
        engine.confirm(source.identifier, options: options)
        engine.prepareStreaming(source.identifier, file: film.index)
        let asked = Date(), head = await engine.read(source.identifier, file: film.index, offset: 0, length: 64)
        print("first bytes of", film.path, "after", Date().timeIntervalSince(asked), "s")
        XCTAssertEqual(head?.dropFirst(4).prefix(4), Data("ftyp".utf8))
        try await Task.sleep(for: .seconds(8))
        for tracker in await engine.trackers(source.identifier) { print("tracker", tracker.url, tracker.isWorking, tracker.message) }
        print("down", listener.stats?.downloadRate ?? 0, "peers", listener.status?.peers ?? 0, "progress", listener.status?.progress ?? 0)
        _ = await engine.shutdown()
    }
}
