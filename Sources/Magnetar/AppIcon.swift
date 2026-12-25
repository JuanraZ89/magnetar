import AppKit
import MagnetarUI
import SwiftUI

/// The icon, drawn with the app's own art: `Magnetar --icon Resources/Magnetar.iconset` (scripts/icon.sh packs it).
@MainActor enum AppIcon {
    static func write(to folder: URL) throws {
        Stage.shared.still = 5
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = CGFloat(size * scale), canvas: CGFloat = pixels <= 64 ? 110 : 256
                let renderer = ImageRenderer(content: IconArt(isSmall: pixels <= 64).frame(width: canvas, height: canvas).environment(\.colorScheme, .dark))
                renderer.scale = pixels / canvas
                guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }
}

private struct IconArt: View {
    let isSmall: Bool

    var body: some View {
        GeometryReader { area in
            let side = area.size.width * 0.805, shape = RoundedRectangle(cornerRadius: side * 0.2255, style: .continuous)
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.09, blue: 0.24), Color(red: 0.02, green: 0.03, blue: 0.08)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.glow.opacity(0.45), .clear], center: .topLeading, startRadius: 0, endRadius: side)
                RadialGradient(colors: [Theme.counter.opacity(0.40), .clear], center: .bottomTrailing, startRadius: 0, endRadius: side)
                MagnetarStar(down: 4e7, up: 1e7, size: isSmall ? 0.17 : 0.14, isPlain: true)
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.34), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: side * 0.006) }
            .background { shape.fill(.black).shadow(color: .black.opacity(0.35), radius: side * 0.02, y: side * 0.012) }
            .frame(width: area.size.width, height: area.size.height)
        }
    }
}
