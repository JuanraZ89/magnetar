import MagnetarUI
import SwiftUI

struct OverviewPage: View {
    let model: AppModel
    @State private var window = 300.0

    var body: some View {
        if model.torrents.isEmpty { Welcome(model: model) } else {
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Hero(model: model, height: min(max(area.size.height * 0.45, 300), 440))
                        VStack(alignment: .leading, spacing: 28) {
                            tiles
                            let busy = busy
                            if !busy.isEmpty {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 12)], spacing: 12) {
                                    ForEach(Array(busy.enumerated()), id: \.element.id) { place, torrent in BusyCard(model: model, torrent: torrent).arrives(place) }
                                }
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Text(t("Speed")).display(16).foregroundStyle(Theme.text)
                                    Spacer()
                                    Segments(t("Time"), $window, [(300, "5 min", nil), (1800, "30 min", nil), (7200, "2 h", nil)])
                                }
                                SpeedChart(samples, window: window).frame(height: 230)
                            }
                            .padding(18)
                            .card(radius: 14)
                            facts
                        }
                        .padding(24)
                        .frame(maxWidth: 1120)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// The ones that move, the fastest first.
    private var busy: [Torrent] {
        Array(model.torrents.values.filter { !$0.isFinished && [.downloading, .searching, .metadata, .checking].contains($0.phase) }.sorted { ($0.down, $1.name) > ($1.down, $0.name) }.prefix(4))
    }

    private var tiles: some View {
        HStack(spacing: 12) {
            tile("person.2.fill", t("Peers"), Format.count(model.torrents.values.reduce(0) { $0 + $1.peers }), 0)
            tile("arrow.down.circle.fill", t("Downloaded"), bytes(total.down), 1)
            tile("arrow.up.circle.fill", t("Shared"), bytes(total.up), 2)
            tile("arrow.triangle.2.circlepath", t("Ratio"), total.down > 0 ? Format.decimal(Double(total.up) / Double(total.down), 2) : "—", 3)
        }
    }

    private func tile(_ symbol: String, _ name: String, _ value: String, _ place: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(name, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary).labelStyle(TintedLabel())
            Text(value).display(20).monospacedDigit().foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 14)
        .arrives(place)
        .accessibilityElement(children: .combine)
    }

    private var facts: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                PropertyRow(t("This session")) { Text(t("\(bytes(session.down)) down · \(bytes(session.up)) up")) }
                PropertyRow(t("Network")) { Text(network).lineLimit(1).truncationMode(.middle) }
            }
            VStack(alignment: .leading, spacing: 0) {
                PropertyRow(t("Port")) { Text(model.stats.map { $0.isReachable ? t("\(String($0.port)), open") : t("\(String($0.port)), not confirmed") } ?? "—") }
                PropertyRow("DHT") { Text(model.preferences.usesDHT ? Count.nodes(model.stats?.dhtNodes ?? 0) : t("Off")) }
            }
        }
        .monospacedDigit()
    }

    /// Two hours are seven thousand points; a few hundred draw the same line.
    private var samples: [SpeedSample] {
        let start = (model.history.last?.date ?? Date()).addingTimeInterval(-window), visible = model.history.filter { $0.date >= start }, step = max(1, visible.count / 400)
        guard step > 1 else { return visible }
        return stride(from: 0, to: visible.count, by: step).map { place in
            let group = visible[place..<min(place + step, visible.count)]
            return SpeedSample(date: group.last!.date, down: group.reduce(0) { $0 + $1.down } / Double(group.count), up: group.reduce(0) { $0 + $1.up } / Double(group.count))
        }
    }

    private var session: (down: Int64, up: Int64) { (model.stats?.downloaded ?? 0, model.stats?.uploaded ?? 0) }
    private var total: (down: Int64, up: Int64) { (model.library.downloaded + session.down, model.library.uploaded + session.up) }
    private func bytes(_ value: Int64) -> String { Format.bytes(UInt64(max(0, value))) }

    private var network: String {
        guard let name = model.preferences.usableInterface(model.interfaces) else { return t("Stopped") }
        if name.isEmpty { return t("Any") }
        let address = model.interfaces.first { $0.name == name }?.address ?? ""
        return (model.preferences.network == .vpn ? t("VPN only") + " · \(name)" : t("Only \(name)")) + " · \(address)"
    }
}

enum Count {
    static func torrents(_ count: Int) -> String { t(count, one: "1 torrent", many: "\(count) torrents") }
    static func files(_ count: Int) -> String { t(count, one: "1 file", many: "\(count) files") }
    static func nodes(_ count: Int) -> String { t(count, one: "1 node", many: "\(count) nodes") }
}

