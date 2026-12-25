import Foundation
import MagnetarUI

struct TorrentLabel: Codable, Equatable, Identifiable {
    var name: String, folder = ""
    var id: String { name }
}

/// What Magnetar knows about each torrent besides what the engine saves.
struct TorrentNotes: Codable, Equatable {
    var label = "", ratioLimit: Double?
    /// Where it goes once complete, when it downloads somewhere else.
    var destination: String?
}

struct LibraryData: Codable, Equatable {
    var labels: [TorrentLabel] = [], notes: [String: TorrentNotes] = [:], order: [String] = []
    var feeds: [Feed] = []
    /// Files of the watched folder already taken, so that removing a torrent does not bring it back.
    var watched: Set<String> = []
    /// Bytes of every session before this one.
    var downloaded: Int64 = 0, uploaded: Int64 = 0
}

/// Magnetar's folder in Application Support: one resume file per torrent, and the rest in a JSON.
final class Library {
    let folder: URL
    private var torrents: URL { folder.appendingPathComponent("torrents") }
    private var index: URL { folder.appendingPathComponent("library.json") }
    private var session: URL { folder.appendingPathComponent("session.dat") }
    var blocklist: URL { folder.appendingPathComponent("blocklist.txt") }
    private let queue = DispatchQueue(label: "magnetar.library", qos: .utility)

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: torrents, withIntermediateDirectories: true)
    }

    static var standard: Library {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Magnetar")
        return Library(folder: folder)
    }

    func load() -> LibraryData {
        guard let data = try? Data(contentsOf: index) else { return LibraryData() }
        do { return try JSONDecoder().decode(LibraryData.self, from: data) } catch {
            // Never write over something that could not be read.
            try? FileManager.default.moveItem(at: index, to: folder.appendingPathComponent("library-\(Int(Date().timeIntervalSince1970)).json"))
            return LibraryData()
        }
    }

    func save(_ data: LibraryData) {
        queue.async { [index] in try? JSONEncoder().encode(data).write(to: index, options: .atomic) }
    }

    func resumeFiles(order: [String]) -> [(id: String, data: Data)] {
        let names = ((try? FileManager.default.contentsOfDirectory(at: torrents, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "resume" }
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return names.map { ($0.deletingPathExtension().lastPathComponent, $0) }
            .sorted { places[$0.0, default: .max] == places[$1.0, default: .max] ? $0.0 < $1.0 : places[$0.0, default: .max] < places[$1.0, default: .max] }
            .compactMap { id, url in (try? Data(contentsOf: url)).map { (id, $0) } }
    }

    func saveResume(_ data: Data, id: String) { queue.async { [torrents] in try? data.write(to: torrents.appendingPathComponent(id + ".resume"), options: .atomic) } }
    func removeResume(_ id: String) { queue.async { [torrents] in try? FileManager.default.removeItem(at: torrents.appendingPathComponent(id + ".resume")) } }

    var sessionState: Data? {
        get { try? Data(contentsOf: session) }
        set { if let newValue { queue.async { [session] in try? newValue.write(to: session, options: .atomic) } } }
    }

    /// Waits until everything is on disk.
    func flush() { queue.sync {} }
}
