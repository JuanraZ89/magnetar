import AppKit
import MagnetarUI
import TorrentBridge

/// One row of the list. A plain value, so the table can tell what changed and the demo can make them up.
struct Torrent: Identifiable, Equatable {
    enum Phase: Equatable { case downloading, searching, metadata, checking, queued, paused, complete, seeding, moving, failed }

    var id: String, name: String
    var phase = Phase.paused
    var folder = "", error = "", label = "", tracker = ""
    var progress = 0.0, availability = 0.0
    var size: Int64 = 0, wanted: Int64 = 0, done: Int64 = 0, downloaded: Int64 = 0, uploaded: Int64 = 0
    var down = 0, up = 0, downLimit = 0, upLimit = 0
    var peers = 0, seeds = 0, swarmPeers = 0, swarmSeeds = 0
    var queue = -1, pieces = 0, activeSeconds = 0, seedingSeconds = 0
    var added: Date?, completed: Date?
    var isFinished = false, isForced = false, isSequential = false, isSuperSeeding = false, isPrivate = false, hasMetadata = true
    /// Seconds left, from a smoothed speed. nil when there is no telling.
    var remaining: Double?

    var ratio: Double { downloaded > 0 ? Double(uploaded) / Double(downloaded) : done > 0 ? Double(uploaded) / Double(done) : 0 }
    var isActive: Bool { down > 0 || up > 0 }
    var canPause: Bool { ![.paused, .complete].contains(phase) }
    var location: URL { URL(fileURLWithPath: folder).appendingPathComponent(name) }
}

extension Torrent {
    init(_ status: TorrentStatus) {
        self.init(id: status.identifier, name: status.name.isEmpty ? status.identifier : status.name)
        phase = Self.phase(status.state, paused: status.isPaused, managed: status.isAutoManaged, finished: status.isFinished, failed: !status.errorMessage.isEmpty,
                           moving: status.isMoving, down: status.downloadRate)
        folder = status.savePath
        error = status.errorMessage
        tracker = status.currentTracker
        progress = status.progress
        availability = status.availability
        size = status.size
        wanted = status.wantedSize
        done = status.wantedDone
        downloaded = status.downloaded
        uploaded = status.uploaded
        down = status.downloadRate
        up = status.uploadRate
        downLimit = status.downloadLimit
        upLimit = status.uploadLimit
        peers = status.peers
        seeds = status.seeds
        swarmPeers = status.swarmPeers
        swarmSeeds = status.swarmSeeds
        queue = status.queuePosition
        pieces = status.pieceCount
        activeSeconds = status.activeSeconds
        seedingSeconds = status.seedingSeconds
        added = status.added
        completed = status.completed
        isFinished = status.isFinished && status.hasMetadata
        isForced = !status.isAutoManaged && !status.isPaused
        isSequential = status.isSequential
        isSuperSeeding = status.isSuperSeeding
        isPrivate = status.isPrivate
        hasMetadata = status.hasMetadata
    }

    static func phase(_ state: EngineState, paused: Bool, managed: Bool, finished: Bool, failed: Bool, moving: Bool, down: Int) -> Phase {
        if failed { return .failed }
        if moving { return .moving }
        if paused { return managed ? .queued : finished && state != .metadata ? .complete : .paused }
        switch state {
        case .checkingFiles, .checkingResume: return .checking
        case .metadata: return .metadata
        case .downloading: return down > 0 ? .downloading : .searching
        default: return .seeding
        }
    }

    var statusText: String {
        switch phase {
        case .downloading: t("Downloading")
        case .searching: peers > 0 ? t("Stalled") : t("Looking for peers")
        case .metadata: t("Reading its contents")
        case .checking: t("Checking")
        case .queued: t("Queued")
        case .paused: t("Paused")
        case .complete: t("Complete")
        case .seeding: t("Seeding")
        case .moving: t("Moving")
        case .failed: t("Error")
        }
    }

