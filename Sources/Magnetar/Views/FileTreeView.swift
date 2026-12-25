import MagnetarUI
import SwiftUI

/// Files as folders, with a box to choose each. The same one for adding a torrent and for looking at it later.
struct FileTreeView: View {
    @Bindable var tree: FileTree
    var showsProgress = false
    var play: ((FileItem) -> Void)?
    var reveal: ((FileNode) -> Void)?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(tree.visible) { node in
                    FileRow(tree: tree, node: node, showsProgress: showsProgress)
                        .contextMenu {
                            if !node.isFolder, let play, Media.isPlayable(node.name) { Button(t("Play")) { play(tree.files[node.range.lowerBound]) } }
                            if let reveal { Button(t("Show in the Finder")) { reveal(node) }; Divider() }
                            Button(t("High priority")) { tree.setPriority(7, node) }
                            Button(t("Normal priority")) { tree.setPriority(4, node) }
                            Button(t("Low priority")) { tree.setPriority(1, node) }
                            Button(t("Do not download")) { tree.setPriority(0, node) }
                        }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct FileRow: View {
    let tree: FileTree, node: FileNode, showsProgress: Bool
    @State private var isHovered = false

    var body: some View {
        let check = tree.check(node), isCollapsed = tree.collapsed.contains(node.id)
        HStack(spacing: 7) {
            Color.clear.frame(width: tree.search.isEmpty ? CGFloat(node.depth) * 18 : 0, height: 1)
            Button { if isCollapsed { tree.collapsed.remove(node.id) } else { tree.collapsed.insert(node.id) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90)).frame(width: 16, height: 26).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .opacity(node.isFolder ? 1 : 0)
            .disabled(!node.isFolder)
            .accessibilityHidden(!node.isFolder)
            .accessibilityLabel(isCollapsed ? t("Open \(node.name)") : t("Close \(node.name)"))
            Button { tree.toggle(node) } label: {
                Image(systemName: check == .on ? "checkmark.square.fill" : check == .mixed ? "minus.square.fill" : "square")
                    .font(.system(size: 14)).foregroundStyle(check == .off ? Theme.tertiary : Theme.accentText).frame(width: 20, height: 26).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("Download \(node.name)"))
            .accessibilityValue(check == .on ? t("Yes") : check == .off ? t("No") : t("In part"))
            Image(systemName: node.isFolder ? "folder.fill" : Media.symbol(node.name)).font(.system(size: 12.5)).foregroundStyle(node.isFolder ? Color(nsColor: Theme.NS.folder) : Theme.secondary).frame(width: 18)
            Text(node.name).foregroundStyle(check == .off ? Theme.tertiary : Theme.text).lineLimit(1).truncationMode(.middle).help(tree.files[node.range.lowerBound].path)
            Spacer(minLength: 10)
            if let priority = tree.priority(node), priority == 7 || priority == 1 {
                Label(priority == 7 ? t("High") : t("Low"), systemImage: priority == 7 ? "chevron.up" : "chevron.down").font(.system(size: 11.5)).foregroundStyle(priority == 7 ? Theme.accentText : Theme.tertiary)
            }
            if showsProgress, check != .off {
                let done = tree.progress(node)
                ProgressLine(done, tint: done >= 1 ? Theme.success : Theme.glow).frame(width: 90)
                Text(Format.percent(done)).foregroundStyle(Theme.secondary).frame(width: 46, alignment: .trailing)
            }
            Text(Format.bytes(UInt64(max(0, node.size)))).foregroundStyle(Theme.secondary).frame(width: 74, alignment: .trailing)
        }
        .font(.system(size: 12.5).monospacedDigit())
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 7, style: .continuous))
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
    }
}
