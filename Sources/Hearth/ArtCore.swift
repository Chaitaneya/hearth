import AppKit
import QuartzCore

// MARK: - Small geometry / colour helpers

@inline(__always) func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
    func a(_ alpha: CGFloat) -> NSColor { withAlphaComponent(alpha) }
    func mix(_ other: NSColor, _ f: CGFloat) -> NSColor { blended(withFraction: f, of: other) ?? self }
    var darker: NSColor { mix(.black, 0.28) }
    var lighter: NSColor { mix(.white, 0.25) }
}

func gradient(_ colors: NSColor..., at locations: [CGFloat]? = nil) -> NSGradient {
    if let locations {
        return NSGradient(colors: colors, atLocations: locations, colorSpace: .sRGB)!
    }
    return NSGradient(colors: colors)!
}

/// Deterministic RNG so every art asset renders identically on every launch.
struct Rand: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x632B_E59B_D9B4_E019
        state = next() ^ seed
        _ = next()
    }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(UInt64(1) << 53) }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * unit() }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
}

extension NSBezierPath {
    static func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    }
    static func rrect(_ r: CGRect, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    }
    static func poly(_ pts: [CGPoint], close: Bool = true) -> NSBezierPath {
        let p = NSBezierPath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        for q in pts.dropFirst() { p.line(to: q) }
        if close { p.close() }
        return p
    }
    static func segment(_ a: CGPoint, _ b: CGPoint) -> NSBezierPath {
        let p = NSBezierPath(); p.move(to: a); p.line(to: b); return p
    }
    /// Quadratic curve expressed as a cubic.
    func quad(to p: CGPoint, _ c: CGPoint) {
        let s = currentPoint
        curve(to: p,
              controlPoint1: P(s.x + 2 / 3 * (c.x - s.x), s.y + 2 / 3 * (c.y - s.y)),
              controlPoint2: P(p.x + 2 / 3 * (c.x - p.x), p.y + 2 / 3 * (c.y - p.y)))
    }
}

/// A drawable part used by the "sticker outline" technique: every part's outline
/// is stroked first, then every part is filled, so internal seams disappear and
/// only the silhouette keeps a clean outline.
enum Part {
    case fill(NSBezierPath, NSColor)
    case grad(NSBezierPath, NSGradient, CGFloat)
    case line(NSBezierPath, CGFloat, NSColor)
}

enum Art {
    nonisolated(unsafe) static var scale: CGFloat = 2

    static func image(_ size: CGSize, scale s: CGFloat? = nil, _ draw: (CGContext) -> Void) -> CGImage {
        let sc = s ?? scale
        let w = max(1, Int((size.width * sc).rounded(.up)))
        let h = max(1, Int((size.height * sc).rounded(.up)))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: sc, y: sc)
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    static func outlined(_ parts: [Part], _ color: NSColor, _ w: CGFloat) {
        color.setStroke()
        for part in parts {
            switch part {
            case .fill(let p, _), .grad(let p, _, _):
                p.lineWidth = w * 2; p.lineJoinStyle = .round; p.stroke()
            case .line(let p, let lw, _):
                p.lineWidth = lw + w * 2; p.lineCapStyle = .round; p.lineJoinStyle = .round; p.stroke()
            }
        }
        for part in parts {
            switch part {
            case .fill(let p, let c): c.setFill(); p.fill()
            case .grad(let p, let g, let angle): g.draw(in: p, angle: angle)
            case .line(let p, let lw, let c):
                p.lineWidth = lw; p.lineCapStyle = .round; p.lineJoinStyle = .round; c.setStroke(); p.stroke()
            }
        }
    }

