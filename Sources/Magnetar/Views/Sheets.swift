import MagnetarUI
import SwiftUI
import TorrentBridge
import UniformTypeIdentifiers

struct SheetView: View {
    let model: AppModel, sheet: AppModel.Sheet

    var body: some View {
        switch sheet {
        case .update: UpdateSheet()
        case .add: if let draft = model.drafts.first { AddSheet(model: model, draft: draft).id(draft.id) }
        case .link: LinkSheet(model: model)
        case .create: CreateSheet(model: model)
        case .remove(let list): RemoveSheet(model: model, list: list)
        case .label(let list): LabelSheet(model: model, list: list, label: nil)
        case .renameLabel(let label): LabelSheet(model: model, list: [], label: label)
        case .limits(let list): LimitsSheet(model: model, list: list)
        case .trackers(let torrent): TrackersSheet(model: model, torrent: torrent)
        case .feed(let feed): FeedSheet(model: model, feed: feed)
        }
    }
}

/// A folder, with a button to choose another.
struct FolderButton: View {
    let model: AppModel, path: String, placeholder: String, choose: (String) -> Void
    init(_ model: AppModel, _ path: String, placeholder: String? = nil, choose: @escaping (String) -> Void) { (self.model, self.path, self.placeholder, self.choose) = (model, path, placeholder ?? t("Choose…"), choose) }

    var body: some View {
        Button { model.chooseFolder(t("Choose"), path, choose) } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(Theme.secondary)
                Text(path.isEmpty ? placeholder : (path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
            }
        }
        .buttonStyle(.action())
        .help(path)
    }
}

private struct AddSheet: View {
    let model: AppModel
    @Bindable var draft: Draft

