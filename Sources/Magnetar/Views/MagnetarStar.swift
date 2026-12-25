import MagnetarUI
import SwiftUI

/// The star that gives the app its name. What arrives falls along its field lines, what is shared flies away from them, and the faster it goes the livelier it gets.
/// It is always night around it, whatever the theme.
struct MagnetarStar: View {
    /// Bytes per second.
    let down: Double, up: Double
    var isRunning = true
    /// The star's own size, as a part of the height.
    var size = 0.085
    /// Everything there is to see, or a few strokes of it for the icon.
    var isPlain = false
    @State private var fall = Odometer()
    @State private var rise = Odometer()
    @State private var spin = Odometer(0.4)

    private struct Point { let x, y, z: Double }

    /// The magnet leans on its axis, so its poles go round as it turns, like a lighthouse.
    private struct Frame {
        let turn: Double, center: CGPoint, unit: Double
        private let lean = 0.52, camera = 0.30

        init(turn: Double, center: CGPoint, unit: Double) { (self.turn, self.center, self.unit) = (turn, center, unit) }

        func place(_ x: Double, _ y: Double, _ z: Double) -> Point {
            let leanX = x * cos(lean) - y * sin(lean), leanY = x * sin(lean) + y * cos(lean)
            let turnX = leanX * cos(turn) + z * sin(turn), turnZ = z * cos(turn) - leanX * sin(turn)
            let sightY = leanY * cos(camera) - turnZ * sin(camera), sightZ = leanY * sin(camera) + turnZ * cos(camera)
            let near = 14 / (14 - sightZ)
            return Point(x: center.x + turnX * unit * near, y: center.y - sightY * unit * near, z: sightZ)
        }

        /// A point of the field line that reaches `shell` star radii, at an angle from the pole.
        func field(_ shell: Double, _ longitude: Double, _ angle: Double) -> Point {
            let reach = shell * sin(angle) * sin(angle), flat = reach * sin(angle)
            return place(flat * cos(longitude), reach * cos(angle), flat * sin(longitude))
        }
    }

    private static func pace(_ speed: Double) -> Double { speed > 0 ? 0.05 + 0.09 * log10(1 + speed / 2e5) : 0 }
    private static let ice = Color(red: 0.78, green: 0.89, blue: 1), blush = Color(red: 1, green: 0.80, blue: 0.88)

