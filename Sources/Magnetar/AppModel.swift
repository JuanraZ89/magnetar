import AppKit
import MagnetarUI
import Network
import SwiftUI
import TorrentBridge
@preconcurrency import UserNotifications

/// A torrent somebody is about to add, while they choose what and where.
@MainActor @Observable final class Draft: Identifiable {
    let source: TorrentSource
    let id: String
    var name: String
    var tree: FileTree
    var folder: String
    var label = ""
    var startsNow = true
    var isSequential = false
    var hasFiles = false

    init(_ source: TorrentSource, folder: String) {
        self.source = source
        self.folder = folder
        id = source.identifier
        name = source.name.isEmpty ? source.identifier : source.name
        tree = FileTree(source.files.map(FileItem.init))
    }

    /// A magnet link only has a list of files once some peer sends it.
    var isWaiting: Bool { tree.files.isEmpty }
}

@MainActor @Observable final class AppModel: NSObject, EngineDelegate {
    enum Page { case overview, torrents, feeds, settings }
    enum Tab: String, CaseIterable { case general, files, peers, trackers, speed }
    enum Sheet: Identifiable {
        case update, add, link, create, remove([Torrent]), label([Torrent]), limits([Torrent]), trackers(Torrent), feed(Feed?), renameLabel(TorrentLabel)
        var id: String {
            switch self {
            case .update: "update"
            case .add: "add"
            case .link: "link"
            case .create: "create"
            case .remove: "remove"
            case .label: "label"
            case .limits: "limits"
            case .trackers: "trackers"
            case .feed: "feed"
            case .renameLabel: "renameLabel"
            }
        }
    }

    var page = Page.overview
    var filter = Filter.all { didSet { if filter != oldValue { selection = []; refreshRows() } } }
    var search = "" { didSet { refreshRows() } }
    /// Rows with everything in two lines, or one line each and a column for every thing.
    var isCompact = UserDefaults.standard.bool(forKey: "compact") { didSet { if savesChoices { UserDefaults.standard.set(isCompact, forKey: "compact") } } }
    var sort = TableSort("added", ascending: false) { didSet { refreshRows(); if savesChoices, let data = try? JSONEncoder().encode(sort) { UserDefaults.standard.set(data, forKey: "sort") } } }
    var selection: Set<String> = [] { didSet { if selection != oldValue { focusChanged() } } }
    var sheet: Sheet?
    var toast: Toast?

    private(set) var torrents: [String: Torrent] = [:]
    private(set) var rows: [Torrent] = []
    private(set) var counts: [Filter: Int] = [:]
    private(set) var stats: EngineStats?
    private(set) var down = 0
    private(set) var up = 0
    private(set) var history: [SpeedSample] = []
    private(set) var isSuspended = false
    private(set) var interfaces: [NetworkInterface] = []
    private(set) var problem: String?
    private(set) var drafts: [Draft] = []

    var showsInspector = UserDefaults.standard.object(forKey: "inspector") as? Bool ?? true { didSet { if savesChoices { UserDefaults.standard.set(showsInspector, forKey: "inspector") }; refreshDetails() } }
    var tab = Tab.general { didSet { refreshDetails() } }
    private(set) var tree = FileTree()
    private(set) var peers: [PeerItem] = []
    private(set) var trackers: [TrackerItem] = []
    private(set) var pieces = Data()
    private(set) var torrentHistory: [SpeedSample] = []

    private(set) var entries: [UUID: [FeedEntry]] = [:]
    private(set) var feedErrors: [UUID: String] = [:]
    private(set) var isReadingFeeds = false

    var preferences: Preferences { didSet { if preferences != oldValue { preferencesChanged(from: oldValue) } } }
    var library = LibraryData() { didSet { if library != oldValue { isLibraryDirty = true; if library.labels != oldValue.labels || library.notes != oldValue.notes { refreshRows() } } } }

    @ObservationIgnored private(set) var engine: Engine?
    @ObservationIgnored private var store: Library?
    @ObservationIgnored private var isLibraryDirty = false
    @ObservationIgnored private var speeds: [String: Double] = [:]
    @ObservationIgnored private var histories: [String: [SpeedSample]] = [:]
    @ObservationIgnored private var updated: [String: Date] = [:]
    @ObservationIgnored private var restoring = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    @ObservationIgnored private var wasScheduled: Bool?
    @ObservationIgnored private var lastFeeds = Date.distantPast
    @ObservationIgnored private let streamer = Streamer()
    @ObservationIgnored private var finishedUnseen = 0
    @ObservationIgnored private var unseenFiles: [URL] = []
    @ObservationIgnored let isDemo: Bool
    /// Tests bring their own preferences, which are not saved, and settings that only make sense there.
    @ObservationIgnored private let isTrial: Bool
    var savesChoices: Bool { !isDemo && !isTrial }
    @ObservationIgnored private let adjust: (EngineSettings) -> Void