    private var free: Int64? {
        // The folder may not exist yet: the closest one that does tells the same.
        var url = URL(fileURLWithPath: draft.folder)
        while url.path != "/", !FileManager.default.fileExists(atPath: url.path) { url.deleteLastPathComponent() }
        return try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(draft.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2).textSelection(.enabled)
                VStack(alignment: .leading, spacing: 0) {
                    PropertyRow(t("Folder")) { FolderButton(model, draft.folder) { draft.folder = $0 } }
                    if !model.library.labels.isEmpty {
                        PropertyRow(t("Label")) {
                            Picker(t("Label"), selection: Binding { draft.label } set: { model.setLabel($0, of: draft) }) {
                                Text(t("None")).tag("")
                                ForEach(model.library.labels) { Text($0.name).tag($0.name) }
                            }
                            .labelsHidden().fixedSize()
                        }
                    }
                    PropertyRow(t("Size")) { size }
                    if !draft.source.comment.isEmpty { PropertyRow(t("Comment")) { Text(draft.source.comment).lineLimit(2).textSelection(.enabled) } }
                }
            }
            .padding(20)
            Theme.line.frame(height: 1)
            if draft.isWaiting {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.canUseNetwork ? t("Asking other peers for the list of files…") : t("No network: the list of files will come later")).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 270)
            } else {
                HStack(spacing: 6) {
                    Text(t("\(draft.tree.wantedCount) of \(Count.files(draft.tree.files.count))")).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary)
                    Spacer()
                    if draft.tree.files.count > 12 {
                        TextField(t("Filter"), text: $draft.tree.search).textFieldStyle(.plain).font(.system(size: 12.5)).padding(.horizontal, 8).frame(width: 150, height: 26).field()
                    }
                    Button(t("All")) { draft.tree.setAll(true) }.buttonStyle(.action(.ghost))
                    Button(t("None")) { draft.tree.setAll(false) }.buttonStyle(.action(.ghost))
                }
                .padding(.leading, 20)
                .padding(.trailing, 10)
                .frame(height: 40)
                Theme.line.frame(height: 1)
                FileTreeView(tree: draft.tree).frame(height: 270 - 41)
            }
            Theme.line.frame(height: 1)
            HStack(spacing: 18) {
                Toggle(t("Start now"), isOn: $draft.startsNow)
                Toggle(t("Download in order"), isOn: $draft.isSequential).help(t("To watch it while it arrives"))
                if !draft.source.isMagnet { Toggle(t("I already have the files"), isOn: $draft.hasFiles).help(t("Checks them in the chosen folder and downloads what is missing")) }
                Spacer()
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 20)
            .frame(height: 44)
            HStack(spacing: 8) {
                if model.drafts.count > 1 {
                    Button(t("Add all \(model.drafts.count)")) { model.confirmAll(like: draft) }.buttonStyle(.action())
                    Button(t("Discard them all")) { model.discardAll() }.buttonStyle(.action(.ghost))
                }
                Spacer()
                Button(t("Cancel")) { model.discard(draft) }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
                Button(t("Add")) { model.confirm(draft) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(!draft.isWaiting && draft.tree.wantedCount == 0)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 660)
        .sheetSurface()
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var size: some View {
        let wanted = draft.tree.wantedSize
        HStack(spacing: 6) {
            Text(draft.isWaiting ? t("Not known yet") : Format.bytes(UInt64(wanted)))
            if let free {
                let isShort = wanted > free
                Text("· " + t("\(Format.bytes(free)) free")).foregroundStyle(isShort ? Theme.danger : Theme.secondary)
                if isShort { Label(t("It does not fit"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) }
            }
        }
        .monospacedDigit()
    }
}

private struct LinkSheet: View {
    let model: AppModel
    @State private var text = ""

    var body: some View {
        Dialog(t("Add links"), width: 520) {
            VStack(alignment: .leading, spacing: 6) {
                TextEditor(text: $text).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).padding(6).frame(height: 120)
                    .field()
                    .accessibilityLabel(t("Links"))
                Text(t("Magnet links, addresses of .torrent files or identifiers, one per line")).font(.system(size: 12))
            }
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
            Button(t("Add")) { model.sheet = nil; model.add(text: text) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(Pasted.parse(text).isEmpty)
        }
    }
}

private struct RemoveSheet: View {
    let model: AppModel, list: [Torrent]

    var body: some View {
        Dialog(t(list.count, one: "Remove “\(list[0].name)”?", many: "Remove \(list.count) torrents?"), width: 480) {
            let done = list.reduce(0) { $0 + $1.done }
            Text(done > 0 ? t("There are \(Format.bytes(done)) on the disk. You can keep them, or send them to the Trash.") : t("Nothing has been downloaded yet."))
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action(.ghost)).keyboardShortcut(.cancelAction)
            Button(t("Remove and trash the files")) { model.sheet = nil; model.remove(list, trashing: true) }.buttonStyle(.action(.danger))
            Button(t("Remove")) { model.sheet = nil; model.remove(list, trashing: false) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        }
    }
}

private struct LabelSheet: View {
    let model: AppModel, list: [Torrent], label: TorrentLabel?
    @State private var name = ""
    @State private var folder = ""

    var body: some View {
        Dialog(label == nil ? t("New label") : t("Change the label")) {
            VStack(alignment: .leading, spacing: 10) {
                TextInput(t("Name"), text: $name)
                if label != nil {
                    HStack {
                        Text(t("Save in"))
                        Spacer()
                        FolderButton(model, folder, placeholder: t("The general folder")) { folder = $0 }
                        if !folder.isEmpty { IconButton("xmark", t("Use the general folder")) { folder = "" } }
                    }
                }
            }
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
            Button(t("Save")) {
                model.sheet = nil
                if let label { model.update(label, name: name, folder: folder) } else { model.setLabel(name, list) }
            }
            .buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(name.allSatisfy(\.isWhitespace))
        }
        .onAppear { name = label?.name ?? ""; folder = label?.folder ?? "" }
    }
}

/// A number of KB/s where nothing written means no limit.
struct LimitField: View {
    let name: String
    @Binding var value: Int
    init(_ name: String, _ value: Binding<Int>) { self.name = name; _value = value }

    var body: some View {
        HStack(spacing: 6) {
            TextField(name, value: Binding<Int?> { value > 0 ? value : nil } set: { value = max(0, $0 ?? 0) }, format: .number, prompt: Text(t("No limit")).foregroundStyle(Theme.tertiary))
                .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.text)
                .padding(.horizontal, 8).frame(width: 84, height: 26)
                .field()
            Text("kB/s").font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
        .accessibilityLabel(name)
    }
}

private struct LimitsSheet: View {
    let model: AppModel, list: [Torrent]
    @State private var down = 0
    @State private var up = 0
    @State private var ratio = -1.0

    var body: some View {
        Dialog(t(list.count, one: "Limits of “\(list[0].name)”", many: "Limits of \(list.count) torrents"), width: 470) {
            VStack(spacing: 0) {
                SettingRow(t("Download")) { LimitField(t("Download"), $down) }
                SettingRow(t("Upload")) { LimitField(t("Upload"), $up) }
                SettingRow(t("Stop seeding")) {
                    Picker(t("Stop seeding"), selection: $ratio) {
                        Text(t("As in Settings")).tag(-1.0)
                        Text(t("Never")).tag(0.0)
                        ForEach([0.5, 1, 1.5, 2, 3, 5], id: \.self) { Text(t("At a ratio of \(Format.plain($0))")).tag($0) }
                    }
                    .fixedSize()
                }
            }
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
            Button(t("Save")) { model.sheet = nil; model.setLimits(down: down, up: up, ratio: ratio < 0 ? nil : ratio, list) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction)
        }
        .onAppear {
            guard let first = list.first else { return }
            (down, up, ratio) = (first.downLimit / 1000, first.upLimit / 1000, model.library.notes[first.id]?.ratioLimit ?? -1)
        }
    }
}

private struct TrackersSheet: View {
    let model: AppModel, torrent: Torrent
    @State private var text = ""
    @State private var isLoaded = false

    var body: some View {
        Dialog(t("Trackers of “\(torrent.name)”"), width: 560) {
            VStack(alignment: .leading, spacing: 6) {
                TextEditor(text: $text).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).padding(6).frame(height: 200)
                    .field()
                    .accessibilityLabel(t("Trackers"))
                Text(t("One per line. An empty line sets the spare ones apart.")).font(.system(size: 12))
            }
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
            Button(t("Save")) { model.sheet = nil; model.setTrackers(text, torrent) }.buttonStyle(.action(.primary)).disabled(!isLoaded)
        }
        .task {
            let trackers = await model.engine?.trackers(torrent.id) ?? []
            text = Dictionary(grouping: trackers, by: \.tier).sorted { $0.key < $1.key }.map { $0.value.map(\.url).joined(separator: "\n") }.joined(separator: "\n\n")
            isLoaded = true
        }
    }
}

