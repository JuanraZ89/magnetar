import Foundation
import MagnetarUI

struct FileNode: Identifiable, Equatable {
    var id: Int, name: String, depth: Int, isFolder: Bool, size: Int64
    /// The files below it (or itself), as places in `FileTree.files`.
    var range: Range<Int>
}

/// The files of a torrent as folders, with what to download of each. Folders are contiguous ranges, so big torrents stay quick.
@MainActor @Observable final class FileTree {
    enum Check { case on, off, mixed }

    private(set) var files: [FileItem] = []
    private(set) var nodes: [FileNode] = []
    var collapsed: Set<Int> = []
    var search = ""
    /// Hears about the priorities that the user changed, by file index.
    @ObservationIgnored var onChange: (([Int: Int]) -> Void)?

    init(_ files: [FileItem] = []) { build(files) }

    /// Same files with news: only progress and priorities change. Anything else builds the tree again.
    func update(_ new: [FileItem]) {
        guard new.count == files.count else { return build(new) }
        let byIndex = Dictionary(new.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        let updated = files.compactMap { byIndex[$0.index] }
        guard updated.count == files.count, zip(updated, files).allSatisfy({ $0.path == $1.path }) else { return build(new) }
        if updated != files { files = updated }
    }

    private func build(_ new: [FileItem]) {
        final class Folder { var folders: [String: Folder] = [:], files: [FileItem] = [] }
        let root = Folder()
        for file in new {
            var place = root
            for part in file.path.split(separator: "/").dropLast() {
                let name = String(part)
                if let next = place.folders[name] { place = next } else { let next = Folder(); place.folders[name] = next; place = next }
            }
            place.files.append(file)
        }
        var ordered: [FileItem] = [], list: [FileNode] = []
        ordered.reserveCapacity(new.count)
        func visit(_ folder: Folder, _ depth: Int) {
            for (name, child) in folder.folders.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
                let place = list.count, first = ordered.count
                list.append(FileNode(id: place, name: name, depth: depth, isFolder: true, size: 0, range: 0..<0))
                visit(child, depth + 1)
                list[place].range = first..<ordered.count
                list[place].size = ordered[first...].reduce(0) { $0 + $1.size }
            }
            for file in folder.files.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                list.append(FileNode(id: list.count, name: file.name, depth: depth, isFolder: false, size: file.size, range: ordered.count..<ordered.count + 1))
                ordered.append(file)
            }
        }
        visit(root, 0)
        files = ordered
        nodes = list
        collapsed = new.count > 200 ? Set(list.filter { $0.isFolder && $0.depth > 0 }.map(\.id)) : []
    }

    var visible: [FileNode] {
        if !search.isEmpty { return nodes.filter { !$0.isFolder && files[$0.range.lowerBound].path.localizedStandardContains(search) } }
        guard !collapsed.isEmpty else { return nodes }
        var shown: [FileNode] = [], hiddenBelow = Int.max
        for node in nodes {
            if node.depth > hiddenBelow { continue }
            hiddenBelow = node.isFolder && collapsed.contains(node.id) ? node.depth : .max
            shown.append(node)
        }
        return shown
    }

    func check(_ node: FileNode) -> Check {
        var some = false, all = true
        for file in files[node.range] { if file.priority > 0 { some = true } else { all = false } }
        return some ? all ? .on : .mixed : .off
    }

    func progress(_ node: FileNode) -> Double { node.size > 0 ? Double(files[node.range].reduce(0) { $0 + $1.done }) / Double(node.size) : 1 }

    /// The one they all have, or nil.
    func priority(_ node: FileNode) -> Int? {
        let first = files[node.range.lowerBound].priority
        return files[node.range].allSatisfy { $0.priority == first } ? first : nil
    }

    func setPriority(_ priority: Int, _ node: FileNode) { set(priority, node.range) }
    func toggle(_ node: FileNode) { set(check(node) == .on ? 0 : 4, node.range) }
    func setAll(_ isWanted: Bool) { set(isWanted ? 4 : 0, files.indices) }

    private func set(_ priority: Int, _ range: Range<Int>) {
        var changes: [Int: Int] = [:]
        for place in range where files[place].priority != priority {
            files[place].priority = priority
            changes[files[place].index] = priority
        }
        if !changes.isEmpty { onChange?(changes) }
    }

    var wantedSize: Int64 { files.reduce(0) { $0 + ($1.priority > 0 ? $1.size : 0) } }
    var wantedCount: Int { files.count { $0.priority > 0 } }
    /// Only the ones that are not normal, which is what the engine needs to know.
    var priorities: [NSNumber: NSNumber] { Dictionary(files.filter { $0.priority != 4 }.map { (NSNumber(value: $0.index), NSNumber(value: $0.priority)) }, uniquingKeysWith: { $1 }) }
}
