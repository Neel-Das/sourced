import SwiftUI

/// Seven glossy capsules that burst from a bundle, tumble, and come together
/// as the app's mark: three make each bracket, and the last turns to face the
/// reader and becomes the point between them.
///
/// The app's one large motion: it opens the app, and fills longer waits.
struct CapsuleMark: View {
    enum Mode {
        /// Comes together once, then stays.
        case once
        /// Keeps coming apart and together while something is on its way.
        case working
    }

    let mode: Mode
    var size: CGFloat = 84
    /// Holds the first frame back until its moment.
    var isPlaying = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var hasLanded = false

    var body: some View {
        ZStack {
            if reduceMotion || hasLanded {
                SourceMark(size: size)
            } else if let start {
                TimelineView(.animation) { context in
                    let time = context.date.timeIntervalSince(start)
                    CapsuleScene(moment: mode == .once ? .once(at: time) : .loop(at: time), size: size)
                }
                // Capsules fly well past the mark without taking up room.
                .frame(width: size * CapsuleScene.reach, height: size * CapsuleScene.reach)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: isPlaying) {
            guard isPlaying, start == nil else { return }
            start = .now
            guard mode == .once else { return }
            try? await Task.sleep(for: .seconds(CapsuleMoment.gather))
            // Leaving early still ends on the mark, never half way.
            hasLanded = true
        }
    }
}

/// One instant of the motion.
struct CapsuleMoment: Equatable {
    /// How far the group is turned. A whole turn looks like none.
    var turn = 0.0
    /// 0 bundled, 1 burst apart.
    var spread = 0.0
    /// 0 loose, 1 in place in the mark, for each capsule.
    var placed = [Double](repeating: 0, count: 7)
    /// 0 glossy and solid, 1 the flat mark.
    var flat = 0.0

    /// From bundle to mark.
    static let gather = 2.4
    static let hold = 0.6
    /// Back into the bundle. Half of `gather`, so the group is turning at the
    /// same speed where the loop meets itself.
    static let scatter = 1.2
    static let period = gather + hold + scatter
    private static let turned = 4 * Double.pi / 3

    static func once(at time: Double) -> CapsuleMoment {
        let p = min(max(time / gather, 0), 1)
        return CapsuleMoment(
            turn: turned * (1 - p) * (1 - p),
            spread: ease(p, 0.10, 0.52),
            placed: (0..<7).map { ease(p, 0.44 + Double($0) * 0.018, 0.80 + Double($0) * 0.018) },
            flat: ease(p, 0.90, 1))
    }

    static func loop(at time: Double) -> CapsuleMoment {
        let t = max(time, 0).truncatingRemainder(dividingBy: period)
        if t < gather + hold { return once(at: t) }
        let q = (t - gather - hold) / scatter
        return CapsuleMoment(
            turn: (turned - 2 * .pi) * q * q,
            // A small breath outwards on the way back in.
            spread: 0.35 * sin(.pi * q) * sin(.pi * q),
            placed: (0..<7).map { 1 - ease(q, 0.06 + Double($0) * 0.02, 0.82 + Double($0) * 0.02) },
            flat: 1 - ease(q, 0, 0.18))
    }

    private static func ease(_ x: Double, _ from: Double, _ to: Double) -> Double {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }
}

/// A capsule in space, in units of the mark's size. y grows downwards and z
/// towards the reader.
struct CapsulePose {
    var centre: SIMD3<Double>
    var axis: SIMD3<Double>
    /// Half the length between the centres of its round ends.
    var half: Double
    var radius: Double

    static func all(at moment: CapsuleMoment) -> [CapsulePose] {
        // Tilts as it turns, and is level again after a whole one.
        let tilt = 0.75 * sin(moment.turn / 2) * sin(moment.turn / 2)
        return (0..<7).map { index in
            let place = moment.placed[index], home = mark[index]
            let loose = bundle[index].centre
                + (burst[index].centre - bundle[index].centre) * moment.spread
            var looseAxis = mix(bundle[index].axis, burst[index].axis, moment.spread)
            looseAxis = turned(looseAxis, by: moment.turn, tilt: tilt)
            return CapsulePose(
                centre: turned(loose, by: moment.turn, tilt: tilt) * (1 - place) + home.centre * place,
                axis: mix(looseAxis, home.axis, place),
                half: 0.29 * (1 - place) + home.half * place,
                radius: 0.088 * (1 - place) + home.radius * place)
        }
    }

