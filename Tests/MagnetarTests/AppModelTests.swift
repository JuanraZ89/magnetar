import TorrentBridge
import XCTest
@testable import Magnetar

/// The whole app but its window, against another session on this Mac. Nothing leaves 127.0.0.1.
@MainActor final class AppModelTests: XCTestCase {
    private var folder: URL!, seeder: Engine!, source: TorrentSource!, seederPort = 0
    private var models: [AppModel] = []

    private final class Listener: NSObject, EngineDelegate {
        var status: TorrentStatus?, stats: EngineStats?
        func engineDidUpdate(_ changed: [TorrentStatus], stats: EngineStats) { status = changed.first ?? status; self.stats = stats }
        func engineDidRemove(_ identifier: String) {}
        func engineDidFinish(_ identifier: String) {}
        func engineDidReceiveMetadata(_ identifier: String) {}
        func engineDidMove(_ identifier: String, error: String?) {}
        func engineDidSave(_ resumeData: Data, identifier: String) {}
        func engineDidFailListening(_ message: String) {}
    }

    private func path(_ name: String) -> URL { folder.appendingPathComponent(name) }

    private func isolate(_ settings: EngineSettings) {
        settings.port = 0
        settings.allowsLoopback = true
        settings.usesDHT = false
        settings.usesLocalDiscovery = false
        settings.usesPortMapping = false
    }

