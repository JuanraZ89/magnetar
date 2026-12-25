import Foundation
import MagnetarUI
import TorrentBridge

/// Made-up torrents for the pictures of the design. Nothing here touches the network.
@MainActor enum DemoContent {
    static let release = Updater.Release(version: "1.0", notes: ["Films open faster while they are still downloading.", "Feeds can be sorted by hand.", "Fixes the ratio of torrents that were moved to another disk."])

    static func fill(_ model: AppModel) {
        let now = Date()
        var generator = Steady(7)
        func wave(_ base: Double, _ count: Int = 300) -> [Double] {
            var value = base
            return (0..<count).map { _ in value = max(0, value + (base - value) * 0.08 + Double.random(in: -0.07...0.07, using: &generator) * base); return value }
        }
        func samples(_ down: Double, _ up: Double) -> [SpeedSample] {
            zip(wave(down), wave(up)).enumerated().map { SpeedSample(date: now.addingTimeInterval(Double($0.offset) - 299), down: $0.element.0, up: $0.element.1) }
        }
        func make(_ place: Int, _ name: String, _ phase: Torrent.Phase, _ gigabytes: Double, _ progress: Double, down: Double = 0, up: Double = 0, ratio: Double = 0, seeds: Int = 0, peers: Int = 0, error: String = "") -> Torrent {
            var torrent = Torrent(id: String(format: "%02x", place * 37 % 251) + "4f1c9a7e02b6d85311ffb07ac2946de8813a5c", name: name)
            torrent.phase = phase
            torrent.folder = NSHomeDirectory() + "/Downloads"
            torrent.size = Int64(gigabytes * 1e9)
            torrent.wanted = torrent.size
            torrent.done = Int64(gigabytes * 1e9 * progress)
            torrent.progress = progress
            torrent.downloaded = torrent.done
            torrent.uploaded = Int64(Double(torrent.done) * ratio)
            (torrent.down, torrent.up, torrent.seeds, torrent.peers) = (Int(down * 1e6), Int(up * 1e6), seeds, seeds + peers)
            (torrent.swarmSeeds, torrent.swarmPeers, torrent.availability) = (seeds * 9, peers * 6, Double(seeds) + 0.71)
            torrent.isFinished = progress >= 1
            torrent.hasMetadata = phase != .metadata
            torrent.remaining = down > 0 ? Double(torrent.wanted - torrent.done) / (down * 1e6) : nil
            torrent.added = now.addingTimeInterval(-Double(place) * 9400 - 600)
            torrent.completed = progress >= 1 ? now.addingTimeInterval(-Double(place) * 9000) : nil
            torrent.activeSeconds = 5200 + place * 7100
            torrent.seedingSeconds = progress >= 1 ? place * 6800 : 0
            torrent.error = error
            return torrent
        }
        let list = [
            make(1, "ubuntu-26.04-desktop-arm64.iso", .downloading, 5.9, 0.634, down: 31.4, up: 2.1, ratio: 0.12, seeds: 48, peers: 11),
            make(2, "Blender Open Movies (4K)", .downloading, 42.7, 0.281, down: 12.8, up: 1.4, ratio: 0.31, seeds: 22, peers: 17),
            make(3, "debian-13.2.0-arm64-DVD-1.iso", .seeding, 3.9, 1, up: 3.6, ratio: 4.18, seeds: 0, peers: 9),
            make(4, "Wikipedia · all articles · 2026-11.zim", .searching, 11.2, 0.047, seeds: 0, peers: 2),
            make(5, "OpenStreetMap planet-261214.osm.pbf", .queued, 88.6, 0),
            make(6, "LibreOffice_26.2_MacOS_aarch64.dmg", .complete, 0.34, 1, ratio: 1.02),
            make(7, "Silent film archive · 1920 to 1927", .seeding, 27.3, 1, up: 0.42, ratio: 0.87, seeds: 1, peers: 3),
            make(8, "LibriVox · Don Quixote (audiobook)", .paused, 1.8, 0.52, ratio: 0.2),
            make(9, "Fedora-Workstation-Live-44.aarch64", .checking, 2.6, 0.78),
            make(10, "FOSDEM 2026 talks", .failed, 64.1, 0.41, error: "No space left on device"),
            make(11, "archlinux-2026.12.01-x86_64.iso", .seeding, 1.3, 1, up: 0.18, ratio: 2.44, seeds: 2, peers: 4),
        ]
        model.library.labels = [TorrentLabel(name: "Systems"), TorrentLabel(name: "Films", folder: NSHomeDirectory() + "/Movies"), TorrentLabel(name: "Books and audio")]
        for (place, label) in [(0, "Systems"), (1, "Films"), (2, "Systems"), (6, "Films"), (7, "Books and audio"), (8, "Systems"), (10, "Systems")] { model.library.notes[list[place].id] = TorrentNotes(label: label) }
        model.library.downloaded = 1_840_000_000_000
        model.library.uploaded = 2_910_000_000_000
        model.show(list, history: samples(44_200_000, 7_700_000), torrentHistory: [list[0].id: samples(31_400_000, 2_100_000), list[1].id: samples(12_800_000, 1_400_000)])
        var feed = Feed(url: "https://example.org/distros.rss", title: "Linux distributions", label: "Systems", isAutomatic: true, include: "arm64, aarch64", exclude: "beta")
        feed.seen = ["a"]
        model.library.feeds = [feed, Feed(url: "https://example.org/films.rss", title: "Public domain films")]
        let titles = ["Ubuntu 26.04.1 desktop arm64", "Debian 13.2.0 arm64 DVD", "Fedora 44 Workstation aarch64", "openSUSE Leap 16.1 aarch64", "Linux Mint 23 Cinnamon", "Alpine 3.24 aarch64", "NixOS 26.11 minimal arm64"]
        model.show(titles.enumerated().map { FeedEntry(id: "\($0.offset)", title: $0.element, link: "magnet:?xt=urn:btih:\($0.offset)", date: now.addingTimeInterval(-Double($0.offset) * 86_400), size: Int64(2_100_000_000 + $0.offset * 390_000_000)) }, in: feed)
    }

