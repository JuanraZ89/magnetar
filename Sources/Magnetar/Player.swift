import AVKit
import MagnetarUI
import SwiftUI

/// Opens a film, also one that is still arriving, in the best player there is.
@MainActor enum Player {
    nonisolated static let builtIn = "magnetar"
    private static let known = [("com.colliderli.iina", "IINA"), ("org.videolan.vlc", "VLC")]
    private static var window: NSWindow?

    static var installed: [(id: String, name: String)] { known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.0) != nil }.map { (id: $0.0, name: $0.1) } }

    static func open(_ url: URL, name: String, _ model: AppModel) {
        let installed = installed, isNative = Media.native.contains(Media.kind(name))
        let chosen = model.preferences.player == builtIn && isNative ? nil : installed.first { $0.id == model.preferences.player } ?? installed.first
        if let chosen, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chosen.id) {
            var target = url
            if chosen.id == "com.colliderli.iina", !url.isFileURL {
                var link = URLComponents(string: "iina://weblink")!
                link.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
                target = link.url ?? url
            }
            NSWorkspace.shared.open([target], withApplicationAt: app, configuration: .init()) { _, error in
                if error != nil { Task { @MainActor in model.toast = Toast(t("\(chosen.name) could not open it"), isError: true) } }
            }
        } else if isNative {
            show(url, name)
        } else {
            model.toast = Toast(t("macOS cannot play this format. With IINA or VLC installed, it opens by itself."), isError: true)
        }
    }

    private static func show(_ url: URL, _ title: String) {
        let view = AVPlayerView()
        view.player = AVPlayer(url: url)
        view.controlsStyle = .floating
        view.allowsPictureInPicturePlayback = true
        let window = window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 540), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.contentView = view
        if self.window == nil {
            window.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in MainActor.assumeIsolated { (Self.window?.contentView as? AVPlayerView)?.player?.pause() } }
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        view.player?.play()
    }
}
