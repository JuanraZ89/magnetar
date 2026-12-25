import MagnetarUI
import SwiftUI
import UniformTypeIdentifiers

struct SettingsPage: View {
    @Bindable var model: AppModel
    @State private var password = ""
    @State private var blocklist = ""
    @State private var isDefault = false
    @State private var clients: [OtherClient]?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(t("Settings"))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsSection(t("Look"), "paintpalette") { LookSettings() }
                    downloads
                    speed
                    sharing
                    network
                    proxy
                    program
                    importing
                    UpdateSettings()
                }
                .frame(maxWidth: 680)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            blocklist = model.preferences.blocklist
            if !model.isDemo { password = model.preferences.proxyUser.isEmpty ? "" : ProxyPassword.read(); isDefault = DefaultApp.isMagnetar }
        }
    }

    private var downloads: some View {
        SettingsSection(t("Downloads"), "arrow.down.circle") {
            SettingRow(t("Folder")) { FolderButton(model, model.preferences.downloadFolder) { model.preferences.downloadFolder = $0 } }
            optionalFolder(t("Folder for unfinished downloads"), t("Once complete, they move to the usual one"), \.incompleteFolder)
            optionalFolder(t("Watched folder"), t("Adds the .torrent files that turn up in it"), \.watchFolder)
            toggle(t("Ask when adding"), t("To choose the files and the folder"), \.asksBeforeAdding)
        }
    }

    private var speed: some View {
        SettingsSection(t("Speed"), "gauge.with.dots.needle.67percent") {
            SettingRow(t("Download limit")) { LimitField(t("Download limit"), $model.preferences.downloadLimit) }
            SettingRow(t("Upload limit")) { LimitField(t("Upload limit"), $model.preferences.uploadLimit) }
            SettingRow(t("Slow mode"), detail: t("Download and upload while it is on")) {
                HStack(spacing: 10) { LimitField(t("Download in slow mode"), $model.preferences.slowDownload); LimitField(t("Upload in slow mode"), $model.preferences.slowUpload) }
            }
            toggle(t("Slow mode on a schedule"), nil, \.schedule.isOn)
            if model.preferences.schedule.isOn {
                SettingRow(t("Hours")) {
                    HStack(spacing: 8) {
                        time(t("From"), $model.preferences.schedule.from)
                        Text(t("to")).foregroundStyle(Theme.secondary)
                        time(t("Until"), $model.preferences.schedule.to)
                    }
                }
                SettingRow(t("Days")) {
                    HStack(spacing: 4) {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                            let calendar = calendar, name = calendar.veryShortStandaloneWeekdaySymbols[day - 1], isOn = model.preferences.schedule.days.contains(day)
                            Button(name) { if isOn { model.preferences.schedule.days.remove(day) } else { model.preferences.schedule.days.insert(day) } }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(isOn ? Theme.onAccent : Theme.secondary)
                                .frame(width: 26, height: 26).background(isOn ? Theme.accentFill : Theme.hover, in: .circle)
                                .accessibilityLabel(calendar.weekdaySymbols[day - 1]).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }

    private var sharing: some View {
        SettingsSection(t("Queue and sharing"), "list.number") {
            toggle(t("Use a queue"), t("The rest wait for their turn. The ones that do not move do not count."), \.queues)
            if model.preferences.queues {
                SettingRow(t("Downloading at once")) { number(t("Downloading at once"), $model.preferences.activeDownloads, 1...200) }
                SettingRow(t("Seeding at once")) { number(t("Seeding at once"), $model.preferences.activeSeeds, 0...500) }
            }
            SettingRow(t("Stop seeding at a ratio")) {
                HStack(spacing: 10) {
                    if model.preferences.stopsAtRatio {
                        Picker(t("Ratio"), selection: $model.preferences.ratioLimit) { ForEach([0.5, 1, 1.5, 2, 3, 5, 10], id: \.self) { Text(Format.plain($0)).tag($0) } }.fixedSize()
                    }
                    Toggle(t("Stop seeding at a ratio"), isOn: $model.preferences.stopsAtRatio).toggleStyle(.switch)
                }
            }
            SettingRow(t("Stop seeding after a while")) {
                HStack(spacing: 10) {
                    if model.preferences.stopsAfterTime {
                        Picker(t("Time"), selection: $model.preferences.hourLimit) { ForEach([1, 6, 24, 72, 168, 336, 720], id: \.self) { Text($0 < 24 ? "\($0) h" : t($0 / 24, one: "1 day", many: "\($0 / 24) days")).tag($0) } }.fixedSize()
                    }
                    Toggle(t("Stop seeding after a while"), isOn: $model.preferences.stopsAfterTime).toggleStyle(.switch)
                }
            }
        }
    }

    private var network: some View {
        SettingsSection(t("Network"), "network") {
            SettingRow(t("Use"), detail: model.preferences.network == .any ? nil : t("If it drops, everything stops until it is back")) {
                Picker(t("Use"), selection: $model.preferences.network) {
                    Text(t("Any network")).tag(Preferences.Network.any)
                    Text(t("Only the VPN")).tag(Preferences.Network.vpn)
                    Divider()
                    ForEach(model.interfaces) { Text(t("Only \($0.name)") + " (\($0.address))").tag(Preferences.Network.interface($0.name)) }
                    if case .interface(let name) = model.preferences.network, !model.interfaces.contains(where: { $0.name == name }) { Text(t("Only \(name) (not there)")).tag(model.preferences.network) }
                }
                .fixedSize()
            }
            SettingRow(t("Port")) {
                HStack(spacing: 8) {
                    number(t("Port"), $model.preferences.port, 1024...65_535)
                    IconButton("dice", t("Another at random")) { model.preferences.port = Int.random(in: 49_160...65_000) }
                }
            }
            toggle(t("Open the port in the router"), t("With UPnP or NAT-PMP"), \.usesPortMapping)
            SettingRow(t("Encryption")) {
                Picker(t("Encryption"), selection: $model.preferences.encryption) {
                    Text(t("When possible")).tag(Preferences.Encryption.allowed)
                    Text(t("Always")).tag(Preferences.Encryption.required)
                    Text(t("Never")).tag(Preferences.Encryption.off)
                }
                .fixedSize()
            }
            toggle(t("Find peers without a tracker (DHT)"), nil, \.usesDHT)
            toggle(t("Find peers in the home network"), nil, \.usesLocalDiscovery)
            toggle(t("Anonymous mode"), t("Does not say which program you use. Some private trackers do not allow it."), \.isAnonymous)
            SettingRow(t("Connections at most")) { number(t("Connections at most"), $model.preferences.maxConnections, 20...5000) }
            SettingRow(t("Block list"), detail: t("A file or an address, .dat or .p2p, also compressed")) {
                HStack(spacing: 6) {
                    TextInput(t("None"), text: $blocklist).frame(width: 200).onSubmit { model.loadBlocklist(blocklist) }
                    Button(t("Load")) { model.loadBlocklist(blocklist) }.buttonStyle(.action()).disabled(blocklist == model.preferences.blocklist && blocklist.isEmpty)
                }
            }
        }
    }

    private var proxy: some View {
        SettingsSection("Proxy", "point.3.connected.trianglepath.dotted") {
            SettingRow(t("Kind")) {
                Picker(t("Kind"), selection: $model.preferences.proxy) {
                    Text(t("None")).tag(Preferences.Proxy.none)
                    Text("SOCKS5").tag(Preferences.Proxy.socks5)
                    Text("HTTP").tag(Preferences.Proxy.http)
                }
                .fixedSize()
            }
            if model.preferences.proxy != .none {
                SettingRow(t("Server")) {
                    HStack(spacing: 6) { TextInput(t("Server"), text: $model.preferences.proxyHost).frame(width: 200); number(t("Proxy port"), $model.preferences.proxyPort, 1...65_535) }
                }
                SettingRow(t("User")) { TextInput(t("Optional"), text: $model.preferences.proxyUser).frame(width: 200) }
                SettingRow(t("Password"), detail: t("Kept in the Keychain")) {
                    SecureField(t("Optional"), text: $password).textFieldStyle(.plain).padding(.horizontal, 9).frame(width: 200, height: 30)
                        .field()
                        .onSubmit { ProxyPassword.write(password); model.applySettings() }
                }
            }
        }
    }

    private var program: some View {
        SettingsSection(t("Program"), "macwindow") {
            SettingRow(t("Open magnet links and .torrent files with Magnetar")) {
                if isDefault { Label(t("Done"), systemImage: "checkmark").font(.system(size: 13)).foregroundStyle(Theme.success) } else {
                    Button(t("Use Magnetar")) { Task { isDefault = await DefaultApp.setMagnetar(); if !isDefault { model.toast = Toast(t("macOS did not let it change"), isError: true) } } }.buttonStyle(.action())
                }
            }
            SettingRow(t("Play with")) {
                Picker(t("Play with"), selection: $model.preferences.player) {
                    Text(t("The best there is")).tag("")
                    ForEach(Player.installed, id: \.id) { Text($0.name).tag($0.id) }
                    Text(t("Magnetar, if it can")).tag(Player.builtIn)
                }
                .fixedSize()
            }
            toggle(t("Say so when one finishes"), nil, \.notifies)
            toggle(t("Keep the Mac awake while downloading"), nil, \.keepsAwake)
            toggle(t("Show in the menu bar"), nil, \.showsMenuBar)
        }
    }

    private var importing: some View {
        SettingsSection(t("Bring from another program"), "tray.and.arrow.down") {
            if let clients {
                if clients.isEmpty { SettingRow(t("There are no torrents from qBittorrent or Transmission")) { EmptyView() } }
                ForEach(clients) { client in
                    SettingRow(client.name, detail: Count.torrents(client.torrents.count)) { Button(t("Import")) { model.importTorrents(client) }.buttonStyle(.action()) }
                }
            } else {
                SettingRow(t("qBittorrent and Transmission"), detail: t("Keeps folders and progress. It changes nothing in the other program.")) { Button(t("Look for them")) { clients = OtherClient.find() }.buttonStyle(.action()) }
            }
        }
    }

    // MARK: Pieces

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = Lingo.shared.locale
        return calendar
    }

    private func toggle(_ title: String, _ detail: String?, _ path: WritableKeyPath<Preferences, Bool>) -> some View {
        SettingRow(title, detail: detail) { Toggle(title, isOn: Binding { model.preferences[keyPath: path] } set: { model.preferences[keyPath: path] = $0 }).toggleStyle(.switch) }
    }

    private func optionalFolder(_ title: String, _ detail: String, _ path: WritableKeyPath<Preferences, String>) -> some View {
        SettingRow(title, detail: detail) {
            HStack(spacing: 4) {
                FolderButton(model, model.preferences[keyPath: path], placeholder: t("None")) { model.preferences[keyPath: path] = $0 }
                if !model.preferences[keyPath: path].isEmpty { IconButton("xmark", t("Do not use one")) { model.preferences[keyPath: path] = "" } }
            }
        }
    }

    private func number(_ name: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        TextField(name, value: Binding { value.wrappedValue } set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }, format: .number.grouping(.never))
            .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.text)
            .padding(.horizontal, 8).frame(width: 70, height: 26)
            .field()
            .accessibilityLabel(name)
    }

    private func time(_ name: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(name, selection: Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }, displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
    }
}

/// Which program opens magnet links and .torrent files.
@MainActor enum DefaultApp {
    private static let probe = URL(string: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000")!

    static var isMagnetar: Bool { Bundle.main.bundleIdentifier != nil && NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL }

    static func setMagnetar() async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        do { try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "magnet") } catch { return false }
        if let type = UTType(filenameExtension: "torrent") { try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) }
        return isMagnetar
    }
}
