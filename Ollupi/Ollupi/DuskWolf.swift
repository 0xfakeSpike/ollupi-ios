import SwiftUI

/// Native port of the desktop wolfEngine's sitting, thinking and happy poses.
/// All joints are in model space. Only the final silhouette is sampled in 2D.
struct WolfRig {
    typealias Point = SIMD3<Double>
    let time: Double
    let joy: Double
    let focus: Double
    let gaze: Double

    func draw(in context: CGContext, size: CGFloat, pixels: Int) {
        let t = time
        let breath = sin(t * 2.2) * 0.022
        let hop = abs(sin(t * 7.4)) * 0.085 * joy
        let look = sin(t * 1.4) * 0.21 + sin(t * 0.63) * 0.11 + gaze * 0.65
        let yaw = 0.81 - look * 0.48 + 0.1 * sin(t * 2.1)
        let headYaw = Double.pi / 2 - yaw - look + sin(t * 0.9) * focus * 0.14
        let pitch = 0.08 + 0.22 * focus + sin(t * 1.3) * 0.06
        let hip = Point(-0.26, 0.31 + hop, 0)
        let chest = Point(0.04, 0.72 + breath + hop, 0.02)
        let head = Point(0.15 + look * 0.05, 1.13 + (breath + hop) * 1.1, 0.06)
        let sy = sin(yaw), cy = cos(yaw)
        let sh = sin(headYaw), ch = cos(headYaw)
        func local(_ x: Double, _ y: Double, _ z: Double) -> Point {
            head + Point(x * ch - z * sh, y, x * sh + z * ch)
        }
        // Orthographic camera at 22 degrees, matching the desktop rig.
        func project(_ p: Point) -> CGPoint {
            let depth = p.x * sy + p.z * cy
            return CGPoint(x: 0.54 + 0.43 * (p.x * cy - p.z * sy),
                           y: 0.84 - 0.43 * (p.y * 0.92718 - depth * 0.13486))
        }
        var field = WolfField(size: pixels)
        func blob(_ p: Point, _ rx: Double, _ ry: Double) {
            field.merge(center: project(p), rx: rx * 0.43, ry: ry * 0.43)
        }
        func segment(_ a: Point, _ b: Point, _ r1: Double, _ r2: Double, steps: Int = 3) {
            for i in 0...steps {
                let u = Double(i) / Double(steps)
                let r = r1 + (r2 - r1) * u
                blob(a + (b - a) * u, r, r * 0.96)
            }
        }

        blob(hip, 0.31, 0.27)
        blob(hip + (chest - hip) * 0.35, 0.29, 0.26)
        blob(hip + (chest - hip) * 0.7, 0.28, 0.26)
        blob(chest, 0.30, 0.28)
        blob(chest + (head - chest) * 0.45, 0.21, 0.22)
        blob(chest + (head - chest) * 0.75, 0.19, 0.20)

        // Two equal-length bones per leg, with opposite bends at the elbow and knee.
        func leg(_ start: Point, _ paw: Point, front: Bool) {
            let delta = paw - start
            let length = front ? 0.31 : 0.28
            let reach = min(2 * length - 0.015, max(0.02, hypot(delta.x, delta.y)))
            let bend = acos(reach / (2 * length)) * (front ? -1.0 : 1.0)
            let angle = atan2(delta.y, delta.x) + bend
            let joint = start + Point(cos(angle) * length, sin(angle) * length, delta.z / 2)
            segment(start, joint, front ? 0.12 : 0.15, 0.095)
            segment(joint, paw, 0.095, 0.082)
        }
        for side in [-1.0, 1.0] {
            let lift = side > 0 ? focus * 0.08 : 0
            leg(chest + Point(0.07, -0.12, side * 0.17),
                Point(0.24 + lift, 0.05 + hop * 0.6 + lift, side * 0.16), front: true)
            leg(hip + Point(-0.07, -0.08, side * 0.18), Point(-0.39, 0.05, side * 0.22), front: false)
        }

        let wag = sin(t * 2.8) * (0.32 - focus * 0.2) + joy * sin(t * 13.5) * 0.43
        let lift = 0.9 + joy * 0.35 - focus * 0.12 + sin(t * 2.8) * 0.1
        for i in 1...12 {
            let u = Double(i) / 12
            let curl = u * (0.66 - joy * 0.22 + focus * 0.16) * 1.48
            let tail = Point(hip.x - 0.23 - sin(curl) * 0.5 * u,
                             max(0.09, hip.y + lift * u * 0.64 - u * u * 0.18),
                             sin(u * 2.4) * wag * 0.48)
            let r = 0.095 + sin(u * .pi) * 0.082
            blob(tail, r, r * 0.95)
        }

        blob(head, 0.285, 0.26)
        for side in [-1.0, 1.0] {
            blob(local(0, -0.05, side * 0.16), 0.15, 0.13)
            let perk = 0.58 + joy * 0.012 - focus * 0.016 + 0.012 * sin(t * 4 + side)
            segment(local(-0.04, 0.17, side * 0.16), local(-0.08, perk, side * 0.20), 0.11, 0.036, steps: 4)
        }
        let nose = local(0.38, -0.07 + pitch * 0.24, 0)
        segment(local(0.21, -0.05 + pitch * 0.16, 0), nose, 0.14, 0.076)
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: size, y: size)
        field.paint(in: context)
        func oval(_ p: CGPoint, _ x: Double, _ y: Double, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: p.x - x, y: p.y - y, width: x * 2, height: y * 2))
        }
        let amber = CGColor(red: 0.96, green: 0.77, blue: 0.42, alpha: 1)
        let total = yaw + headYaw
        let blink = max(0, 1 - abs(t.truncatingRemainder(dividingBy: 3.6) - 3.42) / 0.13)
        for side in [-1.0, 1.0] {
            let facing = sin(total) * 0.88 + side * cos(total) * 0.47
            if facing < 0.06 { continue }
            let eye = project(local(0.215, 0.055 + pitch * 0.15, side * 0.135))
            let rx = 0.041 * max(0.32, min(1, facing / 0.88))
            let ry = 0.041 * (1 - max(blink, joy)) * (1 - focus * 0.14)
            if ry < 0.011 {
                context.setStrokeColor(amber)
                context.setLineWidth(0.015)
                context.setLineCap(.round)
                context.move(to: CGPoint(x: eye.x - rx * 0.85, y: eye.y))
                context.addQuadCurve(to: CGPoint(x: eye.x + rx * 0.85, y: eye.y),
                                     control: CGPoint(x: eye.x, y: eye.y + (joy > 0.5 ? -0.036 : 0.026)))
                context.strokePath()
            } else {
                oval(eye, rx, ry, amber)
                oval(eye, rx * 0.5, ry * 0.54, CGColor(red: 0.1, green: 0.09, blue: 0.17, alpha: 1))
                oval(CGPoint(x: eye.x + rx * 0.22, y: eye.y - ry * 0.28), rx * 0.18, ry * 0.18, CGColor(gray: 1, alpha: 1))
            }
        }
        if sin(total) > -0.15 {
            oval(project(nose), 0.019, 0.013, CGColor(red: 0.91, green: 0.77, blue: 0.7, alpha: 1))
        }
    }
}

