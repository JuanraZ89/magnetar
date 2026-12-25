import MagnetarUI
import SwiftUI

struct Inspector: View {
    @Bindable var model: AppModel
    @State private var peerSelection: Set<String> = []
    @State private var trackerSelection: Set<String> = []
    @State private var peerSort = TableSort("down", ascending: false)
    @State private var trackerSort = TableSort("tier")

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Segments(t("Details"), $model.tab, AppModel.Tab.allCases.map { ($0, title($0), nil) })
                Spacer()
                if let torrent = model.focused { Text(torrent.name).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1).truncationMode(.middle) }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            Theme.line.frame(height: 1)
            if let torrent = model.focused { content(torrent).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                Text(model.selection.isEmpty ? t("Choose a torrent") : t("\(model.selection.count) selected")).font(.system(size: 13)).foregroundStyle(Theme.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func title(_ tab: AppModel.Tab) -> String {
        switch tab {
        case .general: t("General")
        case .files: t("Files")
        case .peers: t("Peers")
        case .trackers: t("Trackers")
        case .speed: t("Speed")
        }
    }

    @ViewBuilder private func content(_ torrent: Torrent) -> some View {
        switch model.tab {
        case .general: General(model: model, torrent: torrent)
        case .files:
            if model.tree.files.isEmpty { waiting(torrent.hasMetadata ? t("Reading the files…") : t("The files show up when a peer answers")) } else {
                FileTreeView(tree: model.tree, showsProgress: true, play: { model.play(torrent, $0) }, reveal: { node in
                    let path = URL(fileURLWithPath: torrent.folder).appendingPathComponent(node.isFolder ? model.tree.files[node.range.lowerBound].path.split(separator: "/").prefix(node.depth + 1).joined(separator: "/") : model.tree.files[node.range.lowerBound].path)
                    if FileManager.default.fileExists(atPath: path.path) { NSWorkspace.shared.activateFileViewerSelecting([path]) } else { model.toast = Toast(t("It is not on the disk yet")) }
                })
            }
        case .peers:
            if model.peers.isEmpty { waiting(torrent.canPause ? t("No peers connected") : t("Paused")) } else {
                HStack(spacing: 0) {
                    Swarm(peers: model.peers, progress: torrent.progress).frame(width: 264)
                    Theme.line.frame(width: 1)
                    DataTable("peers", rows: sortedPeers, columns: peerColumns, selection: $peerSelection, sort: $peerSort, rowHeight: 28)
                }
            }
        case .trackers:
            if model.trackers.isEmpty { waiting(t("No trackers: peers arrive through DHT")) } else {
                DataTable("trackers", rows: sortedTrackers, columns: trackerColumns, selection: $trackerSelection, sort: $trackerSort, rowHeight: 27, actions: trackerActions(torrent))
            }
        case .speed:
            if model.torrentHistory.count < 2 { waiting(t("No traffic in the last few minutes")) } else { SpeedChart(model.torrentHistory).padding(16) }
        }
    }

    private func waiting(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(Theme.tertiary) }

    private var sortedPeers: [PeerItem] {
        let sorted = model.peers.sorted {
            switch peerSort.column {
            case "client": $0.client.localizedStandardCompare($1.client) == .orderedAscending
            case "progress": $0.progress < $1.progress
            case "down": $0.down < $1.down
            case "up": $0.up < $1.up
            case "downloaded": $0.downloaded < $1.downloaded
            case "uploaded": $0.uploaded < $1.uploaded
            default: $0.id < $1.id
            }
        }
        return peerSort.ascending ? sorted : sorted.reversed()
    }

    private var peerColumns: [DataColumn<PeerItem>] {
        [DataColumn("id", t("Address"), width: 210, min: 190, flexible: true) { .status($0.isEncrypted ? "lock.fill" : "lock.open", $0.id, .tertiary) },
         DataColumn("client", t("Program"), width: 140, yield: 2) { .text($0.client, .text) },
         DataColumn("connection", t("Over"), width: 60, sortable: false, yield: 3) { .text($0.connection) },
         DataColumn("progress", t("Has"), width: 116) { .progress($0.progress, Format.percent($0.progress), $0.progress >= 1 ? .success : .accent) },
         DataColumn("down", t("Download"), width: 104, trailing: true) { .text($0.down > 0 ? Format.speed(Double($0.down)) : "", .text) },
         DataColumn("up", t("Upload"), width: 90, trailing: true) { .text($0.up > 0 ? Format.speed(Double($0.up)) : "", .text) },
         DataColumn("downloaded", t("Received"), width: 86, trailing: true, yield: 4) { .text($0.downloaded > 0 ? Format.bytes(UInt64($0.downloaded)) : "") },
         DataColumn("uploaded", t("Sent"), width: 86, trailing: true, yield: 5) { .text($0.uploaded > 0 ? Format.bytes(UInt64($0.uploaded)) : "") }]
    }

    private var sortedTrackers: [TrackerItem] {
        let sorted = model.trackers.sorted {
            switch trackerSort.column {
            case "seeds": $0.seeds < $1.seeds
            case "peers": $0.peers < $1.peers
            case "url": $0.id < $1.id
            default: ($0.tier, $0.id) < ($1.tier, $1.id)
            }
        }
        return trackerSort.ascending ? sorted : sorted.reversed()
    }

    private var trackerColumns: [DataColumn<TrackerItem>] {
        [DataColumn("url", t("Address"), width: 300, min: 180, flexible: true) { .text($0.id, .text) },
         DataColumn("status", t("State"), width: 126, sortable: false) { .status($0.status.symbol, $0.status.text, $0.status.tone) },
         DataColumn("message", t("Answer"), width: 220, sortable: false, yield: 2) { .text($0.message) },
         DataColumn("seeds", t("Seeds"), width: 78, trailing: true) { .text($0.seeds >= 0 ? Format.count($0.seeds) : "") },
         DataColumn("peers", t("Peers"), width: 70, trailing: true) { .text($0.peers >= 0 ? Format.count($0.peers) : "") },
         DataColumn("next", t("Asks again in"), width: 100, trailing: true, sortable: false, yield: 1) { .text($0.next > 0 ? Format.duration(Double($0.next)) : "") }]
    }

    private func trackerActions(_ torrent: Torrent) -> RowActions<TrackerItem> {
        var actions = RowActions<TrackerItem>()
        actions.menu = { rows in
            var items = [TableMenuItem(t("Ask now"), "arrow.clockwise") { model.reannounce([torrent]) }, TableMenuItem(t("Change trackers…"), "pencil") { model.sheet = .trackers(torrent) }]
            if !rows.isEmpty {
                items.append(TableMenuItem(t("Copy"), "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rows.map(\.id).joined(separator: "\n"), forType: .string)
                })
            }
            return items
        }
        return actions
    }
}

/// Everybody on the other side, around this Mac. The nearer and brighter, the more they give.
private struct Swarm: View {
    let peers: [PeerItem], progress: Double
    @State private var travel = Odometer()

    /// The same place for the same peer, for as long as it stays.
    private static func seed(_ id: String) -> UInt64 { id.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } }

    var body: some View {
        let shown = Array(peers.sorted { $0.down + $0.up > $1.down + $1.up }.prefix(60))
        ZStack {
            RadialGradient(colors: [Theme.glow.opacity(0.13), .clear], center: .center, startRadius: 0, endRadius: 150)
            Motion { time in
                Canvas { context, size in draw(&context, size, shown, travel.advance(to: time, speed: 1), time) }
            }
            Ring(progress, width: 4) { Image(systemName: "laptopcomputer").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text) }
                .frame(width: 46, height: 46)
                .background(Theme.background, in: .circle)
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("\(peers.count) peers connected"))
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ peers: [PeerItem], _ travel: Double, _ time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2), wide = size.width / 2 - 16, tall = size.height / 2 - 14, best = Double(max(1, peers.map { $0.down + $0.up }.max() ?? 1))
        for ring in [0.45, 0.72, 0.99] {
            context.stroke(Path(ellipseIn: CGRect(x: center.x - wide * ring, y: center.y - tall * ring, width: wide * ring * 2, height: tall * ring * 2)), with: .color(Theme.line), style: .init(lineWidth: 1, dash: [2, 5]))
        }
        for peer in peers {
            var noise = Steady(Self.seed(peer.id))
            let speed = Double(peer.down + peer.up) / best, angle = Double.random(in: 0...2 * .pi, using: &noise) + time * 0.05, reach = 0.99 - 0.50 * sqrt(speed) + Double.random(in: -0.05...0.0, using: &noise)
            let place = CGPoint(x: center.x + cos(angle) * wide * reach, y: center.y + sin(angle) * tall * reach), color = peer.up > peer.down ? Theme.counter : Theme.glow, dot = 2.4 + 3.6 * sqrt(speed)
            if speed > 0 {
                context.stroke(Path { $0.move(to: place); $0.addLine(to: center) }, with: .linearGradient(Gradient(colors: [color.opacity(0.15 + 0.5 * speed), color.opacity(0.04)]), startPoint: place, endPoint: center), lineWidth: 1)
                for spark in 0..<3 {
                    let way = (travel * (0.25 + 0.55 * speed) + Double(spark) / 3 + Double.random(in: 0...1, using: &noise)).truncatingRemainder(dividingBy: 1), part = peer.up > peer.down ? way : 1 - way
                    let point = CGPoint(x: center.x + (place.x - center.x) * part, y: center.y + (place.y - center.y) * part)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 1.3, y: point.y - 1.3, width: 2.6, height: 2.6)), with: .color(color.opacity(0.4 + 0.6 * speed)))
                }
                context.fill(Path(ellipseIn: CGRect(x: place.x - dot * 2.4, y: place.y - dot * 2.4, width: dot * 4.8, height: dot * 4.8)), with: .radialGradient(Gradient(colors: [color.opacity(0.45), .clear]), center: place, startRadius: 0, endRadius: dot * 2.4))
            }
            context.fill(Path(ellipseIn: CGRect(x: place.x - dot, y: place.y - dot, width: dot * 2, height: dot * 2)), with: .color(speed > 0 ? color : Theme.tertiary))
        }
    }
}