    /// Where each lands. The same proportions as `SourceMark`.
    static let mark: [CapsulePose] = [
        arm(x: -1, y: -1), spine(x: -1), arm(x: -1, y: 1),
        arm(x: 1, y: 1), spine(x: 1), arm(x: 1, y: -1),
        CapsulePose(centre: .zero, axis: [0, 0, 1], half: 0.05, radius: 0.169),
    ]

    private static func arm(x: Double, y: Double) -> CapsulePose {
        CapsulePose(centre: [x * 0.3435, y * 0.425, 0], axis: [1, 0, 0], half: 0.0905, radius: 0.061)
    }
    private static func spine(x: Double) -> CapsulePose {
        CapsulePose(centre: [x * 0.434, 0, 0], axis: [0, 1, 0], half: 0.425, radius: 0.061)
    }

    private typealias Loose = (centre: SIMD3<Double>, axis: SIMD3<Double>)

    /// Crossed in layers, like sticks stacked for a fire.
    private static let bundle: [Loose] = [
        ([-0.105, 0, 0.19], [0.15, 1, 0]), ([0, -0.105, 0], [1, 0.2, 0]),
        ([0, 0.105, 0], [1, 0.2, 0]), ([-0.105, 0, -0.19], [0.3, 1, 0.1]),
        ([0.105, 0, -0.19], [0.3, 1, 0.1]), ([0.105, 0, 0.19], [0.15, 1, 0]),
        ([0, 0.02, -0.38], [1, -0.4, 0]),
    ]
    /// Each heads for the side it will land on, so no two paths tangle.
    private static let burst: [Loose] = [
        ([-0.62, -0.86, 0.2], [0.55, 1, 0.2]), ([-1.02, -0.08, -0.2], [1, 0.15, 0.3]),
        ([-0.56, 0.84, 0.3], [-0.4, 1, 0.1]), ([0.42, 0.98, -0.2], [0.5, 1, -0.2]),
        ([1.0, 0.26, 0.2], [1, 0.4, 0.2]), ([0.74, -0.74, -0.1], [1, -0.5, 0.3]),
        ([0.12, 0.05, 0.5], [0.7, -0.7, 0.5]),
    ]

    private static func turned(_ v: SIMD3<Double>, by turn: Double, tilt: Double) -> SIMD3<Double> {
        let y = v.y * cos(tilt) - v.z * sin(tilt), z = v.y * sin(tilt) + v.z * cos(tilt)
        return [v.x * cos(turn) + y * sin(turn), -v.x * sin(turn) + y * cos(turn), z]
    }

    /// Turns one direction into another.
    private static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        unit(unit(a) * (1 - t) + unit(b) * t)
    }

    private static func unit(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let length = (v * v).sum().squareRoot()
        return length > 0.0001 ? v / length : [0, 0, 1]
    }
}

/// Draws one instant.
struct CapsuleScene: View {
    let moment: CapsuleMoment
    let size: CGFloat

    /// The canvas, in marks across.
    static let reach: CGFloat = 3.4
    private static let eye = 5.0

    var body: some View {
        ZStack {
            Canvas { context, canvas in
                let middle = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                for pose in CapsulePose.all(at: moment).sorted(by: { $0.centre.z < $1.centre.z }) {
                    draw(pose, in: context, middle: middle)
                }
            }
            // Stays solid beneath until the flat mark covers it, so nothing dims.
            .opacity(min(1, 2 - 2 * moment.flat))
            SourceMark(size: size).opacity(min(1, 2 * moment.flat))
        }
    }