    /// Elliptical radial gradient fill.
    static func radial(_ ctx: CGContext, center: CGPoint, rx: CGFloat, ry: CGFloat, _ g: NSGradient) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: rx, y: ry)
        g.draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: 1, options: [])
        ctx.restoreGState()
    }

    /// Soft round glow sprite (used for particles, lights and halos).
    static func glow(_ size: CGFloat, _ color: NSColor, core: NSColor? = nil, hardness: CGFloat = 0.35) -> CGImage {
        image(CGSize(width: size, height: size)) { ctx in
            let g: NSGradient
            if let core {
                g = gradient(core, color, color.a(color.alphaComponent * 0.35), color.a(0), at: [0, hardness * 0.5, hardness + 0.2, 1])
            } else {
                g = gradient(color, color.a(color.alphaComponent * 0.5), color.a(0), at: [0, hardness, 1])
            }
            radial(ctx, center: P(size / 2, size / 2), rx: size / 2, ry: size / 2, g)
        }
    }

    /// Tall, soft teardrop used for flame tongues.
    static let flameSprite: CGImage = image(CGSize(width: 36, height: 54)) { ctx in
        let g = gradient(.white, NSColor.white.a(0.55), NSColor.white.a(0), at: [0, 0.4, 1])
        radial(ctx, center: P(18, 20), rx: 17, ry: 26, g)
    }

    static let dotSprite: CGImage = glow(10, .white, core: .white, hardness: 0.5)

    static let sparkleSprite: CGImage = image(CGSize(width: 18, height: 18)) { ctx in
        let c = P(9, 9)
        let p = NSBezierPath()
        for i in 0..<8 {
            let ang = CGFloat(i) * .pi / 4 + .pi / 2
            let r: CGFloat = i % 2 == 0 ? 8.5 : 2.2
            let q = P(c.x + cos(ang) * r, c.y + sin(ang) * r)
            if i == 0 { p.move(to: q) } else { p.line(to: q) }
        }
        p.close()
        NSColor.white.setFill(); p.fill()
        radial(ctx, center: c, rx: 5, ry: 5, gradient(.white, NSColor.white.a(0)))
    }

    static let confettiSprite: CGImage = image(CGSize(width: 8, height: 4.5)) { _ in
        NSColor.white.setFill()
        NSBezierPath.rrect(CGRect(x: 0, y: 0, width: 8, height: 4.5), 1).fill()
    }

    static let heartSprite: CGImage = image(CGSize(width: 18, height: 16)) { _ in
        let p = NSBezierPath()
        p.move(to: P(9, 1.5))
        p.curve(to: P(1, 10.5), controlPoint1: P(5, 4.5), controlPoint2: P(1, 6.5))
        p.curve(to: P(9, 12), controlPoint1: P(1, 15.5), controlPoint2: P(7, 16))
        p.curve(to: P(17, 10.5), controlPoint1: P(11, 16), controlPoint2: P(17, 15.5))
        p.curve(to: P(9, 1.5), controlPoint1: P(17, 6.5), controlPoint2: P(13, 4.5))
        p.close()
        Art.outlined([.grad(p, gradient(NSColor(hex: 0xe8435a), NSColor(hex: 0xff8fa3)), 90)], NSColor(hex: 0x9e1f35), 0.9)
        NSColor.white.a(0.7).setFill()
        NSBezierPath.oval(5.5, 10.5, 1.8, 1.3).fill()
    }

    static func savePNG(_ img: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: img)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try data.write(to: url)
    }

    /// Composite several full-size layers into one image (used for previews / share card).
    static func compose(_ size: CGSize, _ parts: [(CGImage, CGRect)]) -> CGImage {
        image(size) { ctx in
            for (img, r) in parts { ctx.draw(img, in: r) }
        }
    }
}

// MARK: - Layer helpers

@MainActor
enum L {
    /// Ambient animations never need the display's 120 Hz. Capping them lets the
    /// window server composite these windows a handful of times per second.
    nonisolated static let ambientFPS: Float = 20

    @discardableResult
    static func cap<A: CAAnimation>(_ a: A, _ fps: Float = ambientFPS) -> A {
        a.preferredFrameRateRange = CAFrameRateRange(minimum: max(8, fps / 2), maximum: fps, preferred: fps)
        return a
    }

    static func image(_ img: CGImage, frame: CGRect) -> CALayer {
        let l = CALayer()
        l.contents = img
        l.contentsScale = Art.scale
        l.frame = frame
        l.contentsGravity = .resize
        l.magnificationFilter = .nearest
        return l
    }

    /// Random, smooth flicker on any key path (render-server driven; zero app CPU).
    static func flicker(_ layer: CALayer, key: String = "opacity", min lo: CGFloat, max hi: CGFloat,
                        duration: CFTimeInterval, seed: UInt64, steps: Int = 9) {
        var r = Rand(seed)
        var values: [CGFloat] = (0..<steps).map { _ in r.range(lo, hi) }
        values.append(values[0])
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.duration = duration
        a.calculationMode = .cubic
        a.repeatCount = .infinity
        a.timeOffset = Double(r.range(0, CGFloat(duration)))
        layer.add(cap(a, 15), forKey: "flicker-\(key)")
    }

    static func pulse(_ layer: CALayer, key: String, from: CGFloat, to: CGFloat, duration: CFTimeInterval, offset: CFTimeInterval = 0) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.timeOffset = offset
        layer.add(cap(a, 15), forKey: "pulse-\(key)")
    }

    static func noActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    static func pause(_ layer: CALayer) {
        guard layer.speed != 0 else { return }
        let t = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = t
    }

    static func resume(_ layer: CALayer) {
        guard layer.speed == 0 else { return }
        let paused = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
    }
}

@MainActor
func after(_ seconds: Double, _ f: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { f() } }
}
