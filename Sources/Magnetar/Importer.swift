import Foundation
import TorrentBridge

/// Reads what other clients have. It never changes anything of theirs.
struct OtherClient: Identifiable {
    var name: String, torrents: [Entry]
    var id: String { name }

    struct Entry {
        enum Kind { case resume(Data, torrent: Data?), torrent(Data, folder: String) }
        var kind: Kind, label = ""
    }

    static func find(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [OtherClient] {
        let support = home.appendingPathComponent("Library/Application Support")
        return [qBittorrent(support.appendingPathComponent("qBittorrent/BT_backup")), transmission(support.appendingPathComponent("Transmission"))].filter { !$0.torrents.isEmpty }
    }

    private static func files(_ folder: URL, _ kind: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == kind }.sorted { $0.path < $1.path }
    }

    /// Its resume files are libtorrent's, so they come back without checking anything again.
    private static func qBittorrent(_ folder: URL) -> OtherClient {
        OtherClient(name: "qBittorrent", torrents: files(folder, "fastresume").compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return Entry(kind: .resume(data, torrent: try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("torrent"))), label: bencodedString(data, key: "qBt-category") ?? "")
        })
    }

    private static func transmission(_ folder: URL) -> OtherClient {
        OtherClient(name: "Transmission", torrents: files(folder.appendingPathComponent("Torrents"), "torrent").compactMap { url in
            let resume = folder.appendingPathComponent("Resume").appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".resume")
            guard let data = try? Data(contentsOf: url), let state = try? Data(contentsOf: resume), let place = bencodedString(state, key: "destination") else { return nil }
            return Entry(kind: .torrent(data, folder: place))
        })
    }
}