private struct General: View {
    let model: AppModel, torrent: Torrent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !torrent.error.isEmpty { Label(Explain.sentence(torrent.error), systemImage: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.danger) }
                if !model.pieces.isEmpty { PieceMap(pieces: model.pieces) }
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 0) {
                        PropertyRow(t("Downloaded")) { Text(t("\(bytes(torrent.done)) of \(bytes(torrent.wanted))")) }
                        PropertyRow(t("Shared")) { Text("\(bytes(torrent.uploaded)) · " + t("ratio \(Format.decimal(torrent.ratio))")) }
                        PropertyRow(t("Peers")) { Text(t("\(torrent.seeds) seeds of \(known(torrent.swarmSeeds)) · \(torrent.peers - torrent.seeds) peers of \(known(torrent.swarmPeers))")) }
                        PropertyRow(t("Copies in sight")) { Text(torrent.availability < 0 ? "—" : Format.decimal(torrent.availability)) }
                        PropertyRow(t("Limits")) { Text(limits) }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        PropertyRow(t("Folder")) { Button { model.reveal([torrent]) } label: { Text((torrent.folder as NSString).abbreviatingWithTildeInPath).underline(true, color: Theme.line).lineLimit(1).truncationMode(.middle) }.buttonStyle(.plain).help(torrent.folder) }
                        PropertyRow(t("Added")) { Text(Format.date(torrent.added)) }
                        PropertyRow(t("Completed on")) { Text(torrent.completed == nil ? "—" : Format.date(torrent.completed)) }
                        PropertyRow(t("Time")) { Text(t("\(Format.duration(Double(torrent.activeSeconds))) running · \(Format.duration(Double(torrent.seedingSeconds))) seeding")) }
                        PropertyRow(t("Identifier")) { Text(torrent.id).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
                    }
                }
                .monospacedDigit()
            }
            .padding(16)
        }
    }

    private func bytes(_ value: Int64) -> String { Format.bytes(UInt64(max(0, value))) }
    private func known(_ value: Int) -> String { value < 0 ? "?" : Format.count(value) }
    private var limits: String {
        let parts = [torrent.downLimit > 0 ? t("download \(Format.speed(torrent.downLimit))") : nil, torrent.upLimit > 0 ? t("upload \(Format.speed(torrent.upLimit))") : nil,
                     model.library.notes[torrent.id]?.ratioLimit.map { $0 > 0 ? t("ratio \(Format.plain($0))") : t("no ratio limit") }].compactMap { $0 }
        return parts.isEmpty ? t("The general ones") : parts.joined(separator: " · ")
    }
}