private struct TintedLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.foregroundStyle(Theme.accentText).font(.system(size: 12.5))
            configuration.title
        }
    }
}

/// The star, with how fast everything goes over it.
private struct Hero: View {
    let model: AppModel, height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            NightSky(center: UnitPoint(x: 0.66, y: 0.5))
            GeometryReader { area in
                MagnetarStar(down: Double(model.down), up: Double(model.up), isRunning: !model.isSuspended).frame(width: area.size.width * 1.1).offset(x: area.size.width * 0.12)
            }
            // The figures are read over the calm side of the sky.
            LinearGradient(colors: [Color(red: 0.024, green: 0.031, blue: 0.075).opacity(0.80), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.52, y: 0.5))
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                figure("arrow.down", t("Download"), Double(model.down), 58, Theme.glow, model.preferences.isSlow ? model.preferences.slowDownload : model.preferences.downloadLimit)
                figure("arrow.up", t("Upload"), Double(model.up), 32, Theme.counter, model.preferences.isSlow ? model.preferences.slowUpload : model.preferences.uploadLimit).padding(.top, 18)
                Text(summary).font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.top, 20)
            }
            .padding(28)
            HStack(spacing: 6) {
                Spacer()
                IconButton("tortoise", model.preferences.isSlow ? t("Leave slow mode") : t("Slow mode"), isOn: model.preferences.isSlow) { model.preferences.isSlow.toggle() }
                IconButton(model.isSuspended ? "play.fill" : "pause.fill", model.isSuspended ? t("Resume everything") : t("Pause everything"), isOn: model.isSuspended) { model.toggleSuspended() }
                Button { model.chooseFiles() } label: { Label(t("Add"), systemImage: "plus") }.buttonStyle(.action(.primary)).padding(.leading, 6)
            }
            .padding(.horizontal, 14)
            .frame(height: titleBarHeight)
        }
        .frame(height: height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    private func figure(_ symbol: String, _ name: String, _ value: Double, _ size: CGFloat, _ tint: Color, _ limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary)
                if limit > 0 { Text(t("limit \(Format.speed(limit * 1000))")).font(.system(size: 12)).foregroundStyle(Theme.tertiary) }
            }
            BigSpeed(value, size: size)
        }
    }

    private var summary: String {
        let parts = [(Filter.downloading, t("downloading")), (.seeding, t("seeding")), (.failed, t("with errors"))].compactMap { filter, name in model.counts[filter].flatMap { $0 > 0 ? "\($0) \(name)" : nil } }
        return parts.isEmpty ? t("Nothing moving") : parts.joined(separator: " · ")
    }
}

/// One of the torrents that are arriving.
private struct BusyCard: View {
    let model: AppModel, torrent: Torrent
    @State private var isHovered = false

    var body: some View {
        Button {
            model.filter = .all
            model.page = .torrents
            model.selection = [torrent.id]
        } label: {
            HStack(spacing: 14) {
                Ring(torrent.progress, tint: Color(nsColor: torrent.tone == .tertiary ? Theme.NS.secondary : torrent.tone == .accent ? NSColor(Theme.glow) : torrent.tone.color), width: 5) {
                    Text(Format.percent(torrent.progress).replacing(" ", with: "\u{2009}")).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 7)
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 5) {
                    Text(torrent.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 10) {
                        if torrent.down > 0 { Label(Format.speed(torrent.down), systemImage: "arrow.down").foregroundStyle(Theme.accentText) } else { Text(torrent.statusText) }
                        if let remaining = torrent.remaining { Text(t("\(Format.duration(remaining)) left")) }
                    }
                    .labelStyle(TightLabel())
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .card(radius: 14, isLit: isHovered)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon.font(.system(size: 9.5, weight: .bold)); configuration.title } }
}

/// The first thing anybody sees: the star, and how to begin.
struct Welcome: View {
    let model: AppModel

    var body: some View {
        ZStack {
            NightSky(center: UnitPoint(x: 0.5, y: 0.40))
            GeometryReader { area in
                // A little activity, to show what it does.
                MagnetarStar(down: 4e6, up: 8e5, size: 0.072).frame(height: area.size.height).offset(y: -area.size.height * 0.10)
            }
            VStack(spacing: 18) {
                Spacer()
                Text(t("Drop a torrent or a magnet link here")).display(24).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button(t("Choose a file…")) { model.chooseFiles() }.buttonStyle(.action(.primary, large: true))
                    Button(t("Paste a link…")) { model.sheet = .link }.buttonStyle(.action(large: true))
                }
            }
            .padding(.bottom, 64)
            .padding(.horizontal, 24)
        }
        .environment(\.colorScheme, .dark)
    }
}
