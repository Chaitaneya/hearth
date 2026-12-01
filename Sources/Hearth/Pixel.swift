import AppKit

/// Points per art pixel. Every sprite is authored on a tiny grid and displayed
/// with nearest-neighbour scaling, so pixels stay crisp and textures stay tiny.
let PX: CGFloat = 3

/// ARGB colour.
@inline(__always) func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> UInt32 {
    (UInt32((max(0, min(1, a)) * 255).rounded()) << 24) | (hex & 0xFF_FFFF)
}

func mixc(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> UInt32 {
    func ch(_ c: UInt32, _ s: UInt32) -> CGFloat { CGFloat((c >> s) & 0xFF) }
    let r = ch(a, 16) + (ch(b, 16) - ch(a, 16)) * t
    let g = ch(a, 8) + (ch(b, 8) - ch(a, 8)) * t
    let bl = ch(a, 0) + (ch(b, 0) - ch(a, 0)) * t
    return (a & 0xFF00_0000) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(bl)
}
func darken(_ c: UInt32, _ t: CGFloat = 0.25) -> UInt32 { mixc(c, 0xFF00_0000, t) }
func lighten(_ c: UInt32, _ t: CGFloat = 0.3) -> UInt32 { mixc(c, 0xFFFF_FFFF, t) }

/// A 1-bit shape on the pixel grid (y grows upwards).
struct Mask {
    let w: Int, h: Int
    var bits: [Bool]

    init(_ w: Int, _ h: Int) { self.w = w; self.h = h; bits = Array(repeating: false, count: w * h) }

    subscript(x: Int, y: Int) -> Bool {
        get { x >= 0 && y >= 0 && x < w && y < h && bits[y * w + x] }
        set { if x >= 0 && y >= 0 && x < w && y < h { bits[y * w + x] = newValue } }
    }

    mutating func each(_ test: (CGFloat, CGFloat) -> Bool) {
        for y in 0..<h { for x in 0..<w where test(CGFloat(x) + 0.5, CGFloat(y) + 0.5) { bits[y * w + x] = true } }
    }
    mutating func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
        each { x, y in let dx = (x - cx) / rx, dy = (y - cy) / ry; return dx * dx + dy * dy <= 1 }
    }
    mutating func rect(_ x0: Int, _ y0: Int, _ rw: Int, _ rh: Int) {
        for y in y0..<(y0 + rh) { for x in x0..<(x0 + rw) { self[x, y] = true } }
    }
    mutating func poly(_ pts: [CGPoint]) {
        each { x, y in
            var inside = false
            var j = pts.count - 1
            for i in 0..<pts.count {
                let a = pts[i], b = pts[j]
                if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                j = i
            }
            return inside
        }
    }
    /// Thick polyline made of discs.
    mutating func chain(_ pts: [CGPoint], r: CGFloat) {
        guard pts.count > 1 else { if let p = pts.first { ellipse(p.x, p.y, r, r) }; return }
        var samples: [CGPoint] = []
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let n = max(1, Int(hypot(b.x - a.x, b.y - a.y) * 3))
            for k in 0...n { let t = CGFloat(k) / CGFloat(n); samples.append(P(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)) }
        }
        each { x, y in samples.contains { hypot($0.x - x, $0.y - y) <= r } }
    }
    /// Stamp a character pattern (rows top→bottom). Any char other than "." is set.
    mutating func pattern(_ rows: [String], at x0: Int, _ y0: Int) {
        for (ri, row) in rows.enumerated() {
            let y = y0 + rows.count - 1 - ri
            for (ci, ch) in row.enumerated() where ch != "." { self[x0 + ci, y] = true }
        }
    }
    func topY(_ x: Int) -> Int? { (0..<h).reversed().first { self[x, $0] } }
    func union(_ o: Mask) -> Mask { var m = self; for i in 0..<bits.count where o.bits[i] { m.bits[i] = true }; return m }
}

struct Canvas {
    let w: Int, h: Int
    var px: [UInt32]

    init(_ w: Int, _ h: Int) { self.w = w; self.h = h; px = Array(repeating: 0, count: w * h) }

    subscript(x: Int, y: Int) -> UInt32 {
        get { (x >= 0 && y >= 0 && x < w && y < h) ? px[y * w + x] : 0 }
        set { if x >= 0 && y >= 0 && x < w && y < h { px[y * w + x] = newValue } }
    }

    /// Paint a mask with a 1px outline around it (drawn over whatever is below),
    /// then fill it with a per-pixel colour.
    mutating func draw(_ m: Mask, outline: UInt32? = nil, _ color: (Int, Int) -> UInt32?) {
        if let o = outline {
            for y in 0..<h { for x in 0..<w where !m[x, y] && (m[x - 1, y] || m[x + 1, y] || m[x, y - 1] || m[x, y + 1]) {
                self[x, y] = o
            } }
        }
        for y in 0..<h { for x in 0..<w where m[x, y] { if let c = color(x, y) { self[x, y] = c } } }
    }
    mutating func fill(_ m: Mask, _ c: UInt32, outline: UInt32? = nil) { draw(m, outline: outline) { _, _ in c } }