    var body: some View {
        Motion(rate: down + up > 0 ? 30 : 20, isRunning: isRunning) { time in
            Canvas { context, area in
                let liveliness = min(1, Self.pace(down + up) * 3)
                draw(&context, area, Frame(turn: spin.advance(to: time, speed: 0.16 + liveliness * 0.22), center: CGPoint(x: area.width / 2, y: area.height / 2), unit: area.height * size),
                     fall.advance(to: time, speed: Self.pace(down)), rise.advance(to: time, speed: Self.pace(up)), time, liveliness)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ area: CGSize, _ frame: Frame, _ fall: Double, _ rise: Double, _ time: Double, _ liveliness: Double) {
        let center = frame.center, unit = frame.unit, glow = context.fixed(Theme.glow), counter = context.fixed(Theme.counter)
        func disc(_ radius: Double) -> Path { Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) }
        let north = frame.place(0, 5, 0), south = frame.place(0, -5, 0)
        let poles = GraphicsContext.Shading.linearGradient(Gradient(colors: [glow, glow.opacity(0.75), counter.opacity(0.75), counter]), startPoint: CGPoint(x: north.x, y: north.y), endPoint: CGPoint(x: south.x, y: south.y))

        // Its light on everything around.
        context.fill(disc(unit * 6.5), with: .radialGradient(Gradient(stops: [.init(color: glow.opacity(0.34 + liveliness * 0.16), location: 0), .init(color: glow.opacity(0.10), location: 0.42), .init(color: .clear, location: 1)]), center: center, startRadius: unit * 0.6, endRadius: unit * 6.5))

        // The field, part of it behind the star and part of it in front.
        var behind = Path(), before = Path()
        for (shell, count, offset) in isPlain ? [(2.5, 7, 0.0), (4.3, 9, 0.3)] : [(2.3, 8, 0.0), (3.7, 10, 0.3), (5.6, 12, 0.1)] {
            for line in 0..<count {
                let longitude = (Double(line) + offset) / Double(count) * 2 * .pi, edge = asin(sqrt(1 / shell)), steps = 44
                var last: Point?
                for step in 0...steps {
                    let point = frame.field(shell, longitude, edge + (.pi - 2 * edge) * Double(step) / Double(steps)), here = CGPoint(x: point.x, y: point.y)
                    // One stroke for as long as it stays on the same side of the star.
                    if let last {
                        let isBehind = point.z < 0, start = CGPoint(x: last.x, y: last.y)
                        if step == 1 || isBehind != (last.z < 0) { if isBehind { behind.move(to: start) } else { before.move(to: start) } }
                        if isBehind { behind.addLine(to: here) } else { before.addLine(to: here) }
                    }
                    last = point
                }
            }
        }
        func field(_ path: Path, _ strength: Double) {
            for (width, opacity) in isPlain ? [(6.0, 0.10), (1.9, 0.95)] : [(7.0, 0.05), (3.2, 0.13), (1.1, 0.75)] {
                var layer = context
                layer.opacity = opacity * strength
                layer.stroke(path, with: poles, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }

        /// Light out of a pole, soft because it is several cones one inside another.
        func beam(_ side: Double, _ color: Color) {
            let far = 8.5 + liveliness * 2.5, tip = frame.place(0, far * side, 0), root = frame.place(0, 0.7 * side, 0)
            let across = atan2(tip.y - root.y, tip.x - root.x) + .pi / 2, length = hypot(tip.x - root.x, tip.y - root.y)
            guard length > 1 else { return }
            for cone in 1...18 {
                let part = Double(cone) / 18, wide = unit * 1.15 * part, narrow = unit * 0.20 * part
                let shape = Path { path in
                    path.move(to: CGPoint(x: root.x + cos(across) * narrow, y: root.y + sin(across) * narrow))
                    path.addLine(to: CGPoint(x: tip.x + cos(across) * wide, y: tip.y + sin(across) * wide))
                    path.addLine(to: CGPoint(x: tip.x - cos(across) * wide, y: tip.y - sin(across) * wide))
                    path.addLine(to: CGPoint(x: root.x - cos(across) * narrow, y: root.y - sin(across) * narrow))
                    path.closeSubpath()
                }
                context.fill(shape, with: .linearGradient(Gradient(stops: [.init(color: color.opacity(0.10 + liveliness * 0.03), location: 0), .init(color: color.opacity(0.026), location: 0.5), .init(color: .clear, location: 1)]), startPoint: CGPoint(x: root.x, y: root.y), endPoint: CGPoint(x: tip.x, y: tip.y)))
            }
        }

        field(behind, 0.42)
        if north.z < 0 { beam(1, glow) } else { beam(-1, counter) }
        particles(&context, frame, fall, rise, isFront: false)

        // The star.
        let breath = 1 + 0.018 * sin(time * 2.1)
        context.fill(disc(unit * 2.0 * breath), with: .radialGradient(Gradient(stops: [.init(color: .white.opacity(0.85), location: 0.42), .init(color: Self.ice.opacity(0.42), location: 0.55), .init(color: glow.opacity(0.14), location: 0.78), .init(color: .clear, location: 1)]), center: center, startRadius: 0, endRadius: unit * 2.0 * breath))
        context.fill(disc(unit), with: .radialGradient(Gradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.45), .init(color: Self.ice, location: 0.82), .init(color: Color(red: 0.50, green: 0.70, blue: 1), location: 1)]), center: CGPoint(x: center.x - unit * 0.12, y: center.y - unit * 0.14), startRadius: 0, endRadius: unit * 1.12))
        var noise = Steady(41)
        var surface = context
        surface.clip(to: disc(unit))
        for _ in 0..<34 {
            let height = Double.random(in: -1...1, using: &noise), longitude = Double.random(in: 0...2 * .pi, using: &noise), width = Double.random(in: 0.10...0.30, using: &noise), flat = sqrt(1 - height * height)
            let spot = frame.place(flat * cos(longitude), height, flat * sin(longitude))
            guard spot.z > 0 else { continue }
            surface.fill(Path(ellipseIn: CGRect(x: spot.x - unit * width, y: spot.y - unit * width * 0.6, width: unit * width * 2, height: unit * width * 1.2)), with: .color(Color(red: 0.42, green: 0.64, blue: 1).opacity(0.20 * spot.z)))
        }

        field(before, 0.95)
        if north.z >= 0 { beam(1, glow) } else { beam(-1, counter) }
        particles(&context, frame, fall, rise, isFront: true)
    }