    private func draw(_ pose: CapsulePose, in context: GraphicsContext, middle: CGPoint) {
        // Lower end first, so the dark cap always hangs.
        let axis = pose.axis.y < 0 ? -pose.axis : pose.axis
        let low = project(pose.centre + axis * pose.half, pose.radius, middle)
        let high = project(pose.centre - axis * pose.half, pose.radius, middle)
        let along = CGVector(dx: low.at.x - high.at.x, dy: low.at.y - high.at.y)
        let length = hypot(along.dx, along.dy)
        let outline = Self.outline(high, low)

        let direction = length > 0.01 ? CGVector(dx: along.dx / length, dy: along.dy / length)
                                      : CGVector(dx: 0, dy: 1)
        let across = CGVector(dx: -direction.dy, dy: direction.dx)
        // How squarely each way faces the light, at the upper right. Signed, so
        // nothing jumps from one side to the other as a capsule turns.
        let lit = across.dx * 0.6 - across.dy * 0.8
        let litAlong = direction.dx * 0.6 - direction.dy * 0.8
        let radius = max(high.radius, low.radius)
        let centre = CGPoint(x: (high.at.x + low.at.x) / 2, y: (high.at.y + low.at.y) / 2)
        func side(_ amount: CGFloat, of point: CGPoint) -> CGPoint {
            CGPoint(x: point.x + across.dx * radius * amount, y: point.y + across.dy * radius * amount)
        }
        func shade(_ light: CGFloat) -> Color {
            Color(red: 0.62 + 0.38 * light, green: 0.36 + 0.57 * light, blue: 0.38 + 0.53 * light)
        }

        context.fill(outline, with: .linearGradient(
            Gradient(stops: [
                .init(color: shade(0.42 - 0.22 * lit), location: 0),
                .init(color: shade(1), location: 0.5 + 0.18 * lit),
                .init(color: shade(0.42 + 0.22 * lit), location: 1),
            ]), startPoint: side(-1, of: centre), endPoint: side(1, of: centre)))

        var inside = context
        inside.clip(to: outline)

        // The far cap, out of the light. Gone once it lies flat or faces out.
        let cap = Color(red: 0.36, green: 0.10, blue: 0.16).opacity(0.85 * min(1, length / (radius * 3)) * abs(direction.dy))
        let edge = CGPoint(x: low.at.x - direction.dx * radius * 0.35, y: low.at.y - direction.dy * radius * 0.35)
        inside.fill(outline, with: .linearGradient(
            Gradient(colors: [cap.opacity(0), cap]), startPoint: edge,
            endPoint: CGPoint(x: edge.x + direction.dx * radius * 0.7, y: edge.y + direction.dy * radius * 0.7)))

        // A long window reflected down its side.
        // Seen end on there is no side, so it slides round to face the light.
        let slide = litAlong * 0.45 * max(0, 1 - length / (radius * 2)) * radius
        let inset = min(length / 2, radius * 0.3)
        var shine = Path()
        for point in [high.at, CGPoint(x: low.at.x - direction.dx * inset, y: low.at.y - direction.dy * inset)] {
            let at = side(0.45 * lit, of: CGPoint(x: point.x + direction.dx * slide, y: point.y + direction.dy * slide))
            if shine.isEmpty { shine.move(to: at) } else { shine.addLine(to: at) }
        }
        inside.stroke(shine, with: .color(.white.opacity(0.95)),
                      style: StrokeStyle(lineWidth: radius * 0.42, lineCap: .round))

        // Sets it off from whatever it passes in front of.
        inside.stroke(outline, with: .color(Color(red: 0.32, green: 0.06, blue: 0.12).opacity(0.35)),
                      lineWidth: max(1, radius * 0.12))
    }

    private struct End { let at: CGPoint, radius: CGFloat }

    private func project(_ point: SIMD3<Double>, _ radius: Double, _ middle: CGPoint) -> End {
        let scale = Self.eye / (Self.eye - point.z) * size
        return End(at: CGPoint(x: middle.x + point.x * scale, y: middle.y + point.y * scale),
                   radius: radius * scale)
    }

    /// Around two circles, one nearer than the other.
    private static func outline(_ a: End, _ b: End) -> Path {
        let dx = b.at.x - a.at.x, dy = b.at.y - a.at.y, distance = hypot(dx, dy)
        guard distance > abs(a.radius - b.radius) + 0.01 else {
            let end = a.radius > b.radius ? a : b
            return Path(ellipseIn: CGRect(x: end.at.x - end.radius, y: end.at.y - end.radius,
                                          width: end.radius * 2, height: end.radius * 2))
        }
        let heading = atan2(dy, dx), bend = acos((a.radius - b.radius) / distance)
        var path = Path()
        path.addArc(center: a.at, radius: a.radius, startAngle: .radians(heading + bend),
                    endAngle: .radians(heading + 2 * .pi - bend), clockwise: false)
        path.addArc(center: b.at, radius: b.radius, startAngle: .radians(heading - bend),
                    endAngle: .radians(heading + bend), clockwise: false)
        path.closeSubpath()
        return path
    }
}