    static let movie: [FileItem] = {
        let names: [(String, Double, Double, Int)] = [
            ("Big Buck Bunny/Big Buck Bunny 4K.mkv", 6.8, 1, 4), ("Big Buck Bunny/Subtitles/es.srt", 0.0001, 1, 4), ("Big Buck Bunny/Subtitles/en.srt", 0.0001, 0, 0),
            ("Sintel/Sintel 4K.mkv", 9.1, 0.62, 7), ("Sintel/Making of.mp4", 1.4, 0, 0), ("Tears of Steel/Tears of Steel 4K.mkv", 11.6, 0.08, 4),
            ("Cosmos Laundromat/Cosmos Laundromat 4K.mkv", 7.9, 0, 1), ("Read first.txt", 0.00002, 1, 4)]
        return names.enumerated().map { FileItem(index: $0.offset, path: "Blender Open Movies (4K)/" + $0.element.0, size: Int64($0.element.1 * 1e9), done: Int64($0.element.1 * $0.element.2 * 1e9), priority: $0.element.3) }
    }()

    /// What the inspector shows for whatever is selected.
    static func details(_ model: AppModel) {
        guard let torrent = model.focused else { return }
        var generator = Steady(11)
        let pieces = Data((0..<2600).map { piece -> UInt8 in
            let place = Double(piece) / 2600
            if place < torrent.progress * 0.8 { return 3 }
            if place > 0.93, torrent.name.contains("Blender") { return 1 }
            return Double.random(in: 0...1, using: &generator) < torrent.progress * 0.45 ? 3 : Double.random(in: 0...1, using: &generator) < 0.02 ? 2 : 0
        })
        let clients = ["qBittorrent 5.2.1", "Transmission 4.1", "Magnetar 1.0", "µTorrent 3.6", "libtorrent 2.1.3", "Deluge 2.2", "KTorrent 24.12", "WebTorrent"]
        let peers = (0..<14).map { place -> PeerItem in
            let speed = Double.random(in: 0...4.2, using: &generator)
            return PeerItem(id: "\(place % 3 == 0 ? "[2001:db8:\(place)::7]" : "198.51.100.\(10 + place * 13)"):\(51_000 + place * 71)", client: clients[place % clients.count], connection: place % 4 == 1 ? "µTP" : "TCP",
                            progress: place % 3 == 1 ? Double.random(in: 0.1...0.95, using: &generator) : 1, down: Int(speed * 1e6), up: place % 3 == 1 ? Int(speed * 2e5) : 0,
                            downloaded: Int64(speed * 3.1e8), uploaded: place % 3 == 1 ? Int64(speed * 4e7) : 0, isEncrypted: place % 5 != 2)
        }
        let trackers = [TrackerItem(id: "https://torrent.example.org/announce", tier: 0, seeds: 431, peers: 66, next: 1384, isWorking: true),
                        TrackerItem(id: "udp://tracker.example.net:6969/announce", tier: 1, seeds: 402, peers: 59, next: 912, isWorking: true),
                        TrackerItem(id: "http://old.example.com/announce", tier: 2, message: "Host not found", next: 3401, fails: 4)]
        model.show(files: movie, peers: peers, trackers: trackers, pieces: pieces)
    }

    static func draft() -> Draft? {
        guard let source = try? TorrentSource(magnet: "magnet:?xt=urn:btih:9a4f1c9a7e02b6d85311ffb07ac2946de8813a5c&dn=Blender+Open+Movies+(4K)") else { return nil }
        let draft = Draft(source, folder: NSHomeDirectory() + "/Movies")
        draft.tree.update(movie.map { FileItem(index: $0.index, path: $0.path, size: $0.size, priority: $0.priority == 0 ? 0 : 4) })
        draft.isSequential = true
        return draft
    }
}