    var statusSymbol: String {
        switch phase {
        case .downloading: "arrow.down"
        case .searching, .metadata: "antenna.radiowaves.left.and.right"
        case .checking: "doc.text.magnifyingglass"
        case .queued: "clock"
        case .paused: "pause.fill"
        case .complete: "checkmark"
        case .seeding: "arrow.up"
        case .moving: "folder"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var tone: Tone {
        switch phase {
        case .downloading, .metadata: .accent
        case .seeding, .complete: .success
        case .failed: .danger
        case .checking, .moving: .warning
        case .searching, .queued, .paused: .tertiary
        }
    }
}

enum Filter: Hashable {
    case all, downloading, seeding, finished, paused, failed, unlabelled
    case label(String)

    static let main: [Filter] = [.all, .downloading, .seeding, .finished, .paused]

    var title: String {
        switch self {
        case .all: t("All torrents")
        case .downloading: t("Downloading")
        case .seeding: t("Seeding")
        case .finished: t("Completed")
        case .paused: t("Paused")
        case .failed: t("With errors")
        case .unlabelled: t("No label")
        case .label(let name): name
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .finished: "checkmark.circle"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        case .unlabelled, .label: "tag"
        }
    }

    func includes(_ torrent: Torrent) -> Bool {
        switch self {
        case .all: true
        case .downloading: !torrent.isFinished && ![.paused, .failed].contains(torrent.phase)
        case .seeding: torrent.phase == .seeding
        case .finished: torrent.isFinished
        case .paused: torrent.phase == .paused || torrent.phase == .complete
        case .failed: torrent.phase == .failed
        case .unlabelled: torrent.label.isEmpty
        case .label(let name): torrent.label == name
        }
    }
}

enum Sorting {
    static func compare(_ a: Torrent, _ b: Torrent, _ column: String) -> ComparisonResult {
        func order<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame }
        switch column {
        case "size": return order(a.size, b.size)
        case "progress": return order(a.progress, b.progress)
        case "status": return a.statusText.compare(b.statusText)
        case "down": return order(a.down, b.down)
        case "up": return order(a.up, b.up)
        case "remaining": return order(a.remaining ?? .infinity, b.remaining ?? .infinity)
        case "ratio": return order(a.ratio, b.ratio)
        case "peers": return order(a.seeds + a.peers, b.seeds + b.peers)
        case "label": return a.label.localizedStandardCompare(b.label)
        case "added": return order(a.added ?? .distantPast, b.added ?? .distantPast)
        case "queue": return order(a.queue < 0 ? .max : a.queue, b.queue < 0 ? .max : b.queue)
        default: return a.name.localizedStandardCompare(b.name)
        }
    }

    static func sorted(_ rows: [Torrent], by sort: TableSort) -> [Torrent] {
        rows.sorted {
            let result = compare($0, $1, sort.column)
            // Equal rows keep one order, so the list does not dance every second.
            if result == .orderedSame { return $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return (result == .orderedAscending) == sort.ascending
        }
    }
}

struct FileItem: Equatable {
    var index: Int, path: String, size: Int64, done: Int64 = 0, priority = 4
    init(index: Int, path: String, size: Int64, done: Int64 = 0, priority: Int = 4) {
        (self.index, self.path, self.size, self.done, self.priority) = (index, path, size, done, priority)
    }
    init(_ file: TorrentFile) { self.init(index: file.index, path: file.path, size: file.size, done: file.done, priority: file.priority) }
    var name: String { (path as NSString).lastPathComponent }
}

struct PeerItem: Identifiable, Equatable {
    var id: String, client = "", connection = "", progress = 0.0, down = 0, up = 0, downloaded: Int64 = 0, uploaded: Int64 = 0, isEncrypted = false
}
extension PeerItem {
    init(_ peer: TorrentPeer) {
        self.init(id: peer.address, client: peer.client, connection: peer.connection, progress: peer.progress, down: peer.downloadRate, up: peer.uploadRate,
                  downloaded: peer.downloaded, uploaded: peer.uploaded, isEncrypted: peer.isEncrypted)
    }
}

struct TrackerItem: Identifiable, Equatable {
    var id: String, tier = 0, message = "", seeds = -1, peers = -1, next = 0, isUpdating = false, isWorking = false, fails = 0
    var status: (text: String, symbol: String, tone: Tone) {
        if isUpdating { return (t("Asking"), "arrow.triangle.2.circlepath", .accent) }
        if isWorking { return (t("Working"), "checkmark", .success) }
        if fails > 0 { return (t("No answer"), "exclamationmark.triangle.fill", .danger) }
        return (t("Not asked yet"), "clock", .tertiary)
    }
}
extension TrackerItem {
    init(_ tracker: TorrentTracker) {
        self.init(id: tracker.url, tier: tracker.tier, message: tracker.message, seeds: tracker.seeds, peers: tracker.peers, next: tracker.nextAnnounceSeconds,
                  isUpdating: tracker.isUpdating, isWorking: tracker.isWorking, fails: tracker.fails)
    }
}

/// What can be made out of text somebody pastes: magnet links, addresses of .torrent files and bare hashes, in any mix.
enum Pasted: Equatable {
    case magnet(String), file(URL)

    static func parse(_ text: String) -> [Pasted] {
        var found: [Pasted] = []
        for word in text.components(separatedBy: .whitespacesAndNewlines) {
            let word = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()[],;"))
            let lower = word.lowercased()
            var item: Pasted?
            if lower.hasPrefix("magnet:?"), lower.contains("xt=urn:bt") {
                item = .magnet(word)
            } else if (lower.count == 40 || lower.count == 64), lower.allSatisfy(\.isHexDigit) {
                item = .magnet(lower.count == 40 ? "magnet:?xt=urn:btih:\(lower)" : "magnet:?xt=urn:btmh:1220\(lower)")
            } else if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: word), url.host() != nil {
                item = .file(url)
            }
            if let item, !found.contains(item) { found.append(item) }
        }
        return found
    }
}

/// Files a player can open while they download.
enum Media {
    static let video: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg", "ogv"]
    static let audio: Set<String> = ["mp3", "m4a", "flac", "ogg", "opus", "wav", "aac", "aiff"]
    /// What macOS plays by itself.
    static let native: Set<String> = ["mp4", "m4v", "mov", "mp3", "m4a", "aac", "wav", "aiff", "flac"]

    static func kind(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    static func isPlayable(_ path: String) -> Bool { video.contains(kind(path)) || audio.contains(kind(path)) }
    /// The film, not its trailer: the biggest one.
    static func main(_ files: [FileItem]) -> FileItem? {
        files.filter { video.contains(kind($0.path)) }.max { $0.size < $1.size } ?? files.filter { audio.contains(kind($0.path)) }.min { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func symbol(_ path: String) -> String {
        let kind = kind(path)
        if video.contains(kind) { return "film" }
        if audio.contains(kind) { return "music.note" }
        switch kind {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "tiff": return "photo"
        case "zip", "rar", "7z", "gz", "xz", "tar", "zst": return "doc.zipper"
        case "iso", "dmg", "img", "pkg": return "opticaldisc"
        case "srt", "ass", "sub", "vtt": return "captions.bubble"
        case "txt", "nfo", "md", "pdf", "epub", "doc", "docx": return "doc.text"
        default: return "doc"
        }
    }
}