private struct CreateSheet: View {
    let model: AppModel
    @State private var place: URL?
    @State private var trackers = ""
    @State private var comment = ""
    @State private var isPrivate = false
    @State private var sharesNow = true
    @State private var pieceSize = 0
    @State private var progress: Double?

    var body: some View {
        Dialog(t("Create a torrent"), width: 560) {
            VStack(alignment: .leading, spacing: 0) {
                PropertyRow(t("Contents")) {
                    Button {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.prompt = t("Choose")
                        if panel.runModal() == .OK { place = panel.url }
                    } label: { Label(place?.lastPathComponent ?? t("Choose a file or a folder…"), systemImage: "doc.badge.plus").lineLimit(1) }
                        .buttonStyle(.action())
                }
                PropertyRow(t("Trackers")) {
                    TextEditor(text: $trackers).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).padding(5).frame(height: 70)
                        .field()
                }
                PropertyRow(t("Comment")) { TextInput(t("Optional"), text: $comment) }
                PropertyRow(t("Pieces")) {
                    Picker(t("Pieces"), selection: $pieceSize) {
                        Text(t("Automatic size")).tag(0)
                        ForEach([64, 256, 512, 1024, 2048, 4096, 8192, 16_384], id: \.self) { Text($0 < 1024 ? "\($0) KB" : "\($0 / 1024) MB").tag($0 * 1024) }
                    }
                    .labelsHidden().fixedSize()
                }
                PropertyRow(t("Options")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(t("Start sharing it"), isOn: $sharesNow)
                        Toggle(t("Private: only with the peers of its trackers"), isOn: $isPrivate)
                    }
                    .toggleStyle(.checkbox)
                }
                if let progress { ProgressLine(progress).padding(.top, 10) }
            }
            .disabled(progress != nil)
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction).disabled(progress != nil)
            Button(progress == nil ? t("Create…") : t("Creating…")) { create() }.buttonStyle(.action(.primary)).disabled(place == nil || progress != nil)
        }
    }

    private func create() {
        guard let place else { return }
        progress = 0
        let urls = trackers.split(whereSeparator: \.isWhitespace).map(String.init)
        TorrentMaker.make(from: place.path, pieceSize: pieceSize, trackers: urls, webSeeds: [], comment: comment, isPrivate: isPrivate, progress: { progress = $0 }) { data, error in
            model.sheet = nil
            guard let data else { model.toast = Toast(error == "empty" ? t("That folder is empty") : t("It could not be created: \(Explain.engine(error ?? ""))"), isError: true); return }
            model.save(data, name: place.lastPathComponent)
            if sharesNow { model.share(data, folder: place.deletingLastPathComponent().path) }
        }
    }
}

struct FeedSheet: View {
    let model: AppModel, feed: Feed?
    @State private var draft = Feed(url: "")

    var body: some View {
        Dialog(feed == nil ? t("New feed") : t("Feed"), width: 520) {
            VStack(alignment: .leading, spacing: 0) {
                PropertyRow(t("Address")) { TextInput("https://…", text: $draft.url) }
                PropertyRow(t("Name")) { TextInput(t("The one it brings"), text: $draft.title) }
                PropertyRow(t("Label")) {
                    Picker(t("Label"), selection: $draft.label) {
                        Text(t("None")).tag("")
                        ForEach(model.library.labels) { Text($0.name).tag($0.name) }
                    }
                    .labelsHidden().fixedSize()
                }
                PropertyRow(t("Automatic")) { Toggle(t("Automatic"), isOn: $draft.isAutomatic).toggleStyle(.switch).labelsHidden() }
                if draft.isAutomatic {
                    PropertyRow(t("With")) { TextInput(t("Everything"), text: $draft.include) }
                    PropertyRow(t("Without")) { TextInput(t("Nothing"), text: $draft.exclude) }
                    Text(t("Commas separate choices: “debian arm64, ubuntu”. Each episode is downloaded only once.")).font(.system(size: 12)).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
                }
            }
        } buttons: {
            Button(t("Cancel")) { model.sheet = nil }.buttonStyle(.action()).keyboardShortcut(.cancelAction)
            Button(t("Save")) { model.sheet = nil; model.save(draft) }.buttonStyle(.action(.primary)).keyboardShortcut(.defaultAction).disabled(URL(string: draft.url)?.host() == nil)
        }
        .onAppear { if let feed { draft = feed } }
    }
}