    private func particles(_ context: inout GraphicsContext, _ frame: Frame, _ fall: Double, _ rise: Double, isFront: Bool) {
        guard !isPlain else { return }
        let glow = context.fixed(Theme.glow), counter = context.fixed(Theme.counter)
        var noise = Steady(77)
        for index in 0..<170 {
            let isDown = index < 110, start = Double.random(in: 0...1, using: &noise), haste = Double.random(in: 0.7...1.4, using: &noise), weight = Double.random(in: 0...1, using: &noise)
            let shell = Double.random(in: 2.4...6.4, using: &noise), longitude = Double.random(in: 0...2 * .pi, using: &noise), side = Bool.random(using: &noise)
            guard isDown ? down > 0 : up > 0 else { continue }
            let way = (start + (isDown ? fall : rise) * haste).truncatingRemainder(dividingBy: 1), edge = asin(sqrt(1 / shell))
            func place(_ way: Double) -> Point {
                // Down: from the far side of the line to the pole, faster and faster. Up: the other way round.
                let part = isDown ? pow(way, 1.5) : 1 - pow(way, 0.8), angle = .pi / 2 - (.pi / 2 - edge) * part
                return frame.field(shell, longitude, side ? angle : .pi - angle)
            }
            let head = place(way), tail = place(max(0, way - 0.045))
            // Nothing is seen against something that bright.
            guard (head.z >= 0) == isFront, hypot(head.x - frame.center.x, head.y - frame.center.y) > frame.unit * 1.08 else { continue }
            let fade = min(1, way * 5) * min(1, (1 - way) * 8), color = isDown ? glow : counter, bright = isDown ? Self.ice : Self.blush, dot = (0.9 + weight * 1.5) * (1 + head.z * 0.04)
            context.stroke(Path { $0.move(to: CGPoint(x: tail.x, y: tail.y)); $0.addLine(to: CGPoint(x: head.x, y: head.y)) },
                           with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.9 * fade)]), startPoint: CGPoint(x: tail.x, y: tail.y), endPoint: CGPoint(x: head.x, y: head.y)), style: .init(lineWidth: dot * 1.1, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: head.x - dot * 3, y: head.y - dot * 3, width: dot * 6, height: dot * 6)), with: .radialGradient(Gradient(colors: [color.opacity(0.55 * fade), .clear]), center: CGPoint(x: head.x, y: head.y), startRadius: 0, endRadius: dot * 3))
            context.fill(Path(ellipseIn: CGRect(x: head.x - dot, y: head.y - dot, width: dot * 2, height: dot * 2)), with: .color(bright.opacity(fade)))
        }
    }
}

/// Deep space, to put the star on.
struct NightSky: View {
    let center: UnitPoint
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.024, green: 0.031, blue: 0.075), Color(red: 0.047, green: 0.055, blue: 0.125)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.15, green: 0.26, blue: 0.62).opacity(0.50), .clear], center: center, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.55, green: 0.16, blue: 0.38).opacity(0.28), .clear], center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 460)
            Stars(190)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}