/// Which parts are here. Each cell stands for one or more pieces, and says how many of them are in by how strong it is.
struct PieceMap: View {
    let pieces: Data

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                let side = 8.0, gap = 2.0, columns = max(1, Int((size.width + gap) / (side + gap))), rows = max(1, Int((size.height + gap) / (side + gap)))
                let cells = min(columns * rows, pieces.count)
                guard cells > 0 else { return }
                var arriving = Path()
                for cell in 0..<cells {
                    let range = cell * pieces.count / cells..<max(cell * pieces.count / cells + 1, (cell + 1) * pieces.count / cells)
                    var have = 0, unwanted = 0, isDownloading = false
                    for piece in pieces[range] { if piece == 3 { have += 1 } else if piece == 2 { isDownloading = true } else if piece == 1 { unwanted += 1 } }
                    let box = Path(roundedRect: CGRect(x: Double(cell % columns) * (side + gap), y: Double(cell / columns) * (side + gap), width: side, height: side), cornerRadius: 2.2)
                    if isDownloading {
                        arriving.addPath(box)
                    } else if have > 0 {
                        // Lighter from left to right, as if light went through it.
                        let place = Double(cell % columns) / Double(columns)
                        context.fill(box, with: .color(SpeedChart.down.opacity((0.55 + 0.45 * place) * (0.35 + 0.65 * Double(have) / Double(range.count)))))
                    } else if unwanted == range.count {
                        context.stroke(box, with: .color(Theme.line))
                    } else {
                        context.fill(box, with: .color(Theme.pressed))
                    }
                }
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 5))
                    layer.fill(arriving, with: .color(Theme.counter.opacity(0.8)))
                }
                context.fill(arriving, with: .color(Theme.counter))
            }
            .frame(height: 58)
            HStack(spacing: 14) {
                key(t("Here"), SpeedChart.down)
                key(t("Arriving"), Theme.counter)
                key(t("Missing"), Theme.pressed)
                if pieces.contains(1) { key(t("Not wanted"), nil) }
                Spacer()
                Text(t("\(Format.count(pieces.count { $0 == 3 })) of \(Format.count(pieces.count)) pieces")).monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Pieces"))
        .accessibilityValue(t("\(pieces.count { $0 == 3 }) of \(pieces.count)"))
    }

    private func key(_ name: String, _ color: Color?) -> some View {
        HStack(spacing: 5) {
            if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8) } else { RoundedRectangle(cornerRadius: 2).stroke(Theme.tertiary).frame(width: 8, height: 8) }
            Text(name)
        }
    }
}
