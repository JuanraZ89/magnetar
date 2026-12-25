import MagnetarUI
import TorrentBridge
import XCTest
@testable import Magnetar

@MainActor final class LogicTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("magnetar-logic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testPastedTextInAnyMix() {
        let hash = String(repeating: "ab12", count: 10), link = "magnet:?xt=urn:btih:\(hash)&dn=x"
        XCTAssertEqual(Pasted.parse("Mira esto: <\(link)>\n\(hash.uppercased())\nhttps://example.org/a.torrent, nada"),
                       [.magnet(link), .magnet("magnet:?xt=urn:btih:\(hash)"), .file(URL(string: "https://example.org/a.torrent")!)])
        XCTAssertEqual(Pasted.parse("hola http:// magnet:?dn=x \(hash.dropLast())"), [])
    }

    func testScheduleAcrossMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        // 2026-12-21 is a Monday.
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        var schedule = Schedule(isOn: true, from: 22 * 60, to: 7 * 60, days: [2])
        XCTAssertTrue(schedule.isActive(at: at(21, 23), calendar: calendar))
        XCTAssertTrue(schedule.isActive(at: at(22, 6, 59), calendar: calendar), "the night belongs to the day it starts on")
        XCTAssertFalse(schedule.isActive(at: at(22, 7), calendar: calendar))
        XCTAssertFalse(schedule.isActive(at: at(21, 3), calendar: calendar))
        XCTAssertFalse(schedule.isActive(at: at(22, 23), calendar: calendar))
        schedule = Schedule(isOn: true, from: 9 * 60, to: 18 * 60, days: [2])
        XCTAssertTrue(schedule.isActive(at: at(21, 9), calendar: calendar))
        XCTAssertFalse(schedule.isActive(at: at(21, 18), calendar: calendar))
        schedule.isOn = false
        XCTAssertFalse(schedule.isActive(at: at(21, 9), calendar: calendar))
    }

    func testPreferencesSurviveNewFields() throws {
        var saved = Preferences()
        saved.port = 50_123
        saved.network = .interface("en7")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        json["keepsAwake"] = nil
        json["schedule"] = nil
        let read = try XCTUnwrap(Preferences.decode(JSONSerialization.data(withJSONObject: json)))
        XCTAssertEqual(read, saved)
        XCTAssertNil(Preferences.decode(Data("[]".utf8)))
    }

    func testOnlyVPNNeverFallsBackToAnotherNetwork() {
        var preferences = Preferences()
        let home = NetworkInterface(name: "en0", address: "192.168.1.5"), vpn = NetworkInterface(name: "utun6", address: "10.8.0.2")
        XCTAssertEqual(preferences.engineSettings(interfaces: [home]).interfaceName, "")
        preferences.network = .vpn
        XCTAssertEqual(preferences.engineSettings(interfaces: [home, vpn]).interfaceName, "utun6")
        XCTAssertNil(preferences.usableInterface([home]))
        XCTAssertEqual(preferences.engineSettings(interfaces: [home]).interfaceName, "none0", "a name that does not exist, so nothing gets out")
        preferences.network = .interface("en5")
        XCTAssertNil(preferences.usableInterface([home, vpn]))
    }

    func testShareLimits() {
        var preferences = Preferences(), torrent = Torrent(id: "a", name: "a")
        torrent.phase = .seeding
        (torrent.downloaded, torrent.uploaded, torrent.seedingSeconds) = (100, 210, 7200)
        XCTAssertFalse(ShareLimit(preferences, override: nil).isReached(by: torrent))
        preferences.stopsAtRatio = true
        XCTAssertTrue(ShareLimit(preferences, override: nil).isReached(by: torrent))
        XCTAssertFalse(ShareLimit(preferences, override: 0).isReached(by: torrent), "never, for this one")
        XCTAssertFalse(ShareLimit(preferences, override: 3).isReached(by: torrent))
        preferences.stopsAtRatio = false
        preferences.stopsAfterTime = true
        preferences.hourLimit = 2
        XCTAssertTrue(ShareLimit(preferences, override: nil).isReached(by: torrent))
        torrent.phase = .downloading
        XCTAssertFalse(ShareLimit(preferences, override: nil).isReached(by: torrent))
    }

    func testFeedRules() {
        var feed = Feed(url: "x", isAutomatic: true, include: "some show 1080p, debian ÁRM64", exclude: "cam")
        XCTAssertTrue(feed.wants("Some.Show.S02E05.1080p.WEB"))
        XCTAssertTrue(feed.wants("Debian 13 arm64"))
        XCTAssertFalse(feed.wants("Some.Show.S02E05.720p"))
        XCTAssertFalse(feed.wants("Some Show 1080p CAM"))
        XCTAssertEqual(Feed.episode("Some.Show.S02E05.1080p"), Feed.episode("Some Show 2x05 720p"))
        XCTAssertNil(Feed.episode("Debian 13.2.0 arm64"))

        let entries = ["Some.Show.S02E05.1080p.A", "Some Show 2x05 1080p B", "Some.Show.S02E06.1080p", "Other"].enumerated().map { FeedEntry(id: "\($0.offset)", title: $0.element, link: "l") }
        XCTAssertEqual(feed.pick(from: entries).map(\.id), ["0", "2"], "one per episode")
        XCTAssertEqual(feed.pick(from: entries), [], "and never again")
        feed.isAutomatic = false
        XCTAssertEqual(feed.pick(from: [FeedEntry(id: "9", title: "Debian arm64", link: "l")]), [])
    }

    func testReadsFeeds() throws {
        let rss = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>Distros</title><image><title>logo</title></image>
        <item><title><![CDATA[Uno & dos]]></title><guid>g1</guid><link>https://e.org/page</link><enclosure url="https://e.org/1.torrent" length="1234" type="application/x-bittorrent"/><pubDate>Mon, 21 Dec 2026 10:00:00 +0100</pubDate></item>
        <item><title>Tres</title><link>magnet:?xt=urn:btih:aa&amp;dn=t</link></item><item><title>Sin enlace</title></item></channel></rss>
        """
        let feed = try XCTUnwrap(FeedParser.parse(Data(rss.utf8)))
        XCTAssertEqual(feed.title, "Distros")
        XCTAssertEqual(feed.entries.map(\.title), ["Uno & dos", "Tres"])
        XCTAssertEqual(feed.entries.map(\.link), ["https://e.org/1.torrent", "magnet:?xt=urn:btih:aa&dn=t"])
        XCTAssertEqual(feed.entries.map(\.id), ["g1", "magnet:?xt=urn:btih:aa&dn=t"])
        XCTAssertEqual(feed.entries[0].size, 1234)
        XCTAssertEqual(feed.entries[0].date, Date(timeIntervalSince1970: 1_797_843_600))
        let atom = "<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>A</title><entry><id>1</id><title>T</title><link href=\"https://e.org/t.torrent\"/><updated>2026-12-21T09:00:00Z</updated></entry></feed>"
        XCTAssertEqual(FeedParser.parse(Data(atom.utf8))?.entries.first?.link, "https://e.org/t.torrent")
        XCTAssertNil(FeedParser.parse(Data("<html><p>no".utf8)))
    }

    func testFileTree() {
        let tree = FileTree([FileItem(index: 0, path: "R/b10.txt", size: 10), FileItem(index: 1, path: "R/Z/one.mkv", size: 30, done: 15), FileItem(index: 2, path: "R/b2.txt", size: 5, priority: 0), FileItem(index: 3, path: "R/Z/two.srt", size: 1)])
        XCTAssertEqual(tree.visible.map(\.name), ["R", "Z", "one.mkv", "two.srt", "b2.txt", "b10.txt"])
        XCTAssertEqual(tree.nodes[0].size, 46)
        XCTAssertEqual(tree.check(tree.nodes[0]), .mixed)
        XCTAssertEqual(tree.check(tree.nodes[1]), .on)
        XCTAssertEqual(tree.wantedSize, 41)
        var changes: [Int: Int] = [:]
        tree.onChange = { changes = $0 }
        tree.toggle(tree.nodes[1])
        XCTAssertEqual(changes, [1: 0, 3: 0])
        tree.toggle(tree.nodes[0])
        XCTAssertEqual(tree.wantedCount, 4, "a mixed folder turns on first")
        tree.collapsed = [1]
        XCTAssertEqual(tree.visible.map(\.name), ["R", "Z", "b2.txt", "b10.txt"])
        tree.search = "one"
        XCTAssertEqual(tree.visible.map(\.name), ["one.mkv"])
        XCTAssertEqual(Media.main(tree.files)?.index, 1)
    }

    /// The whole folder only goes when nothing in it is somebody else's.
    func testTrashLeavesOtherFilesAlone() throws {
        func write(_ path: String) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        // Not the real Trash: tests leave nothing in it.
        var discarded: [String] = []
        func move(_ files: [String]) -> Int { Trash.move(files, in: folder.path) { discarded.append($0.lastPathComponent); try FileManager.default.removeItem(at: $0) } }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path) }
        for path in ["mine/a.txt", "mine/sub/b.txt", "shared/a.txt", "shared/own.txt", "single.iso", "other.iso"] { try write(path) }
        XCTAssertEqual(move(["mine/a.txt", "mine/sub/b.txt", "mine/never-downloaded.txt"]), 0)
        XCTAssertFalse(exists("mine"))
        XCTAssertEqual(move(["shared/a.txt"]), 0)
        XCTAssertFalse(exists("shared/a.txt"))
        XCTAssertTrue(exists("shared/own.txt"))
        XCTAssertEqual(move(["single.iso"]), 0)
        XCTAssertTrue(!exists("single.iso") && exists("other.iso"))
        XCTAssertEqual(move(["gone.iso"]), 0)
        XCTAssertEqual(discarded, ["mine", "a.txt", "single.iso"])
    }

    func testLibraryKeepsOrderAndNeverOverwritesWhatItCannotRead() throws {
        let store = Library(folder: folder)
        for id in ["a", "b", "c"] { store.saveResume(Data(id.utf8), id: id) }
        store.removeResume("b")
        store.save(LibraryData(labels: [TorrentLabel(name: "Cine")]))
        store.flush()
        XCTAssertEqual(store.resumeFiles(order: ["c", "a"]).map(\.id), ["c", "a"])
        XCTAssertEqual(store.load().labels.map(\.name), ["Cine"])
        try Data("broken".utf8).write(to: folder.appendingPathComponent("library.json"))
        XCTAssertEqual(store.load(), LibraryData())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("library-") })
    }

    func testStreamerServesRangesAsTheyArrive() async throws {
        let whole = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }), streamer = Streamer()
        defer { streamer.stop() }
        let url = try await streamer.share(.init(name: "Una película ñ.mp4", size: Int64(whole.count)) { offset, length in
            try? await Task.sleep(for: .milliseconds(5))
            return whole[Int(offset)..<min(Int(offset) + min(length, 700_000), whole.count)]
        })
        XCTAssertEqual(url.host(), "127.0.0.1")
        func get(_ range: String?) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: url)
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, response as! HTTPURLResponse)
        }
        let (all, first) = try await get(nil)
        XCTAssertEqual(all, whole)
        XCTAssertEqual(first.statusCode, 200)
        XCTAssertEqual(first.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        let (middle, second) = try await get("bytes=1000-1999999")
        XCTAssertEqual(middle, whole[1000...1_999_999])
        XCTAssertEqual(second.statusCode, 206)
        XCTAssertEqual(second.value(forHTTPHeaderField: "Content-Range"), "bytes 1000-1999999/3000000")
        let (tail, _) = try await get("bytes=-500")
        XCTAssertEqual(tail, whole.suffix(500))
        let (_, beyond) = try await get("bytes=3000000-")
        XCTAssertEqual(beyond.statusCode, 416)
        let (_, stranger) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(url.port!)/nothing/x.mp4")!)
        XCTAssertEqual((stranger as? HTTPURLResponse)?.statusCode, 404)
    }

    func testPhases() {
        func phase(_ state: EngineState, paused: Bool = false, managed: Bool = true, finished: Bool = false, down: Int = 0) -> Torrent.Phase {
            Torrent.phase(state, paused: paused, managed: managed, finished: finished, failed: false, moving: false, down: down)
        }
        XCTAssertEqual(phase(.downloading, down: 10), .downloading)
        XCTAssertEqual(phase(.downloading), .searching)
        XCTAssertEqual(phase(.downloading, paused: true), .queued)
        XCTAssertEqual(phase(.downloading, paused: true, managed: false), .paused)
        XCTAssertEqual(phase(.seeding, paused: true, managed: false, finished: true), .complete)
        XCTAssertEqual(phase(.finished, finished: true), .seeding)
    }

    func testImportsFromOtherClientsFolders() throws {
        let support = folder.appendingPathComponent("Library/Application Support"), backup = support.appendingPathComponent("qBittorrent/BT_backup"), other = support.appendingPathComponent("Transmission")
        for place in [backup, other.appendingPathComponent("Torrents"), other.appendingPathComponent("Resume")] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
        try Data("d12:qBt-category4:Cinee".utf8).write(to: backup.appendingPathComponent("aa.fastresume"))
        try Data("d4:infodee".utf8).write(to: other.appendingPathComponent("Torrents/b.torrent"))
        try Data("d11:destination9:/tmp/algoe".utf8).write(to: other.appendingPathComponent("Resume/b.resume"))
        let clients = OtherClient.find(home: folder)
        XCTAssertEqual(clients.map(\.name), ["qBittorrent", "Transmission"])
        XCTAssertEqual(clients[0].torrents[0].label, "Cine")
        guard case .torrent(_, let place) = clients[1].torrents[0].kind else { return XCTFail() }
        XCTAssertEqual(place, "/tmp/algo")
    }
}