    private func wait(_ what: String, seconds: Double = 12, until condition: () -> Bool) async throws {
        let limit = Date() + seconds
        while !condition() {
            if Date() > limit { XCTFail("timed out: \(what)"); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("magnetar-app-\(UUID().uuidString)")
        for name in ["source/Pack", "downloads", "films", "halfway"] { try FileManager.default.createDirectory(at: path(name), withIntermediateDirectories: true) }
        for (name, size) in [("film.mkv", 2_000_000), ("extra.bin", 300_000)] { try Data((0..<size).map { _ in UInt8.random(in: 0...255) }).write(to: path("source/Pack/\(name)")) }
        let made = await withCheckedContinuation { (done: CheckedContinuation<Data?, Never>) in
            TorrentMaker.make(from: path("source/Pack").path, pieceSize: 32_768, trackers: [], webSeeds: [], comment: "", isPrivate: false, progress: { _ in }, completion: { data, _ in done.resume(returning: data) })
        }
        let data = try XCTUnwrap(made)
        try data.write(to: path("pack.torrent"))
        source = try TorrentSource(data: data)
        let settings = EngineSettings(), listener = Listener(), options = AddOptions()
        isolate(settings)
        seeder = Engine(settings: settings, state: nil)
        seeder.updateInterval = 0.1
        seeder.delegate = listener
        objc_setAssociatedObject(seeder!, "listener", listener, .OBJC_ASSOCIATION_RETAIN)
        options.savePath = path("source").path
        _ = await seeder.add(source, options: options)
        try await wait("seeding") { listener.status?.state == .seeding && (listener.stats?.port ?? 0) > 0 }
        seederPort = listener.stats!.port
    }

    override func tearDown() async throws {
        for model in models { await model.stop() }
        _ = await seeder?.shutdown()
        (models, seeder) = ([], nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func model(_ change: (inout Preferences) -> Void = { _ in }) -> AppModel {
        var preferences = Preferences()
        preferences.downloadFolder = path("downloads").path
        preferences.notifies = false
        preferences.keepsAwake = false
        change(&preferences)
        let model = AppModel(trial: preferences, adjust: isolate)
        model.start(library: Library(folder: path("library")))
        model.engine?.updateInterval = 0.1
        models.append(model)
        return model
    }

    private func isWhole(_ name: String, in place: String) -> Bool {
        guard let copy = try? Data(contentsOf: path("\(place)/Pack/\(name)")) else { return false }
        return copy == (try? Data(contentsOf: path("source/Pack/\(name)")))
    }

    func testFromTheDialogToTheNextLaunch() async throws {
        let first = model { $0.incompleteFolder = path("halfway").path }
        first.library.labels = [TorrentLabel(name: "Cine", folder: path("films").path)]
        first.open([path("pack.torrent")])
        let draft = try XCTUnwrap(first.drafts.first)
        XCTAssertEqual(draft.tree.files.count, 2)
        first.setLabel("Cine", of: draft)
        XCTAssertEqual(draft.folder, path("films").path, "a label brings its folder")
        draft.tree.toggle(try XCTUnwrap(draft.tree.nodes.first { $0.name == "extra.bin" }))
        first.confirm(draft)
        let id = draft.id
        XCTAssertNil(first.sheet)
        try await wait("in the list") { first.torrents[id] != nil }
        XCTAssertEqual(first.torrents[id]?.folder, path("halfway").path)
        first.engine?.connect(id, host: "127.0.0.1", port: seederPort)
        try await wait("complete and moved") { first.torrents[id]?.progress == 1 && first.torrents[id]?.folder == path("films").path }
        XCTAssertTrue(isWhole("film.mkv", in: "films"))
        XCTAssertFalse(isWhole("extra.bin", in: "films"))
        XCTAssertNil(first.library.notes[id]?.destination)
        first.filter = .label("Cine")
        XCTAssertEqual(first.rows.map(\.id), [id])

        first.open([path("pack.torrent")])
        XCTAssertTrue(first.drafts.isEmpty, "the same one is not added twice")
        await first.stop()

        let second = model()
        try await wait("back") { second.torrents[id]?.phase == .seeding }
        XCTAssertEqual(second.torrents[id]?.progress, 1)
        XCTAssertEqual(second.counts[.label("Cine")], 1)
        second.remove(Array(second.torrents.values), trashing: false)
        try await wait("gone") { second.torrents.isEmpty }
        await second.stop()
        XCTAssertTrue(isWhole("film.mkv", in: "films"), "taking it off the list leaves the files")
        XCTAssertTrue(Library(folder: path("library")).resumeFiles(order: []).isEmpty)
    }

    func testMagnetWaitsForItsFilesAndACancelledOneLeavesNothing() async throws {
        let model = model(), link = "magnet:?xt=urn:btih:\(source.identifier)&dn=Pack"
        XCTAssertEqual(model.add(text: link), 1)
        let draft = try XCTUnwrap(model.drafts.first)
        XCTAssertTrue(draft.isWaiting)
        try await Task.sleep(for: .milliseconds(300))
        model.engine?.connect(draft.id, host: "127.0.0.1", port: seederPort)
        try await wait("files") { !draft.isWaiting }
        XCTAssertEqual(draft.tree.files.count, 2)
        XCTAssertTrue(model.torrents.isEmpty, "not in the list until it is accepted")
        model.discard(draft)
        XCTAssertNil(model.sheet)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(model.torrents.isEmpty)

        XCTAssertEqual(model.add(text: link, asking: false), 1)
        try await wait("in the list") { model.torrents[draft.id] != nil }
        model.engine?.connect(draft.id, host: "127.0.0.1", port: seederPort)
        try await wait("complete") { model.torrents[draft.id]?.progress == 1 }
        XCTAssertTrue(isWhole("film.mkv", in: "downloads") && isWhole("extra.bin", in: "downloads"))
    }

    func testNothingMovesWithoutTheChosenNetwork() async throws {
        let model = model { $0.network = .interface("en99"); $0.asksBeforeAdding = false }
        XCTAssertNotNil(model.problem)
        model.open([path("pack.torrent")])
        try await wait("in the list") { !model.torrents.isEmpty }
        let id = source.identifier
        model.engine?.connect(id, host: "127.0.0.1", port: seederPort)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(model.torrents[id]?.done, 0)
        model.preferences.network = .any
        XCTAssertNil(model.problem)
        try await Task.sleep(for: .milliseconds(500))
        model.engine?.connect(id, host: "127.0.0.1", port: seederPort)
        try await wait("complete") { model.torrents[id]?.progress == 1 }
    }
}
