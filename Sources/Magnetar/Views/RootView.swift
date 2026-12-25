import MagnetarUI
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Bindable var model: AppModel
    @State private var isTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model).frame(width: 236)
            VStack(spacing: 0) {
                if let problem = model.problem { Banner(text: problem, symbol: "network.slash") }
                if model.isSuspended { Banner(text: t("Everything is paused"), symbol: "pause.fill", action: (t("Resume"), { model.toggleSuspended() })) }
                switch model.page {
                case .overview: OverviewPage(model: model)
                case .torrents: TorrentsPage(model: model)
                case .feeds: FeedsPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panel()
            .padding([.top, .trailing, .bottom], 8)
        }
        .background { Backdrop(energy: Self.energy(model.down + model.up)) }
        .overlay { if isTargeted { DropVeil().transition(.opacity) } }
        .animation(Theme.quick, value: isTargeted)
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isTargeted) { providers in
            for provider in providers {
                if provider.canLoadObject(ofClass: URL.self) {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.open([url]) } } }
                } else {
                    _ = provider.loadObject(ofClass: String.self) { text, _ in if let text { Task { @MainActor in model.add(text: text) } } }
                }
            }
            return true
        }
        .toast($model.toast)
        .tint(Theme.accentFill)
        .sheet(item: $model.sheet) { SheetView(model: model, sheet: $0).tint(Theme.accentFill) }
    }

    /// 0 at rest, 1 from about 50 MB/s.
    static func energy(_ speed: Int) -> Double { min(1, log10(1 + Double(speed) / 1e5) / 2.7) }
}

/// What covers the window while something is held over it.
private struct DropVeil: View {
    var body: some View {
        ZStack {
            Theme.backdrop.opacity(0.72)
            VStack(spacing: 14) {
                Image(systemName: "arrow.down").font(.system(size: 30, weight: .semibold)).foregroundStyle(Theme.accentText).glow(Theme.glow, radius: 16, 0.9)
                Text(t("Drop it to add it")).display(22).foregroundStyle(Theme.text)
            }
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.glow, lineWidth: 2).glow(Theme.glow, radius: 18, 0.8).padding(10)
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

private struct Banner: View {
    let text: String, symbol: String, action: (title: String, run: () -> Void)?
    init(text: String, symbol: String, action: (title: String, run: () -> Void)? = nil) { (self.text, self.symbol, self.action) = (text, symbol, action) }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.warning)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
            Spacer()
            if let action { Button(action.title, action: action.run).buttonStyle(.action(.ghost)) }
        }
        .padding(.horizontal, 18)
        .frame(height: 42)
        .background(Theme.warning.opacity(0.13))
        .overlay(alignment: .bottom) { Theme.warning.opacity(0.25).frame(height: 1) }
    }
}

struct Sidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: titleBarHeight - 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    SidebarRow("sparkle", t("Overview"), isSelected: model.page == .overview) { model.page = .overview }
                        .padding(.bottom, 10)
                    ForEach(Filter.main, id: \.self) { row($0) }
                    if model.counts[.failed, default: 0] > 0 { row(.failed, tint: Theme.danger) }
                    if !model.library.labels.isEmpty {
                        SidebarLabel(t("Labels"))
                        ForEach(model.library.labels) { label in
                            row(.label(label.name)).contextMenu {
                                Button(t("Change…")) { model.sheet = .renameLabel(label) }
                                Button(t("Remove the label")) { model.removeLabel(label) }
                            }
                        }
                        if model.counts[.unlabelled, default: 0] > 0 { row(.unlabelled) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            SpeedCard(model: model).padding(.horizontal, 10)
            VStack(spacing: 2) {
                UpdateRow()
                SidebarRow("dot.radiowaves.up.forward", t("Feeds"), isSelected: model.page == .feeds) { model.page = .feeds } trailing: {
                    if !model.feedErrors.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning) }
                }
                SidebarRow("gearshape", t("Settings"), isSelected: model.page == .settings) { model.page = .settings }
            }
            .padding(10)
        }
    }

    private func row(_ filter: Filter, tint: Color? = nil) -> some View {
        SidebarRow(filter.symbol, filter.title, tint: tint, isSelected: model.page == .torrents && model.filter == filter) {
            model.page = .torrents
            model.filter = filter
        } trailing: {
            if let count = model.counts[filter], count > 0 { Text(Format.count(count)) }
        }
    }
}

/// Speed right now, always in sight. It opens the page with everything else about it.
private struct SpeedCard: View {
    let model: AppModel
    @State private var isHovered = false

    var body: some View {
        Button { model.page = .overview } label: {
            VStack(alignment: .leading, spacing: 9) {
                Sparkline(model.history.suffix(90).map(\.down)).frame(height: 34)
                HStack(spacing: 10) {
                    speed("arrow.down", model.down, model.preferences.isSlow ? model.preferences.slowDownload : model.preferences.downloadLimit, SpeedChart.down, t("Download"))
                    speed("arrow.up", model.up, model.preferences.isSlow ? model.preferences.slowUpload : model.preferences.uploadLimit, SpeedChart.up, t("Upload"))
                }
            }
            .padding(11)
            .card(isLit: isHovered)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .onHover { isHovered = $0 }
        .animation(Theme.quick, value: isHovered)
    }

    private func speed(_ symbol: String, _ value: Int, _ limit: Int, _ tint: Color, _ name: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            Text(Format.speed(value)).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(limit > 0 ? t("\(name), with a limit of \(Format.speed(limit * 1000))") : name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(name)
    }
}