/// Smooth union of the projected ellipsoids. Evaluate just the local bounds of
/// each bone, including the sticker edge, instead of testing every bone at every pixel.
private struct WolfField {
    let size: Int
    var distances: [Float]
    init(size: Int) {
        self.size = size
        distances = Array(repeating: 1_000, count: size * size)
    }

    mutating func merge(center: CGPoint, rx: Double, ry: Double) {
        let scale = Float(size)
        let x = Float(center.x) * scale - 0.5, y = Float(center.y) * scale - 0.5
        let w = Float(rx) * scale, h = Float(ry) * scale
        let radius = min(w, h), blend = scale * 0.036
        let margin = scale * 0.082 + 2
        let left = max(0, Int(x - w - margin)), right = min(size, Int(x + w + margin) + 1)
        let top = max(0, Int(y - h - margin)), bottom = min(size, Int(y + h + margin) + 1)
        guard left < right, top < bottom else { return }
        for row in top..<bottom {
            let dy = (Float(row) - y) / h
            for col in left..<right {
                let dx = (Float(col) - x) / w
                let d = ((dx * dx + dy * dy).squareRoot() - 1) * radius
                let index = row * size + col
                let old = distances[index]
                let overlap = max(0, blend - abs(old - d))
                distances[index] = min(old, d) - overlap * overlap * 0.25 / blend
            }
        }
    }

    func paint(in context: CGContext) {
        // Coverage in physical pixels keeps the cream keyline crisp at tab size.
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let outline = Float(size) * 0.025
        for row in 0..<size {
            let shade = max(0, min(1, (0.84 - Float(row) / Float(size)) * 1.6))
            let red = 19 + 24 * shade, green = 15 + 21 * shade, blue = 33 + 37 * shade
            for col in 0..<size {
                let i = row * size + col
                let d = distances[i]
                guard d < outline + 0.5 else { continue }
                let a = min(1, outline + 0.5 - d)
                let edge = min(1, max(0, 0.5 + d))
                rgba[4 * i] = UInt8((red + (246 - red) * edge) * a)
                rgba[4 * i + 1] = UInt8((green + (243 - green) * edge) * a)
                rgba[4 * i + 2] = UInt8((blue + (236 - blue) * edge) * a)
                rgba[4 * i + 3] = UInt8(255 * a)
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return }
        context.saveGState()
        context.translateBy(x: 0, y: 1)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.restoreGState()
    }
}

struct DuskWolf: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("wolfMotion") private var motion = true
    @State private var visible = false
    var thinking = false
    var greeted: Date?
    var gaze = 0.0

    var body: some View {
        let moving = motion && !reduceMotion
        let paused = !moving || !visible || phase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: paused)) { clock in
            let elapsed = greeted.map { clock.date.timeIntervalSince($0) } ?? 2
            let joy = moving ? max(0, min(1, elapsed * 7, (1.3 - elapsed) * 4)) : 0
            let rig = WolfRig(time: moving ? clock.date.timeIntervalSinceReferenceDate : 0,
                              joy: joy, focus: thinking ? 1 : 0, gaze: moving ? gaze : 0)
            Canvas(rendersAsynchronously: true) { context, size in
                let side = min(size.width, size.height)
                let pixels = min(256, max(64, Int((side * scale).rounded())))
                context.withCGContext { rig.draw(in: $0, size: side, pixels: pixels) }
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Larger wolves turn towards a finger and perk up when petted.
struct PlayfulWolf: View {
    @State private var greeted: Date?
    @GestureState private var gaze = 0.0
    let size: CGFloat

    var body: some View {
        Button { greeted = Date() } label: {
            DuskWolf(greeted: greeted, gaze: gaze)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("摸摸小狼")
        .simultaneousGesture(DragGesture(minimumDistance: 3).updating($gaze) { drag, value, _ in
            value = max(-1, min(1, 2 * drag.location.x / size - 1))
        })
    }
}