    /// Stamp a pattern with a palette (rows top→bottom, "." = skip).
    mutating func pattern(_ rows: [String], at x0: Int, _ y0: Int, _ pal: [Character: UInt32]) {
        for (ri, row) in rows.enumerated() {
            let y = y0 + rows.count - 1 - ri
            for (ci, ch) in row.enumerated() { if let c = pal[ch] { self[x0 + ci, y] = c } }
        }
    }

    mutating func set(_ pts: [(Int, Int)], _ c: UInt32) { for (x, y) in pts { self[x, y] = c } }

    mutating func darkenWhere(_ m: Mask, _ t: CGFloat) {
        for i in 0..<px.count where m.bits[i] && px[i] >> 24 > 0 { px[i] = darken(px[i], t) }
    }

    func image() -> CGImage {
        var data = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let row = h - 1 - y
            for x in 0..<w {
                let c = px[y * w + x]
                let a = c >> 24
                guard a > 0 else { continue }
                let i = (row * w + x) * 4
                data[i] = UInt8(((c >> 16) & 0xFF) * a / 255)
                data[i + 1] = UInt8(((c >> 8) & 0xFF) * a / 255)
                data[i + 2] = UInt8((c & 0xFF) * a / 255)
                data[i + 3] = UInt8(a)
            }
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

enum Pix {
    /// Size in points of a pixel-art image.
    static func size(_ img: CGImage) -> CGSize { CGSize(width: CGFloat(img.width) * PX, height: CGFloat(img.height) * PX) }

    /// Nearest-neighbour upscale (for places that would otherwise smooth the pixels, e.g. NSImageView).
    static func upscale(_ img: CGImage, _ k: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: img.width * k, height: img.height * k, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width * k, height: img.height * k))
        return ctx.makeImage()!
    }

    /// Edge-aware shading: light on top/left edges, dark on bottom/right edges.
    static func shade(_ m: Mask, _ x: Int, _ y: Int, _ base: UInt32, _ light: UInt32, _ dark: UInt32) -> UInt32 {
        if !m[x, y - 1] || !m[x + 1, y] { return dark }
        if !m[x, y + 1] || !m[x - 1, y] { return light }
        return base
    }

    static func hash(_ x: Int, _ y: Int, _ s: Int = 0) -> Int {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ s &* 982_451_653)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Int(h ^ (h >> 16))
    }

    static let dot: CGImage = { var c = Canvas(2, 2); c.px = Array(repeating: rgb(0xFFFFFF), count: 4); return c.image() }()
    static let confetti: CGImage = { var c = Canvas(2, 1); c.px = [rgb(0xFFFFFF), rgb(0xFFFFFF)]; return c.image() }()
    static let sparkle: CGImage = {
        var c = Canvas(5, 5)
        c.pattern(["..w..", "..w..", "wwWww", "..w..", "..w.."], at: 0, 0, ["w": rgb(0xFFFFFF, 0.85), "W": rgb(0xFFFFFF)])
        return c.image()
    }()
    static let ember: CGImage = {
        var c = Canvas(2, 2)
        c.px = [rgb(0xFF8A2A), rgb(0xFFD04A), rgb(0xFFD04A), rgb(0xFFF3B0)]
        return c.image()
    }()
    static let heart: CGImage = {
        var c = Canvas(9, 8)
        var m = Mask(9, 8)
        m.pattern([".xx.xx.", "xxxxxxx", "xxxxxxx", ".xxxxx.", "..xxx..", "...x..."], at: 1, 1)
        c.draw(m, outline: rgb(0x7A1230)) { x, y in Pix.shade(m, x, y, rgb(0xFF5577), rgb(0xFF8FA6), rgb(0xE0365A)) }
        c[2, 5] = rgb(0xFFFFFF); c[3, 6] = rgb(0xFFE0E8)
        return c.image()
    }()
    static let exclaim: CGImage = {
        var c = Canvas(5, 10)
        var m = Mask(5, 10)
        m.pattern(["xx", "xx", "xx", "xx", "..", "xx"], at: 1, 2)
        c.fill(m, rgb(0xFFD84A), outline: rgb(0x3A1C0C))
        c[1, 7] = rgb(0xFFF3B0)
        return c.image()
    }()
    static let snow: CGImage = { var c = Canvas(1, 1); c.px = [rgb(0xFFFFFF)]; return c.image() }()
    static let zee: CGImage = {
        var c = Canvas(7, 7)
        var m = Mask(7, 7)
        m.pattern(["xxxxx", "...x.", "..x..", ".x...", "xxxxx"], at: 1, 1)
        c.fill(m, rgb(0xFFF4DC), outline: rgb(0x3A1C0C))
        return c.image()
    }()
}
