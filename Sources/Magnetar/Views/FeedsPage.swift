import MagnetarUI
import SwiftUI

struct FeedsPage: View {
    @Bindable var model: AppModel
    @State private var chosen: UUID?
    @State private var selection: Set<String> = []
    @State private var sort = TableSort("date", ascending: false)

    private var feed: Feed? { model.library.feeds.first { $0.id == chosen } ?? model.library.feeds.first }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(t("Feeds")) {
                if model.isReadingFeeds { ProgressView().controlSize(.small).padding(.trailing, 6) }
                IconButton("arrow.clockwise", t("Read them now")) { model.readFeeds() }.disabled(model.library.feeds.isEmpty || model.isReadingFeeds)
                Button { model.sheet = .feed(nil) } label: { Label(t("Feed"), systemImage: "plus") }.buttonStyle(.action(.primary)).padding(.leading, 6)
            }
            if let feed {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(model.library.feeds) { item in
                                SidebarRow(model.feedErrors[item.id] != nil ? "exclamationmark.triangle" : item.isAutomatic ? "bolt" : "dot.radiowaves.up.forward", item.title.isEmpty ? item.url : item.title,
                                           tint: model.feedErrors[item.id] != nil ? Theme.warning : nil, isSelected: item.id == feed.id) { chosen = item.id }
                                    .help(model.feedErrors[item.id] ?? item.url)
                                    .contextMenu {
                                        Button(t("Change…")) { model.sheet = .feed(item) }
                                        Button(t("Remove")) { model.removeFeed(item) }
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .frame(width: 230)
                    Theme.line.frame(width: 1)
                    items(feed)
                }
            } else {
                EmptyState("dot.radiowaves.up.forward", t("No feeds"), detail: t("Magnetar reads each RSS feed, and can download by itself what you choose.")) {
                    Button(t("Add a feed…")) { model.sheet = .feed(nil) }.buttonStyle(.action(.primary))
                }
            }
        }
    }

    @ViewBuilder private func items(_ feed: Feed) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: feed.isAutomatic ? "bolt.fill" : "bolt.slash").font(.system(size: 11)).foregroundStyle(feed.isAutomatic ? Theme.accentText : Theme.tertiary)
                Text(rule(feed)).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer()
                Button(t("Change…")) { model.sheet = .feed(feed) }.buttonStyle(.action(.ghost))
                Button(t("Add")) { add(rows(feed).filter { selection.contains($0.id) }, feed) }.buttonStyle(.action()).disabled(selection.isEmpty)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            Theme.line.frame(height: 1)
            if let error = model.feedErrors[feed.id], rows(feed).isEmpty {
                EmptyState("exclamationmark.triangle", error, detail: feed.url) { Button(t("Try again")) { model.readFeeds() }.buttonStyle(.action()) }
            } else {
                DataTable("feed", rows: rows(feed), columns: [
                    DataColumn("title", t("Title"), width: 420, min: 200, flexible: true) { .text($0.title, .text) },
                    DataColumn("size", t("Size"), width: 86, trailing: true, yield: 1) { .text($0.size > 0 ? Format.bytes(UInt64($0.size)) : "") },
                    DataColumn("date", t("Date"), width: 172, yield: 2) { .text(Format.date($0.date)) },
                ], selection: $selection, sort: $sort, actions: actions(feed))
            }
        }
    }

    private func rows(_ feed: Feed) -> [FeedEntry] {
        let sorted = (model.entries[feed.id] ?? []).sorted {
            switch sort.column {
            case "size": $0.size < $1.size
            case "date": ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
            default: $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
        return sort.ascending ? sorted : sorted.reversed()
    }

    private func rule(_ feed: Feed) -> String {
        guard feed.isAutomatic else { return t("Only what you add") }
        return (feed.include.isEmpty ? t("Downloads everything new") : t("Downloads by itself: \(feed.include)")) + (feed.exclude.isEmpty ? "" : " · " + t("without \(feed.exclude)"))
    }

    private func add(_ entries: [FeedEntry], _ feed: Feed) { for entry in entries { model.add(text: entry.link, label: feed.label) } }

    private func actions(_ feed: Feed) -> RowActions<FeedEntry> {
        var actions = RowActions<FeedEntry>()
        actions.open = { add([$0], feed) }
        actions.menu = { rows in
            rows.isEmpty ? [] : [TableMenuItem(t("Add"), "plus") { add(rows, feed) }, TableMenuItem(t("Copy link"), "link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(rows.map(\.link).joined(separator: "\n"), forType: .string)
            }]
        }
        return actions
    }
}
