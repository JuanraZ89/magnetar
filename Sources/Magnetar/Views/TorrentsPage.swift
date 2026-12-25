import MagnetarUI
import SwiftUI
import TorrentBridge

struct TorrentsPage: View {
    @Bindable var model: AppModel
    @FocusState private var isSearching: Bool
    @AppStorage("inspectorHeight") private var height = 310.0
    @State private var dragged: Double?

    var body: some View {
        if model.torrents.isEmpty { Welcome(model: model) } else { page }
    }

    private var page: some View {
        VStack(spacing: 0) {
            toolbar
            Theme.line.frame(height: 1)
            GeometryReader { area in
                VStack(spacing: 0) {
                    list.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.showsInspector, !model.rows.isEmpty {
                        divider(area.size.height)
                        Inspector(model: model).frame(height: min(dragged ?? height, max(180, area.size.height - 160)))
                    }
                }
            }
            footer
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in isSearching = true }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Text(model.filter.title).display(16).foregroundStyle(Theme.text).lineLimit(1).padding(.trailing, 10)
            let selected = model.selected, isRunning = selected.contains(where: \.canPause)
            IconButton(isRunning || selected.isEmpty ? "pause" : "play", isRunning || selected.isEmpty ? t("Pause") : t("Resume")) { model.toggle(selected) }.disabled(selected.isEmpty)
            IconButton("trash", t("Remove…")) { model.sheet = .remove(selected) }.disabled(selected.isEmpty)
            IconButton("folder", t("Show in the Finder")) { model.reveal(selected) }.disabled(selected.isEmpty)
            IconButton("play.rectangle", t("Play")) { if let torrent = model.focused { model.play(torrent) } }.disabled(model.focused?.hasMetadata != true)
            Spacer(minLength: 12)
            SearchField(t("Search"), text: $model.search, focus: $isSearching).frame(minWidth: 110, maxWidth: 190)
            sorting
            IconButton("tortoise", model.preferences.isSlow ? t("Leave slow mode") : t("Slow mode"), isOn: model.preferences.isSlow) { model.preferences.isSlow.toggle() }
            IconButton("rectangle.bottomthird.inset.filled", model.showsInspector ? t("Hide the details") : t("Show the details"), isOn: model.showsInspector) { model.showsInspector.toggle() }
            Button { model.chooseFiles() } label: { Label(t("Add"), systemImage: "plus") }.buttonStyle(.action(.primary)).padding(.leading, 6)
        }
        .padding(.horizontal, 16)
        .frame(height: titleBarHeight)
    }

    /// The rich list has fewer headers to click, so every order is here.
    private var sorting: some View {
        Menu {
            Picker(t("Sort by"), selection: $model.sort.column) {
                ForEach([("added", t("Added")), ("name", t("Name")), ("queue", t("Place in the queue")), ("status", t("State")), ("progress", t("Progress")), ("down", t("Speed")), ("remaining", t("Time left")), ("size", t("Size")), ("ratio", t("Ratio")), ("label", t("Label"))], id: \.0) { Text($1).tag($0) }
            }
            .pickerStyle(.inline)
            Picker(t("Order"), selection: $model.sort.ascending) {
                Text(t("Ascending")).tag(true)
                Text(t("Descending")).tag(false)
            }
            .pickerStyle(.inline)
            Picker(t("Rows"), selection: $model.isCompact) {
                Text(t("Comfortable")).tag(false)
                Text(t("Compact")).tag(true)
            }
            .pickerStyle(.inline)
        } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary).frame(width: 30, height: 30).contentShape(.rect) }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(t("Order and rows"))
            .accessibilityLabel(t("Order and rows"))
    }

    @ViewBuilder private var list: some View {
        if model.rows.isEmpty {
            if !model.search.isEmpty {
                EmptyState("magnifyingglass", t("Nothing called “\(model.search)”")) { Button(t("Clear search")) { model.search = "" }.buttonStyle(.action()) }
            } else {
                EmptyState(model.filter.symbol, t("Nothing here")) { Button(t("See them all")) { model.filter = .all }.buttonStyle(.action()) }
            }
        } else {
            DataTable(model.isCompact ? "torrents.compact" : "torrents", rows: model.rows, columns: model.isCompact ? compactColumns : columns, selection: $model.selection, sort: $model.sort, rowHeight: model.isCompact ? 34 : 56, actions: actions)
                .id(model.isCompact)
        }
    }

    private var columns: [DataColumn<Torrent>] {
        [DataColumn("name", t("Name"), width: 330, min: 230, flexible: true) { torrent in
            .symbol(torrent.statusSymbol, torrent.tileColor, title: torrent.name, detail: ([torrent.phase == .failed ? Explain.sentence(torrent.error) : torrent.statusText] + (torrent.label.isEmpty ? [] : [torrent.label])).joined(separator: " · "),
                    detailTone: torrent.phase == .failed ? .danger : .secondary)
         },
         DataColumn("size", t("Size"), width: 84, trailing: true, yield: 2) { .text($0.size > 0 ? Format.bytes($0.size) : "") },
         DataColumn("progress", t("Progress"), width: 178) { .meter($0.progress, Format.percent($0.progress), $0.remaining.map(Format.duration) ?? "", $0.barTone) },
         DataColumn("down", t("Speed"), width: 118, trailing: true) { .flow(down: $0.down > 0 ? Format.speed($0.down) : "", up: $0.up > 0 ? Format.speed($0.up) : "") },
         DataColumn("peers", t("Peers"), width: 82, trailing: true, yield: 4) { .text($0.peers > 0 ? "\($0.seeds) / \($0.peers - $0.seeds)" : "") },
         DataColumn("ratio", t("Ratio"), width: 68, trailing: true, yield: 3) { .text(Format.decimal($0.ratio)) },
         DataColumn("added", t("Added"), width: 182, trailing: true, yield: 5) { .text(Format.date($0.added)) }]
    }

    private var compactColumns: [DataColumn<Torrent>] {
        [DataColumn("name", t("Name"), width: 300, min: 222, flexible: true) { .symbol($0.phase == .failed ? "exclamationmark.triangle.fill" : $0.hasMetadata ? "square.stack.3d.down.right" : "link", $0.tileColor, title: $0.name) },
         DataColumn("size", t("Size"), width: 78, trailing: true, yield: 2) { .text($0.size > 0 ? Format.bytes($0.size) : "") },
         DataColumn("progress", t("Progress"), width: 126) { .progress($0.progress, Format.percent($0.progress), $0.barTone) },
         DataColumn("status", t("State"), width: 136) { .status($0.statusSymbol, $0.statusText, $0.tone) },
         DataColumn("down", t("Download"), width: 94, trailing: true) { .text($0.down > 0 ? Format.speed(Double($0.down)) : "", .text) },
         DataColumn("up", t("Upload"), width: 94, trailing: true) { .text($0.up > 0 ? Format.speed(Double($0.up)) : "", .text) },
         DataColumn("remaining", t("Time left"), width: 84, trailing: true, yield: 1) { .text($0.remaining.map(Format.duration) ?? "") },
         DataColumn("ratio", t("Ratio"), width: 60, trailing: true, yield: 4) { .text(Format.decimal($0.ratio)) },
         DataColumn("peers", t("Peers"), width: 78, trailing: true, yield: 5) { .text($0.peers > 0 ? "\($0.seeds) / \($0.peers - $0.seeds)" : "") },
         DataColumn("label", t("Label"), width: 96, yield: 6) { .text($0.label) },
         DataColumn("added", t("Added"), width: 182, yield: 7) { .text(Format.date($0.added)) }]
    }

    private var actions: RowActions<Torrent> {
        var actions = RowActions<Torrent>()
        actions.open = { model.open($0) }
        actions.preview = { model.toggle($0) }
        actions.delete = { model.sheet = .remove($0) }
        actions.menu = { TorrentMenu.items(model, $0) }
        return actions
    }

    private func divider(_ available: Double) -> some View {
        Theme.line.frame(height: 1)
            .overlay {
                Color.clear.frame(height: 9).contentShape(.rect)
                    .pointerStyle(.rowResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { dragged = min(max(height - $0.translation.height, 180), available - 160) }
                        .onEnded { _ in height = dragged ?? height; dragged = nil })
            }
            .zIndex(1)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Text(summary)
            Spacer()
            if let stats = model.stats, model.canUseNetwork {
                Label(stats.isReachable ? t("Port open") : t("Port not confirmed"), systemImage: stats.isReachable ? "checkmark.circle" : "questionmark.circle")
                    .help(stats.isReachable ? t("Other peers can reach you") : t("Nobody has come in yet through port \(String(stats.port))"))
                if model.preferences.usesDHT { Text("DHT · \(Count.nodes(stats.dhtNodes))") }
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(Theme.secondary)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var summary: String {
        let selected = model.selected, list = selected.isEmpty ? model.rows : selected
        let size = list.reduce(0) { $0 + $1.size }
        return (selected.isEmpty ? Count.torrents(list.count) : t("\(selected.count) of \(Count.torrents(model.rows.count))")) + (size > 0 ? " · \(Format.bytes(UInt64(size)))" : "")
    }
}

extension Torrent {
    var tileColor: NSColor { tone == .tertiary ? Theme.NS.secondary : tone.color }
    var barTone: Tone { phase == .failed ? .danger : isFinished ? .success : [.paused, .queued].contains(phase) ? .tertiary : .accent }
}

@MainActor enum TorrentMenu {
    static func items(_ model: AppModel, _ list: [Torrent]) -> [TableMenuItem] {
        guard let first = list.first else {
            return [TableMenuItem(t("Add a file…"), "plus") { model.chooseFiles() }, TableMenuItem(t("Paste a link"), "link") { model.paste() }]
        }
        let isSingle = list.count == 1
        var items: [TableMenuItem] = []
        if list.contains(where: \.canPause) { items.append(TableMenuItem(t("Pause"), "pause") { model.pause(list) }) }
        if list.contains(where: { !$0.canPause }) { items.append(TableMenuItem(t("Resume"), "play") { model.resume(list) }) }
        if list.contains(where: { !$0.isForced }) { items.append(TableMenuItem(t("Skip the queue"), "forward") { model.resume(list, ignoringQueue: true) }) }
        if isSingle, first.hasMetadata { items.append(TableMenuItem(t("Play"), "play.rectangle") { model.play(first) }) }
        items += [
            TableMenuItem(t("Show in the Finder"), "folder") { model.reveal(list) },
            .separator,
            TableMenuItem(t("Label"), "tag", children: [TableMenuItem(t("None"), on: list.allSatisfy(\.label.isEmpty)) { model.setLabel("", list) }]
                + model.library.labels.map { label in TableMenuItem(label.name, on: list.allSatisfy { $0.label == label.name }) { model.setLabel(label.name, list) } }
                + [.separator, TableMenuItem(t("New…")) { model.sheet = .label(list) }]),
            TableMenuItem(t("Queue"), "list.number", children: [
                TableMenuItem(t("First")) { model.moveInQueue(list, to: .top) }, TableMenuItem(t("Up")) { model.moveInQueue(list, to: .up) },
                TableMenuItem(t("Down")) { model.moveInQueue(list, to: .down) }, TableMenuItem(t("Last")) { model.moveInQueue(list, to: .bottom) }]),
            TableMenuItem(t("Speed and ratio limits…"), "gauge.with.dots.needle.33percent") { model.sheet = .limits(list) },
            TableMenuItem(t("Download in order"), "text.line.first.and.arrowtriangle.forward", on: list.allSatisfy(\.isSequential)) { model.setSequential(!list.allSatisfy(\.isSequential), list) },
        ]
        if list.allSatisfy(\.isFinished) {
            items.append(TableMenuItem(t("Super seeding"), "leaf", on: list.allSatisfy(\.isSuperSeeding)) { model.setSuperSeeding(!list.allSatisfy(\.isSuperSeeding), list) })
        }
        items += [
            .separator,
            TableMenuItem(t("Move to…"), "arrow.right.doc.on.clipboard") { model.move(list) },
            TableMenuItem(t("Check the files"), "doc.text.magnifyingglass") { model.recheck(list) },
            TableMenuItem(t("Look for more peers"), "antenna.radiowaves.left.and.right") { model.reannounce(list) },
            .separator,
            TableMenuItem(t("Copy magnet link"), "link") { model.copyMagnet(list) },
        ]
        if isSingle {
            items.append(TableMenuItem(t("Save the .torrent file…"), "square.and.arrow.down") { model.exportTorrent(first) })
            items.append(TableMenuItem(t("Trackers…"), "server.rack") { model.sheet = .trackers(first) })
        }
        items += [.separator, TableMenuItem(t("Remove…"), "trash", destructive: true) { model.sheet = .remove(list) }]
        return items
    }
}

extension Notification.Name { static let focusSearch = Notification.Name("focusSearch") }
