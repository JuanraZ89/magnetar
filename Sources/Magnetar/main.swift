import AppKit
import MagnetarUI
import SwiftUI
import UserNotifications

Lingo.shared.add(MagnetarUISpanish.table)
Lingo.shared.add(magnetarSpanish)

MainActor.assumeIsolated {
    if let folder = Snapshot.argument("--icon") {
        do { try AppIcon.write(to: URL(fileURLWithPath: folder)) } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
    } else if let output = Snapshot.output {
        let model = AppModel(demo: true)
        Snapshot.run(SnapshotRoot(model: model), to: output, steps: SnapshotScenes.steps(Snapshot.argument("--scene") ?? "list", model))
    } else {
        MagnetarApp.main()
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    static var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.applySaved()
        Updater.shared.present = { isShown in
            guard let model = Self.model else { return }
            if isShown { if model.sheet == nil { model.sheet = .update } } else if case .update = model.sheet { model.sheet = nil }
        }
        Updater.shared.start()
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        // `--library` keeps a trial apart from the real list.
        if let folder = Snapshot.argument("--library") { Self.model?.start(library: Library(folder: URL(fileURLWithPath: folder))) } else { Self.model?.start() }
    }

    func application(_ application: NSApplication, open urls: [URL]) { Self.model?.open(urls) }
    func applicationDidChangeOcclusionState(_ notification: Notification) { Self.model?.setVisible(NSApp.occlusionState.contains(.visible)) }
    func applicationDidBecomeActive(_ notification: Notification) { Self.model?.setVisible(true) }

    /// Downloads go on with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model, model.engine != nil else { return .terminateNow }
        Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["id"] as? String, let torrent = Self.model?.torrents[id] { Self.model?.reveal([torrent]) }
        // With the window closed, opening the app again brings it back.
        if response.notification.request.content.userInfo["update"] != nil { NSWorkspace.shared.open(Bundle.main.bundleURL); Updater.shared.check() }
        done()
    }
}

struct MagnetarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Magnetar", id: "main") {
            RootView(model: model).frame(minWidth: 940, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 840)
        .commands {
            CommandGroup(after: .appInfo) { Button(t("Look for updates…")) { Updater.shared.check() }.disabled(!Updater.shared.isAvailable) }
            CommandGroup(replacing: .newItem) {
                Button(t("Add a file…")) { model.chooseFiles() }.keyboardShortcut("o")
                Button(t("Add links…")) { model.sheet = .link }.keyboardShortcut("u")
                Button(t("Create a torrent…")) { model.sheet = .create }.keyboardShortcut("n")
            }
            CommandGroup(after: .pasteboard) {
                Button(t("Add what is copied")) { model.paste() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button(t("Search")) { model.page = .torrents; NotificationCenter.default.post(name: .focusSearch, object: nil) }.keyboardShortcut("f")
            }
            CommandGroup(replacing: .appSettings) { Button(t("Settings…")) { model.page = .settings }.keyboardShortcut(",") }
            CommandGroup(before: .toolbar) {
                Button(t("Overview")) { model.page = .overview }.keyboardShortcut("0")
                ForEach(Array(Filter.main.enumerated()), id: \.offset) { place, filter in
                    Button(filter.title) { model.page = .torrents; model.filter = filter }.keyboardShortcut(KeyEquivalent(Character("\(place + 1)")))
                }
                Divider()
                Button(t("Feeds")) { model.page = .feeds }.keyboardShortcut("6")
                Button(model.showsInspector ? t("Hide the details") : t("Show the details")) { model.showsInspector.toggle() }.keyboardShortcut("i")
                Button(model.isCompact ? t("Comfortable rows") : t("Compact rows")) { model.isCompact.toggle() }
                Divider()
            }
            CommandMenu("Torrent") {
                let list = model.selected
                Button(list.contains(where: \.canPause) ? t("Pause") : t("Resume")) { model.toggle(list) }.keyboardShortcut("p").disabled(list.isEmpty)
                Button(t("Play")) { if let torrent = model.focused { model.play(torrent) } }.keyboardShortcut(.return).disabled(model.focused?.hasMetadata != true)
                Button(t("Show in the Finder")) { model.reveal(list) }.keyboardShortcut("r").disabled(list.isEmpty)
                Button(t("Copy magnet link")) { model.copyMagnet(list) }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(list.isEmpty)
                Divider()
                Button(t("Up in the queue")) { model.moveInQueue(list, to: .up) }.keyboardShortcut(.upArrow).disabled(list.isEmpty)
                Button(t("Down in the queue")) { model.moveInQueue(list, to: .down) }.keyboardShortcut(.downArrow).disabled(list.isEmpty)
                Divider()
                Button(t("Remove…")) { model.sheet = .remove(list) }.keyboardShortcut(.delete).disabled(list.isEmpty)
                Divider()
                Button(model.isSuspended ? t("Resume everything") : t("Pause everything")) { model.toggleSuspended() }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button(model.preferences.isSlow ? t("Leave slow mode") : t("Slow mode")) { model.preferences.isSlow.toggle() }.keyboardShortcut("l")
            }
        }

        MenuBarExtra(isInserted: $model.preferences.showsMenuBar) { MenuBarContent(model: model) } label: {
            Image(systemName: model.isSuspended ? "pause.circle" : "arrow.down.circle")
            if model.down > 0 { Text(Format.speed(Double(model.down))) }
        }
    }
}

private struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(t("Download \(Format.speed(model.down)), upload \(Format.speed(model.up))"))
        Divider()
        ForEach(model.torrents.values.filter { $0.phase == .downloading }.sorted { $0.down > $1.down }.prefix(5)) { torrent in Text("\(Format.percent(torrent.progress))  \(torrent.name)") }
        Divider()
        Button(t("Add what is copied")) { show(); model.paste() }
        Button(model.isSuspended ? t("Resume everything") : t("Pause everything")) { model.toggleSuspended() }
        Button(model.preferences.isSlow ? t("Leave slow mode") : t("Slow mode")) { model.preferences.isSlow.toggle() }
        Divider()
        Button(t("Open Magnetar")) { show() }
        Button(t("Quit")) { NSApp.terminate(nil) }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

/// Hidden windows do not present sheets, so the picture gets them on top.
private struct SnapshotRoot: View {
    let model: AppModel
    var body: some View {
        ZStack {
            RootView(model: model)
            if let sheet = model.sheet {
                Color.black.opacity(0.45).ignoresSafeArea()
                SheetView(model: model, sheet: sheet).clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

/// Screens to draw with `--snapshot`.
@MainActor enum SnapshotScenes {
    static func steps(_ name: String, _ model: AppModel) -> [() -> Void] {
        if name == "empty" { return [{}] }
        let start: () -> Void = { model.showsInspector = true; model.isCompact = false; model.page = .torrents; DemoContent.fill(model) }
        func select(_ place: String, _ tab: AppModel.Tab) -> [() -> Void] { [start, { model.tab = tab; model.selection = [model.rows.first { $0.name.contains(place) }!.id] }] }
        switch name {
        case "files": return select("Blender", .files)
        case "peers": return select("ubuntu", .peers)
        case "trackers": return select("ubuntu", .trackers)
        case "speed": return select("ubuntu", .speed)
        case "list": return [start, { model.showsInspector = false; model.selection = Set(model.rows.prefix(2).map(\.id)) }]
        case "overview": return [start, { model.page = .overview }]
        case "compact": return [start, { model.showsInspector = false; model.isCompact = true }]
        case "feeds": return [start, { model.page = .feeds }]
        case "settings": return [start, { model.page = .settings }]
        case "add": return [start, { if let draft = DemoContent.draft() { model.show(draft) } }]
        case "link": return [start, { model.sheet = .link }]
        case "create": return [start, { model.sheet = .create }]
        case "feed": return [start, { model.sheet = .feed(model.library.feeds[0]) }]
        case "remove": return [start, { model.sheet = .remove([model.rows[0]]) }]
        case "update": return [start, { model.page = .overview; Updater.shared.pretend(.found, DemoContent.release); model.sheet = .update }]
        case "limits": return [start, { model.sheet = .limits([model.rows[0]]) }]
        default: return select("ubuntu", .general)
        }
    }
}