    init(demo: Bool = false, trial: Preferences? = nil, adjust: @escaping (EngineSettings) -> Void = { _ in }) {
        isDemo = demo
        isTrial = trial != nil
        self.adjust = adjust
        preferences = trial ?? (demo ? Preferences() : .load())
        super.init()
        if isTrial { return }
        if !demo, let data = UserDefaults.standard.data(forKey: "sort"), let saved = try? JSONDecoder().decode(TableSort.self, from: data) { sort = saved }
    }

    // MARK: Starting and stopping

    func start(library store: Library = .standard) {
        guard engine == nil, !isDemo else { return }
        self.store = store
        library = store.load()
        isLibraryDirty = false
        interfaces = NetworkInterface.current()
        let engine = Engine(settings: engineSettings, state: store.sessionState)
        engine.delegate = self
        self.engine = engine
        checkNetwork()

        let saved = store.resumeFiles(order: library.order)
        restoring = saved.count
        for (id, data) in saved {
            engine.restore(data, identifier: id, torrentFile: nil, paused: false) { [weak self] _, error in
                guard let self else { return }
                restoring -= 1
                if let error { toast = Toast(t("A torrent could not be recovered: \(Explain.engine(error))"), isError: true) }
            }
        }
        if !preferences.blocklist.isEmpty, let list = try? Data(contentsOf: store.blocklist) { engine.setBlocklist(list) { _ in } }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in Task { @MainActor in self?.networkChanged() } }
        monitor.start(queue: .main)
        self.monitor = monitor
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        watchFolder()
        tick()
        // Links that arrived before there was anything to add them to.
        let waiting = unseenFiles
        unseenFiles = []
        if !waiting.isEmpty { open(waiting) }
    }

    func stop() async {
        timer?.invalidate()
        monitor?.cancel()
        watcher?.cancel()
        streamer.stop()
        guard let engine, let store else { return }
        for draft in drafts where draft.source.isMagnet { engine.remove([draft.id], deletingFiles: true) }
        library.order = torrents.values.sorted { Sorting.compare($0, $1, "queue") == .orderedAscending }.map(\.id)
        if let stats {
            library.downloaded += stats.downloaded
            library.uploaded += stats.uploaded
        }
        let state = await engine.shutdown()
        self.engine = nil
        store.sessionState = state
        store.save(library)
        store.flush()
    }

    private func tick() {
        let now = Date()
        if isLibraryDirty { isLibraryDirty = false; store?.save(library) }
        // The schedule speaks only when it changes its mind: in between, whatever the user chose stands.
        let scheduled = preferences.schedule.isActive(at: now)
        if preferences.schedule.isOn, wasScheduled != scheduled { preferences.isSlow = scheduled }
        wasScheduled = preferences.schedule.isOn ? scheduled : nil
        for torrent in torrents.values where torrent.phase == .seeding {
            var current = torrent
            current.seedingSeconds += Int(now.timeIntervalSince(updated[torrent.id] ?? now))
            if ShareLimit(preferences, override: library.notes[torrent.id]?.ratioLimit).isReached(by: current) { engine?.pause([torrent.id]) }
        }
        if now.timeIntervalSince(lastFeeds) > 15 * 60 { readFeeds() }
        let isBusy = preferences.keepsAwake && !isSuspended && torrents.values.contains { [.downloading, .checking, .moving].contains($0.phase) }
        if isBusy, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Downloading") }
        if !isBusy, let activity = awake { ProcessInfo.processInfo.endActivity(activity); awake = nil }
    }

    /// Less often while nobody looks.
    func setVisible(_ isVisible: Bool) {
        engine?.updateInterval = isVisible ? 1 : 5
        if isVisible { finishedUnseen = 0; NSApp.dockTile.badgeLabel = nil }
    }

    private func preferencesChanged(from old: Preferences) {
        guard !isDemo else { return }
        if savesChoices { preferences.save() }
        if preferences.watchFolder != old.watchFolder { watchFolder() }
        applySettings()
        checkNetwork()
    }

    private var engineSettings: EngineSettings {
        let settings = preferences.engineSettings(interfaces: interfaces)
        adjust(settings)
        return settings
    }

    func applySettings() { engine?.apply(engineSettings) }

    private func networkChanged() {
        let current = NetworkInterface.current()
        guard current != interfaces else { return }
        let before = preferences.usableInterface(interfaces)
        interfaces = current
        // A VPN that comes back often has another name.
        if preferences.usableInterface(current) != before { applySettings() }
        checkNetwork()
    }

    private func checkNetwork() {
        let isMissing = preferences.usableInterface(interfaces) == nil
        engine?.setSuspended(isSuspended || isMissing)
        problem = !isMissing ? nil : preferences.network == .vpn ? t("No VPN: everything waits until it connects") : t("The chosen network is not there: everything waits until it is back")
    }

    var canUseNetwork: Bool { preferences.usableInterface(interfaces) != nil }

    func toggleSuspended() {
        isSuspended.toggle()
        checkNetwork()
    }

    // MARK: The list

    func refreshRows() {
        let query = search.trimmingCharacters(in: .whitespaces)
        var counts: [Filter: Int] = [:]
        let all = torrents.values.map { torrent -> Torrent in
            var torrent = torrent
            torrent.label = library.notes[torrent.id]?.label ?? ""
            return torrent
        }
        for filter in Filter.main + [.failed, .unlabelled] + library.labels.map({ .label($0.name) }) { counts[filter] = all.count { filter.includes($0) } }
        if counts != self.counts { self.counts = counts }
        let rows = Sorting.sorted(all.filter { filter.includes($0) && (query.isEmpty || $0.name.localizedStandardContains(query)) }, by: sort)
        if rows != self.rows { self.rows = rows }
    }

    var selected: [Torrent] { rows.filter { selection.contains($0.id) } }
    /// The torrent that the inspector shows.
    var focused: Torrent? { selection.count == 1 ? selected.first : nil }

    private func focusChanged() {
        tree = FileTree()
        peers = []
        trackers = []
        pieces = Data()
        torrentHistory = selection.count == 1 ? histories[selection.first!] ?? [] : []
        if isDemo { DemoContent.details(self) } else { refreshDetails() }
    }

    private func refreshDetails() {
        guard showsInspector, page == .torrents, let engine, selection.count == 1, let id = selection.first else { return }
        let isCurrent = { [weak self] in self?.selection == [id] }
        switch tab {
        case .general: engine.pieces(id) { [weak self] in if isCurrent(), self?.pieces != $0 { self?.pieces = $0 } }
        case .files:
            engine.files(id) { [weak self] files in
                guard let self, isCurrent() else { return }
                tree.update(files.map(FileItem.init))
                tree.onChange = { [weak engine] in engine?.setPriorities($0.asNumbers, id) }
            }
        case .peers: engine.peers(id) { [weak self] peers in if isCurrent() { self?.peers = peers.map(PeerItem.init).sorted { ($0.down + $0.up, $1.id) > ($1.down + $1.up, $0.id) } } }
        case .trackers: engine.trackers(id) { [weak self] trackers in if isCurrent() { self?.trackers = trackers.map(TrackerItem.init) } }
        case .speed: torrentHistory = histories[id] ?? []
        }
    }

    // MARK: News from the engine

    func engineDidUpdate(_ changed: [TorrentStatus], stats: EngineStats) {
        let now = Date()
        for status in changed {
            let id = status.identifier
            if let draft = drafts.first(where: { $0.id == id }) {
                if !status.name.isEmpty { draft.name = status.name }
                continue
            }
            var torrent = Torrent(status)
            // A speed that jumps makes the time left jump too.
            let speed = (speeds[id] ?? Double(torrent.down)) * 0.8 + Double(torrent.down) * 0.2
            speeds[id] = speed
            if torrent.phase == .downloading, speed > 500 { torrent.remaining = Double(torrent.wanted - torrent.done) / speed }
            torrents[id] = torrent
            updated[id] = now
        }
        self.stats = stats
        if stats.downloadRate >= 0 {
            down = stats.downloadRate
            up = stats.uploadRate
            history.append(SpeedSample(date: now, down: Double(down), up: Double(up)))
            if history.count > 7300 { history.removeFirst(100) }
            for torrent in torrents.values where torrent.isActive || histories[torrent.id] != nil {
                var samples = histories[torrent.id] ?? []
                samples.append(SpeedSample(date: now, down: Double(torrent.down), up: Double(torrent.up)))
                if samples.count > 330 { samples.removeFirst(30) }
                // Five quiet minutes: nothing left to show.
                histories[torrent.id] = samples.contains { $0.down > 0 || $0.up > 0 } ? samples : nil
            }
        }
        if !changed.isEmpty { refreshRows() }
        refreshDetails()
    }

    func engineDidRemove(_ identifier: String) {
        store?.removeResume(identifier)
        torrents[identifier] = nil
        speeds[identifier] = nil
        histories[identifier] = nil
        updated[identifier] = nil
        library.notes[identifier] = nil
        selection.remove(identifier)
        refreshRows()
    }

    func engineDidFinish(_ identifier: String) {
        guard let torrent = torrents[identifier] else { return }
        if let destination = library.notes[identifier]?.destination { engine?.move(identifier, to: destination) }
        guard preferences.notifies else { return }
        if !NSApp.isActive {
            finishedUnseen += 1
            NSApp.dockTile.badgeLabel = "\(finishedUnseen)"
        }
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = t("Download complete")
        content.body = "\(torrent.name) · \(Format.bytes(UInt64(max(0, torrent.wanted))))"
        content.userInfo = ["id": identifier]
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted { center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) }
        }
    }

    func engineDidReceiveMetadata(_ identifier: String) {
        guard let draft = drafts.first(where: { $0.id == identifier }) else { return }
        engine?.files(identifier) { files in draft.tree.update(files.map { FileItem(index: $0.index, path: $0.path, size: $0.size) }) }
    }

    func engineDidMove(_ identifier: String, error: String?) {
        if let error { toast = Toast(t("“\(torrents[identifier]?.name ?? "")” could not be moved: \(Explain.engine(error))"), isError: true); return }
        if library.notes[identifier]?.destination != nil { library.notes[identifier]?.destination = nil }
    }

    func engineDidSave(_ resumeData: Data, identifier: String) { store?.saveResume(resumeData, id: identifier) }

    func engineDidFailListening(_ message: String) {
        // With a missing network there is nothing to listen on, and that is already said.
        if canUseNetwork, stats?.isListening != true { toast = Toast(t("Port \(String(preferences.port)) could not be opened: \(Explain.engine(message))"), isError: true) }
    }

    // MARK: Adding

    /// Files and links from the Finder, the browser, a drop or the clipboard.
    func open(_ urls: [URL]) {
        guard engine != nil else { unseenFiles += urls; return }
        var sources: [TorrentSource] = []
        for url in urls {
            if url.isFileURL {
                do { sources.append(try TorrentSource(data: Data(contentsOf: url, options: .mappedIfSafe))) } catch {
                    toast = Toast(t("“\(url.lastPathComponent)” is not a valid torrent"), isError: true)
                }
            } else {
                add(text: url.absoluteString)
            }
        }
        add(sources)
    }

    @discardableResult func add(text: String, label: String = "", asking: Bool? = nil) -> Int {
        let found = Pasted.parse(text)
        var sources: [TorrentSource] = []
        for item in found {
            switch item {
            case .magnet(let link):
                if let source = try? TorrentSource(magnet: link) { sources.append(source) } else { toast = Toast(t("That magnet link is not valid"), isError: true) }
            case .file(let url): Task { await fetch(url, label: label, asking: asking) }
            }
        }
        add(sources, label: label, asking: asking)
        return found.count
    }

    private func fetch(_ url: URL, label: String, asking: Bool?) async {
        guard canUseNetwork else { toast = Toast(t("The chosen network is not connected"), isError: true); return }
        do {
            switch try await Download.torrent(url) {
            case .magnet(let link): add([try TorrentSource(magnet: link)], label: label, asking: asking)
            case .data(let data): add([try TorrentSource(data: data)], label: label, asking: asking)
            }
        } catch { toast = Toast(t("The torrent could not be downloaded from \(url.host() ?? url.absoluteString)"), isError: true) }
    }

    func add(_ sources: [TorrentSource], label: String = "", asking: Bool? = nil) {
        for source in sources {
            if let known = torrents[source.identifier] {
                if !known.isPrivate, !source.isPrivate, !source.trackers.isEmpty { mergeTrackers(source.trackers, into: known.id) }
                toast = Toast(t("You already have “\(known.name)”"))
                page = .torrents
                filter = .all
                selection = [known.id]
                continue
            }
            if drafts.contains(where: { $0.id == source.identifier }) { continue }
            if asking ?? preferences.asksBeforeAdding {
                let draft = Draft(source, folder: preferences.downloadFolder)
                setLabel(label, of: draft)
                if source.isMagnet {
                    let options = AddOptions()
                    options.savePath = NSTemporaryDirectory()
                    options.isDraft = true
                    engine?.add(source, options: options) { [weak self] error in
                        if let error { self?.toast = Toast(Explain.engine(error), isError: true) }
                    }
                }
                drafts.append(draft)
                sheet = .add
            } else {
                insert(source, folder: folder(for: label), label: label)
            }
        }
    }

    private func mergeTrackers(_ urls: [String], into id: String) {
        engine?.trackers(id) { [weak self] current in
            let new = urls.filter { url in !current.contains { $0.url == url } }
            if !new.isEmpty { self?.engine?.addTrackers(new, id) }
        }
    }

    func folder(for label: String) -> String {
        let own = library.labels.first { $0.name == label }?.folder ?? ""
        return own.isEmpty ? preferences.downloadFolder : own
    }

    func setLabel(_ label: String, of draft: Draft) {
        let wasDefault = draft.folder == folder(for: draft.label)
        draft.label = label
        if wasDefault { draft.folder = folder(for: label) }
    }

    /// Adds it for good. With a folder for unfinished downloads, it goes there first.
    private func insert(_ source: TorrentSource, folder: String, label: String, priorities: [NSNumber: NSNumber] = [:], startsNow: Bool = true, isSequential: Bool = false, hasFiles: Bool = false) {
        let options = options(folder: folder, id: source.identifier, label: label, priorities: priorities, startsNow: startsNow, isSequential: isSequential, hasFiles: hasFiles)
        engine?.add(source, options: options) { [weak self] error in
            if let error { self?.toast = Toast(t("“\(source.name)” could not be added: \(Explain.engine(error))"), isError: true) }
        }
    }

    /// A torrent made here: its files are where they were.
    func share(_ data: Data, folder: String) {
        guard let source = try? TorrentSource(data: data) else { return }
        insert(source, folder: folder, label: "", hasFiles: true)
    }

    private func options(folder: String, id: String, label: String, priorities: [NSNumber: NSNumber], startsNow: Bool, isSequential: Bool, hasFiles: Bool) -> AddOptions {
        let isStaged = !preferences.incompleteFolder.isEmpty && !hasFiles && preferences.incompleteFolder != folder
        var notes = TorrentNotes(label: label)
        if isStaged { notes.destination = folder }
        library.notes[id] = notes
        let options = AddOptions()
        options.savePath = isStaged ? preferences.incompleteFolder : folder
        options.priorities = priorities
        options.startsPaused = !startsNow
        options.isSequential = isSequential
        return options
    }

    func confirm(_ draft: Draft) {
        drafts.removeAll { $0.id == draft.id }
        if draft.source.isMagnet {
            engine?.confirm(draft.id, options: options(folder: draft.folder, id: draft.id, label: draft.label, priorities: draft.tree.priorities, startsNow: draft.startsNow, isSequential: draft.isSequential, hasFiles: draft.hasFiles))
        } else {
            insert(draft.source, folder: draft.folder, label: draft.label, priorities: draft.tree.priorities, startsNow: draft.startsNow, isSequential: draft.isSequential, hasFiles: draft.hasFiles)
        }
        if drafts.isEmpty { sheet = nil }
        page = .torrents
    }

    /// All the ones that wait, with the folder and label of the one on screen.
    func confirmAll(like draft: Draft) {
        for other in drafts {
            other.folder = draft.folder
            other.label = draft.label
            other.startsNow = draft.startsNow
            other.isSequential = draft.isSequential
            confirm(other)
        }
    }

    func discard(_ draft: Draft) {
        drafts.removeAll { $0.id == draft.id }
        if draft.source.isMagnet { engine?.remove([draft.id], deletingFiles: true) }
        if drafts.isEmpty { sheet = nil }
    }

    func discardAll() { drafts.forEach(discard) }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.init(filenameExtension: "torrent")].compactMap { $0 }
        panel.prompt = t("Add")
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func paste() {
        let board = NSPasteboard.general
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty { return open(files) }
        if add(text: board.string(forType: .string) ?? "") == 0 { sheet = .link }
    }

    // MARK: Orders

    func toggle(_ list: [Torrent]) {
        if list.contains(where: \.canPause) { engine?.pause(list.filter(\.canPause).map(\.id)) } else { engine?.resume(list.map(\.id), ignoringQueue: false) }
    }
    func pause(_ list: [Torrent]) { engine?.pause(list.map(\.id)) }
    func resume(_ list: [Torrent], ignoringQueue: Bool = false) { engine?.resume(list.map(\.id), ignoringQueue: ignoringQueue) }

    /// Takes them off the list. The files go to the Trash, never straight away: the whole folder only when everything in it belongs to the torrent.
    func remove(_ list: [Torrent], trashing: Bool) {
        guard let engine else { return }
        Task {
            var paths: [(folder: String, files: [String])] = []
            if trashing { for torrent in list { paths.append((torrent.folder, await engine.files(torrent.id).map(\.path))) } }
            engine.remove(list.map(\.id), deletingFiles: false)
            guard trashing else { return }
            // Time for the engine to let go of them.
            try? await Task.sleep(for: .seconds(0.6))
            let failed = await Task.detached { paths.reduce(0) { $0 + Trash.move($1.files, in: $1.folder) } }.value
            if failed > 0 { toast = Toast(t(failed, one: "1 file could not be moved to the Trash", many: "\(failed) files could not be moved to the Trash"), isError: true) }
        }
    }

    func recheck(_ list: [Torrent]) { engine?.recheck(list.map(\.id)) }
    func reannounce(_ list: [Torrent]) { engine?.reannounce(list.map(\.id)) }
    func setSequential(_ isOn: Bool, _ list: [Torrent]) { engine?.setSequential(isOn, list.map(\.id)) }
    func setSuperSeeding(_ isOn: Bool, _ list: [Torrent]) { engine?.setSuperSeeding(isOn, list.map(\.id)) }
    func moveInQueue(_ list: [Torrent], to place: QueueMove) { engine?.moveInQueue(list.map(\.id), to: place) }
    func setLimits(down: Int, up: Int, ratio: Double?, _ list: [Torrent]) {
        engine?.setLimits(download: down * 1000, upload: up * 1000, list.map(\.id))
        for torrent in list { library.notes[torrent.id, default: .init()].ratioLimit = ratio }
    }
    func setTrackers(_ text: String, _ torrent: Torrent) {
        // An empty line starts another tier, as everywhere else.
        let tiers = text.components(separatedBy: "\n").split { $0.allSatisfy(\.isWhitespace) }.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
        engine?.setTrackers(tiers, torrent.id)
    }

    func chooseFolder(_ title: String, _ start: String, _ done: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = title
        if !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start) }
        if panel.runModal() == .OK, let url = panel.url { done(url.path) }
    }

    func move(_ list: [Torrent]) {
        guard let first = list.first else { return }
        chooseFolder(t("Move here"), first.folder) { path in list.forEach { engine?.move($0.id, to: path) } }
    }

    func copyMagnet(_ list: [Torrent]) {
        guard let engine else { return }
        Task {
            var links: [String] = []
            for torrent in list { links.append(await engine.magnet(torrent.id)) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
            toast = Toast(t(links.count, one: "Link copied", many: "\(links.count) links copied"))
        }
    }

    func exportTorrent(_ torrent: Torrent) {
        engine?.torrentFile(torrent.id) { [weak self] data in
            guard let data else { self?.toast = Toast(t("Its contents are not known yet"), isError: true); return }
            self?.save(data, name: torrent.name)
        }
    }

    func save(_ data: Data, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacing("/", with: "-") + ".torrent"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { toast = Toast(t("It could not be saved"), isError: true) }
    }

    func reveal(_ list: [Torrent]) {
        let there = list.map(\.location).filter { FileManager.default.fileExists(atPath: $0.path) }
        if there.isEmpty { toast = Toast(t("There is nothing on the disk yet")) } else { NSWorkspace.shared.activateFileViewerSelecting(there) }
    }

    func open(_ torrent: Torrent) {
        guard torrent.isFinished else { showsInspector.toggle(); return }
        if !NSWorkspace.shared.open(torrent.location) { reveal([torrent]) }
    }

    // MARK: Labels

    func setLabel(_ name: String, _ list: [Torrent]) {
        let name = name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, !library.labels.contains(where: { $0.name == name }) { library.labels.append(TorrentLabel(name: name)) }
        for torrent in list { library.notes[torrent.id, default: .init()].label = name }
    }

    func update(_ label: TorrentLabel, name: String, folder: String) {
        guard let place = library.labels.firstIndex(where: { $0.name == label.name }) else { return }
        let name = name.trimmingCharacters(in: .whitespaces)
        let isFree = name == label.name || !library.labels.contains { $0.name == name }
        guard !name.isEmpty, isFree else { toast = Toast(t("There is already a label with that name"), isError: true); return }
        library.labels[place] = TorrentLabel(name: name, folder: folder)
        for (id, notes) in library.notes where notes.label == label.name { library.notes[id]?.label = name }
        if filter == .label(label.name) { filter = .label(name) }
    }

    func removeLabel(_ label: TorrentLabel) {
        library.labels.removeAll { $0.name == label.name }
        for (id, notes) in library.notes where notes.label == label.name { library.notes[id]?.label = "" }
        if filter == .label(label.name) { filter = .all }
    }

    // MARK: Watching a film while it downloads

    func play(_ torrent: Torrent, _ file: FileItem? = nil) {
        guard let engine else { return }
        Task {
            let files = await engine.files(torrent.id).map(FileItem.init)
            guard let file = file ?? Media.main(files) else { toast = Toast(t("There is no video or audio in it"), isError: true); return }
            let place = URL(fileURLWithPath: torrent.folder).appendingPathComponent(file.path)
            if file.done >= file.size, FileManager.default.fileExists(atPath: place.path) { return Player.open(place, name: file.name, self) }
            engine.prepareStreaming(torrent.id, file: file.index)
            if !torrent.canPause { engine.resume([torrent.id], ignoringQueue: true) }
            let id = torrent.id, index = file.index
            do {
                let url = try await streamer.share(.init(name: file.name, size: file.size) { offset, length in await engine.read(id, file: index, offset: offset, length: length) })
                Player.open(url, name: file.name, self)
            } catch { toast = Toast(t("It could not be made ready to play"), isError: true) }
        }
    }

    // MARK: Feeds

    func readFeeds() {
        lastFeeds = Date()
        guard !library.feeds.isEmpty, canUseNetwork, !isReadingFeeds else { return }
        isReadingFeeds = true
        let feeds = library.feeds
        Task {
            await withTaskGroup(of: (UUID, (title: String, entries: [FeedEntry])?).self) { group in
                for feed in feeds { group.addTask { (feed.id, await Download.feed(feed.url)) } }
                for await (id, result) in group { read(id, result) }
            }
            isReadingFeeds = false
        }
    }

    private func read(_ id: UUID, _ result: (title: String, entries: [FeedEntry])?) {
        guard let place = library.feeds.firstIndex(where: { $0.id == id }) else { return }
        guard let result else { feedErrors[id] = t("It does not answer, or it is not an RSS feed"); return }
        feedErrors[id] = nil
        entries[id] = result.entries
        var feed = library.feeds[place]
        if feed.title.isEmpty { feed.title = result.title.isEmpty ? URL(string: feed.url)?.host() ?? feed.url : result.title }
        let picked = feed.pick(from: result.entries)
        if feed != library.feeds[place] { library.feeds[place] = feed }
        for entry in picked { add(text: entry.link, label: feed.label, asking: false) }
        if !picked.isEmpty { toast = Toast("\(feed.title): " + t(picked.count, one: "1 torrent added", many: "\(picked.count) torrents added")) }
    }

    /// A new feed is read once before its rules start, so that it does not bring everything it already had.
    func save(_ feed: Feed) {
        if let place = library.feeds.firstIndex(where: { $0.id == feed.id }) { library.feeds[place] = feed; return }
        Task {
            guard let result = await Download.feed(feed.url) else { toast = Toast(t("That address does not answer, or it is not an RSS feed"), isError: true); return }
            var silent = feed
            silent.isAutomatic = false
            _ = silent.pick(from: result.entries)
            silent.isAutomatic = feed.isAutomatic
            library.feeds.append(silent)
            read(feed.id, result)
        }
    }

    func removeFeed(_ feed: Feed) {
        library.feeds.removeAll { $0.id == feed.id }
        entries[feed.id] = nil
        feedErrors[feed.id] = nil
    }

    // MARK: Watched folder

    private func watchFolder() {
        watcher?.cancel()
        watcher = nil
        guard !preferences.watchFolder.isEmpty else { return }
        let descriptor = Darwin.open(preferences.watchFolder, O_EVTONLY)
        guard descriptor >= 0 else { toast = Toast(t("The watched folder cannot be opened"), isError: true); return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            // A little later, when whoever writes the file has finished.
            Task { @MainActor in try? await Task.sleep(for: .seconds(1)); self?.scanFolder() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        scanFolder()
    }

    private func scanFolder(retry: Bool = true) {
        let folder = URL(fileURLWithPath: preferences.watchFolder), keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        var isIncomplete = false
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? [] where url.pathExtension.lowercased() == "torrent" {
            let values = try? url.resourceValues(forKeys: keys)
            let mark = "\(url.path)|\(values?.fileSize ?? 0)|\(Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
            guard !library.watched.contains(mark) else { continue }
            guard let data = try? Data(contentsOf: url), let source = try? TorrentSource(data: data) else { isIncomplete = true; continue }
            library.watched.insert(mark)
            if torrents[source.identifier] == nil { add([source], asking: false) }
        }
        if isIncomplete, retry { Task { try? await Task.sleep(for: .seconds(5)); scanFolder(retry: false) } }
    }

    // MARK: Other things

    /// From a file or an address, plain or compressed.
    func loadBlocklist(_ place: String) {
        guard !place.isEmpty else {
            preferences.blocklist = ""
            engine?.setBlocklist(nil) { _ in }
            return
        }
        Task {
            guard let store, let data = await Download.blocklist(place) else { toast = Toast(t("That list could not be read"), isError: true); return }
            let ranges = await engine?.setBlocklist(data) ?? 0
            guard ranges > 0 else { toast = Toast(t("That list has no addresses in it"), isError: true); return }
            try? data.write(to: store.blocklist, options: .atomic)
            preferences.blocklist = place
            toast = Toast(t(ranges, one: "1 range blocked", many: "\(ranges) ranges blocked"))
        }
    }

    /// They come in paused: two programs writing the same files at once is how downloads break.
    func importTorrents(_ client: OtherClient) {
        guard let engine else { return }
        Task {
            var added = 0, known = 0, failed = 0
            for entry in client.torrents {
                switch entry.kind {
                case .resume(let data, let torrent):
                    let (id, error) = await engine.restore(data, identifier: nil, torrentFile: torrent, paused: true)
                    if error == nil, let id { added += 1; label(entry.label, id) } else if error == "duplicate" { known += 1 } else { failed += 1 }
                case .torrent(let data, let folder):
                    guard let source = try? TorrentSource(data: data) else { failed += 1; continue }
                    let options = AddOptions()
                    options.savePath = folder
                    options.startsPaused = true
                    let error = await engine.add(source, options: options)
                    if error == nil { added += 1; engine.recheck([source.identifier]) } else if error == "duplicate" { known += 1 } else { failed += 1 }
                }
            }
            var text = t(added, one: "1 torrent imported, paused.", many: "\(added) torrents imported, paused.") + " " + t("Quit \(client.name) before resuming them.")
            if known > 0 { text += " " + t("\(known) were already here.") }
            if failed > 0 { text += " " + t("\(failed) could not be read.") }
            toast = Toast(text, isError: failed > 0)
        }
    }

    private func label(_ name: String, _ id: String) {
        guard !name.isEmpty else { return }
        if !library.labels.contains(where: { $0.name == name }) { library.labels.append(TorrentLabel(name: name)) }
        library.notes[id, default: .init()].label = name
    }

    /// Only for the demo and its pictures.
    func show(_ list: [Torrent], history: [SpeedSample], torrentHistory: [String: [SpeedSample]]) {
        torrents = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        histories = torrentHistory
        self.history = history
        down = Int(history.last?.down ?? 0)
        up = Int(history.last?.up ?? 0)
        refreshRows()
    }
    func show(files: [FileItem], peers: [PeerItem], trackers: [TrackerItem], pieces: Data) { (tree, self.peers, self.trackers, self.pieces) = (FileTree(files), peers, trackers, pieces) }
    func show(_ draft: Draft) { drafts = [draft]; sheet = .add }
    func show(_ found: [FeedEntry], in feed: Feed) { entries[feed.id] = found }
}

extension [Int: Int] {
    var asNumbers: [NSNumber: NSNumber] { [NSNumber: NSNumber](uniqueKeysWithValues: map { (NSNumber(value: $0), NSNumber(value: $1)) }) }
}

/// The engine speaks English and in errno.
enum Explain {
    /// On its own, it starts like any other sentence.
    static func sentence(_ message: String) -> String {
        let text = engine(message)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func engine(_ message: String) -> String {
        let lower = message.lowercased()
        let known = [("duplicate", t("it is already in the list")), ("no space", t("there is no space left on the disk")), ("permission denied", t("no permission to write there")), ("operation not permitted", t("no permission to write there")),
                     ("no such file", t("the file or the folder is missing")), ("read-only", t("that disk is read-only")), ("address already in use", t("another program is using it")),
                     ("can't assign requested address", t("the chosen network is not there")), ("mismatching file size", t("the files do not match the torrent")), ("too many open files", t("too many files are open"))]
        return known.first { lower.contains($0.0) }?.1 ?? message
    }
}

enum Trash {
    /// Moves a torrent's files to the Trash and says how many could not be moved.
    static func move(_ files: [String], in folder: String, discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> Int {
        // The real path: listing a folder gives real paths, and they have to compare equal.
        let real = realpath(folder, nil).map { path in defer { free(path) }; return String(cString: path) } ?? folder
        let manager = FileManager.default, base = URL(fileURLWithPath: real)
        let there = files.filter { manager.fileExists(atPath: base.appendingPathComponent($0).path) }
        guard let first = there.first else { return 0 }
        let root = first.split(separator: "/").first.map(String.init) ?? "", whole = base.appendingPathComponent(root)
        if first.contains("/"), !root.isEmpty, root != "..", files.allSatisfy({ $0.hasPrefix(root + "/") }) {
            let own = Set(files)
            let others = manager.enumerator(at: whole, includingPropertiesForKeys: [.isDirectoryKey])?.contains { item in
                guard let url = item as? URL, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true, url.lastPathComponent != ".DS_Store" else { return false }
                return !own.contains(root + url.path.dropFirst(whole.path.count))
            } ?? true
            if !others { return (try? discard(whole)) == nil ? there.count : 0 }
        }
        return there.count { (try? discard(base.appendingPathComponent($0))) == nil }
    }
}
