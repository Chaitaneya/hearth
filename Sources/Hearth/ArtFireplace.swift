import AppKit

/// Fireplace window: 264×240 pt = 88×80 art pixels. The fireplace itself is
/// 60 px wide, drawn at pixel offset (14, 5) so the glow has room around it.
enum FireGeo {
    static let size = CGSize(width: 264, height: 240)
    static let gw = 88, gh = 80
    static let ox = 14, oy = 5
    static let o = CGPoint(x: CGFloat(ox) * PX, y: CGFloat(oy) * PX)
    static func w(_ x: CGFloat, _ y: CGFloat) -> CGPoint { P(o.x + x, o.y + y) }

    static let hitRect = CGRect(x: o.x - 9, y: o.y, width: 198, height: 165)
    /// Flame flipbook covers the opening: local px x 14..45, y 5..34.
    static let flameRect = CGRect(x: CGFloat(ox + 14) * PX, y: CGFloat(oy + 5) * PX, width: 32 * PX, height: 30 * PX)

    /// Opening test in local pixel space (pixel centres).
    static func inOpening(_ fx: CGFloat, _ fy: CGFloat, grow g: CGFloat = 0) -> Bool {
        guard fy >= 4 else { return false }
        if fy <= 27 { return abs(fx - 30) <= 16 + g }
        let dx = (fx - 30) / (16 + g), dy = (fy - 27) / (8 + g)
        return dx * dx + dy * dy <= 1
    }

    static func garlandY(_ lx: CGFloat) -> CGFloat {
        let u = ((lx + 3) / 22).truncatingRemainder(dividingBy: 1)
        return 50.5 - 2.6 * sin(.pi * u)
    }
    static let garlandLights: [CGPoint] = stride(from: CGFloat(1), to: 62, by: 6).map { lx in
        P((CGFloat(ox) + lx + 0.5) * PX, (CGFloat(oy) + garlandY(lx) - 0.5) * PX)
    }
}

enum FireArt {
    static let O = rgb(0x2C1A12)

    static func base() -> CGImage {
        var c = Canvas(FireGeo.gw, FireGeo.gh)
        let ox = FireGeo.ox, oy = FireGeo.oy
        func L(_ m: inout Mask, _ x: Int, _ y: Int, _ w: Int, _ h: Int) { m.rect(ox + x, oy + y, w, h) }

        // floor shadow
        var sh = Mask(c.w, c.h); sh.ellipse(CGFloat(ox) + 30, CGFloat(oy) - 0.5, 36, 3)
        c.fill(sh, rgb(0x000000, 0.25))

        // hearth slab
        var slab = Mask(c.w, c.h); L(&slab, -2, 0, 64, 4)
        c.draw(slab, outline: O) { x, y in
            let ly = y - oy, lx = x - ox
            if ly == 3 { return rgb(0xCFC5BA) }
            if lx % 11 == 0 { return rgb(0x6E645D) }
            return ly == 2 ? rgb(0xAAA096) : rgb(0x8C8179)
        }

        // brick chimney breast
        var body = Mask(c.w, c.h); L(&body, 2, 4, 56, 44)
        let bricks: [UInt32] = [0xB5523A, 0xA84A33, 0xC0603F, 0x9E4430, 0xB85A40, 0xAD5036]
        c.draw(body, outline: O) { x, y in
            let lx = x - ox - 2, ly = y - oy - 4
            let row = ly / 3, within = ly % 3
            let off = row % 2 == 0 ? 0 : 4
            let bx = (lx + off) % 8
            if within == 2 || bx == 7 { return rgb(0x5E2A1F) }
            var col = rgb(bricks[Pix.hash(row, (lx + off) / 8, 3) % bricks.count])
            if within == 1 && bx == 0 { col = lighten(col, 0.18) }
            if within == 0 { col = darken(col, 0.08) }
            if lx < 3 || lx > 52 { col = darken(col, 0.22) }
            if ly > 39 { col = darken(col, 0.18) }
            // warm firelight on bricks near the opening
            let d = hypot(CGFloat(lx) - 28, CGFloat(ly) - 8)
            if d < 30 { col = mixc(col, rgb(0xFF9A50), (30 - d) / 30 * 0.22) }
            return col
        }

        // corbels under the mantel
        var corb = Mask(c.w, c.h); L(&corb, 1, 44, 4, 4); L(&corb, 55, 44, 4, 4)
        c.draw(corb, outline: O) { x, y in Pix.shade(corb, x, y, rgb(0x7A4A28), rgb(0x9A6236), rgb(0x5A3018)) }

        // firebox interior
        var open = Mask(c.w, c.h)
        open.each { fx, fy in FireGeo.inOpening(fx - CGFloat(ox), fy - CGFloat(oy)) }
        c.draw(open) { x, y in
            let lx = x - ox, ly = y - oy
            if ly <= 5 { return rgb(0x4A1E0E) }
            if ly <= 7 { return rgb(0x2E130A) }
            let brickLine = (ly % 4 == 0) || ((lx + (ly / 4 % 2) * 3) % 6 == 0)
            let top = ly > 26 ? 0.35 : 0.0
            return darken(brickLine ? rgb(0x26110A) : rgb(0x1A0C07), top)
        }
        // stone arch ring + keystone
        var ring = Mask(c.w, c.h)
        ring.each { fx, fy in
            let lx = fx - CGFloat(ox), ly = fy - CGFloat(oy)
            return FireGeo.inOpening(lx, ly, grow: 3) && !FireGeo.inOpening(lx, ly)
        }
        c.draw(ring, outline: O) { x, y in
            let ly = y - oy
            if (ly == 13 || ly == 21) { return rgb(0x9C8C78) }
            return Pix.shade(ring, x, y, rgb(0xD9CCB8), rgb(0xF0E7D8), rgb(0xB5A58E))
        }
        var key = Mask(c.w, c.h); L(&key, 27, 34, 6, 6)
        c.draw(key, outline: O) { x, y in Pix.shade(key, x, y, rgb(0xE6DCCB), rgb(0xFAF4EA), rgb(0xC2B39C)) }
        // iron grate
        let iron = rgb(0x1A1412)
        for lx in 18...42 { c[ox + lx, oy + 5] = iron }
        for lx in stride(from: 19, through: 41, by: 4) { for ly in 5...9 { c[ox + lx, oy + ly] = iron } }

        // stockings
        stocking(&c, x: ox + 4, top: oy + 47, main: 0xD8343E)
        stocking(&c, x: ox + 47, top: oy + 47, main: 0x2F8A4E)

        // mantel shelf
        var mantel = Mask(c.w, c.h); L(&mantel, -3, 48, 66, 5)
        c.draw(mantel, outline: O) { x, y in
            switch y - oy {
            case 52: return rgb(0xC48E58)
            case 48: return rgb(0x5E3219)
            default: return Pix.hash(x, y, 9) % 9 == 0 ? rgb(0x734322) : rgb(0x8E5832)
            }
        }

        // garland
        var gar = Mask(c.w, c.h)
        let pts = stride(from: CGFloat(-3), through: 63, by: 1).map { P(CGFloat(ox) + $0 + 0.5, CGFloat(oy) + FireGeo.garlandY($0)) }
        gar.chain(pts, r: 1.55)
        let greens: [UInt32] = [0x2E6B3A, 0x3E8A4A, 0x4FA35A, 0x357A42]
        c.draw(gar, outline: rgb(0x173D22)) { x, y in
            if !gar[x, y + 1] && Pix.hash(x, y, 1) % 3 == 0 { return rgb(0x7CCB7E) }
            return rgb(greens[Pix.hash(x, y, 2) % greens.count])
        }
        for lx in stride(from: 0, through: 62, by: 5) {
            let y = Int(FireGeo.garlandY(CGFloat(lx)).rounded(.down)) - 1
            c[ox + lx, oy + y] = rgb(0xE0303A)
        }
        for lx in [19, 41] { bow(&c, cx: ox + lx, y: oy + 50, color: 0xE0303A) }
        return c.image()
    }

    static func stocking(_ c: inout Canvas, x: Int, top: Int, main: UInt32) {
        let rows = [
            "WWWWWWWW..",
            "WWWWWWWW..",
            "wwwwwwww..",
            ".RRRRRR...",
            ".RRRRRr...",
            ".SSSSSS...",
            ".RRRRRr...",
            ".RRRRRr...",
            ".SSSSSS...",
            ".RRRRRr...",
            ".RRRRRRRR.",
            ".RRRRRRRWW",
            ".WRRRRRRWW",
            "..WRRRRWW.",
        ]
        var m = Mask(c.w, c.h)
        m.pattern(rows, at: x, top - rows.count + 1)
        c.draw(m, outline: O) { _, _ in nil }
        c.pattern(rows, at: x, top - rows.count + 1, [
            "W": rgb(0xFAF5EE), "w": rgb(0xE6DDD0), "S": rgb(0xFAF5EE),
            "R": rgb(main), "r": darken(rgb(main), 0.22),
        ])
        c[x + 4, top + 1] = rgb(0xE8B94A)
    }

    static func bow(_ c: inout Canvas, cx: Int, y: Int, color: UInt32) {
        let rows = [".RR.RR.", "R..K..R", ".RRKRR.", "..R.R.."]
        var m = Mask(c.w, c.h)
        m.pattern(rows, at: cx - 3, y - 1)
        c.draw(m, outline: darken(rgb(color), 0.55)) { _, _ in nil }
        c.pattern(rows, at: cx - 3, y - 1, ["R": rgb(color), "K": lighten(rgb(color), 0.25)])
    }

    static func logs() -> CGImage {
        var c = Canvas(FireGeo.gw, FireGeo.gh)
        let ox = CGFloat(FireGeo.ox), oy = CGFloat(FireGeo.oy)
        func log(_ a: CGPoint, _ b: CGPoint, capAtB: Bool) {
            var m = Mask(c.w, c.h)
            m.chain([P(ox + a.x, oy + a.y), P(ox + b.x, oy + b.y)], r: 1.9)
            c.draw(m, outline: O) { x, y in
                if !m[x, y + 1] { return Pix.hash(x, y, 4) % 3 == 0 ? rgb(0xFFB347) : rgb(0xE07A2E) }
                if !m[x, y - 1] { return rgb(0x3E2213) }
                return Pix.hash(x, y, 5) % 5 == 0 ? rgb(0x4E2C18) : rgb(0x6B3E22)
            }
            let e = capAtB ? b : a
            var cap = Mask(c.w, c.h)
            cap.ellipse(ox + e.x, oy + e.y, 1.6, 2.1)
            c.draw(cap, outline: O) { x, y in
                abs(CGFloat(x) + 0.5 - (ox + e.x)) < 0.8 && abs(CGFloat(y) + 0.5 - (oy + e.y)) < 0.8 ? rgb(0xB07848) : rgb(0xE8BC88)
            }
        }
        log(P(20, 10.5), P(40, 10.5), capAtB: true)
        log(P(17, 7.2), P(36, 9.4), capAtB: false)
        log(P(25, 9.6), P(44, 7.2), capAtB: true)
        // glowing ember bed
        for lx in 17...43 {
            let h = Pix.hash(lx, 1, 7) % 4
            c[Int(ox) + lx, Int(oy) + 5] = rgb([0xFF6A20, 0xFFB347, 0xE0401A, 0xFFD04A][h])
        }
        return c.image()
    }

    // MARK: Smooth light (soft glows look lovely around crisp pixels)

    static func halo() -> CGImage {
        Art.image(FireGeo.size) { ctx in
            Art.radial(ctx, center: FireGeo.w(90, 55), rx: 132, ry: 112,
                       gradient(NSColor(hex: 0xff9a50).a(0.42), NSColor(hex: 0xff8040).a(0.16), NSColor(hex: 0xff7030).a(0), at: [0, 0.55, 1]))
            Art.radial(ctx, center: FireGeo.w(90, 3), rx: 125, ry: 16, gradient(NSColor(hex: 0xffa060).a(0.35), NSColor(hex: 0xff8040).a(0)))
        }
    }

    static func firelight() -> CGImage {
        Art.image(FireGeo.size) { ctx in
            Art.radial(ctx, center: FireGeo.w(90, 40), rx: 120, ry: 100,
                       gradient(NSColor(hex: 0xffb060).a(0.18), NSColor(hex: 0xff9040).a(0.06), NSColor(hex: 0xff9040).a(0), at: [0, 0.5, 1]))
        }
    }

    static func embers() -> CGImage {
        Art.image(FireGeo.size) { ctx in
            Art.radial(ctx, center: FireGeo.w(90, 22), rx: 50, ry: 14,
                       gradient(NSColor(hex: 0xffc060).a(0.55), NSColor(hex: 0xff6a20).a(0.22), NSColor(hex: 0xff4010).a(0), at: [0, 0.45, 1]))
        }
    }

    // MARK: Pixel flames

    /// One frame of a seamless flame loop (t in 0..<1), quantised to a 5-colour fire palette.
    static func flameFrame(_ t: CGFloat) -> CGImage {
        var c = Canvas(32, 30)
        let tau = 2 * CGFloat.pi
        let tongues: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (16, 22, 7, 0), (9.5, 14, 4.6, 2.1), (22.5, 15, 4.6, 4.2), (12.5, 18, 4, 1.3), (19.5, 19, 4, 3.4),
        ]
        let licks: [(CGFloat, CGFloat)] = [(0, 15), (0.5, 18), (0.27, 12.5)]
        for y in 0..<30 {
            for x in 0..<32 {
                let fx = CGFloat(x) + 0.5, fy = CGFloat(y) + 0.5
                guard FireGeo.inOpening(fx + 14, fy + 5) else { continue }
                var heat: CGFloat = 0
                for (bx, H, W, ph) in tongues {
                    let h = H * (1 + 0.2 * sin(tau * t + ph) + 0.08 * sin(2 * tau * t + 2 * ph))
                    let v = (fy - 1) / h
                    guard v >= 0, v <= 1 else { continue }
                    let lean = 1.8 * sin(tau * t + ph * 1.3)
                    let xc = bx + lean * v * v
                    let hw = W * pow(1 - v, 0.8) + 0.3
                    let d = abs(fx - xc) / hw
                    guard d < 1 else { continue }
                    heat = max(heat, (1 - d) * (1 - 0.7 * v) + 0.12)
                }
                for (k, lx) in licks {
                    let u = (t + k).truncatingRemainder(dividingBy: 1)
                    let ly = 14 + u * 13
                    let r = 1.6 * (1 - u)
                    if hypot(fx - lx - sin(tau * u) , fy - ly) < r { heat = max(heat, 0.3) }
                }
                let col: UInt32
                switch heat {
                case 0.82...: col = rgb(0xFFF6C8)
                case 0.64...: col = rgb(0xFFD84A)
                case 0.44...: col = rgb(0xFF9A2E)
                case 0.24...: col = rgb(0xF0501E)
                case 0.12...: col = rgb(0xB02814, 0.9)
                default: continue
                }
                c[x, y] = col
            }
        }
        return c.image()
    }

    /// Window rect of the flare layer: tall flames that spill up out of the arch
    /// when the fire is poked repeatedly (local px x 10..49, y 5..56).
    static let flareRect = CGRect(x: CGFloat(FireGeo.ox + 10) * PX, y: CGFloat(FireGeo.oy + 5) * PX, width: 40 * PX, height: 52 * PX)

    static func flareFrame(_ t: CGFloat) -> CGImage {
        var c = Canvas(40, 52)
        let tau = 2 * CGFloat.pi
        let tongues: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (20, 44, 9, 0.4), (13.5, 33, 6, 2.5), (26.5, 35, 6, 4.6), (16.5, 39, 5, 1.6), (23.5, 41, 5, 3.7),
        ]
        for y in 0..<52 {
            for x in 0..<40 {
                let lx = CGFloat(x) + 10.5, ly = CGFloat(y) + 5.5
                // only the part that rises above the normal fire, and only out of the arch
                guard ly >= 12, FireGeo.inOpening(lx, ly) || (ly >= 28 && abs(lx - 30) <= 13) else { continue }
                let fx = CGFloat(x) + 0.5, fy = CGFloat(y) + 0.5
                var heat: CGFloat = 0
                for (bx, H, W, ph) in tongues {
                    let h = H * (1 + 0.16 * sin(tau * t + ph) + 0.07 * sin(2 * tau * t + 2 * ph))
                    let v = (fy - 1) / h
                    guard v >= 0, v <= 1 else { continue }
                    let lean = 2.4 * sin(tau * t + ph * 1.3)
                    let xc = bx + lean * v * v
                    let hw = W * pow(1 - v, 0.85) + 0.3
                    let d = abs(fx - xc) / hw
                    guard d < 1 else { continue }
                    heat = max(heat, (1 - d) * (1 - 0.72 * v) + 0.12)
                }
                let col: UInt32
                switch heat {
                case 0.8...: col = rgb(0xFFF6C8)
                case 0.6...: col = rgb(0xFFD84A)
                case 0.4...: col = rgb(0xFF9A2E)
                case 0.22...: col = rgb(0xF0501E)
                case 0.1...: col = rgb(0xB02814, 0.85)
                default: continue
                }
                c[x, y] = col
            }
        }
        return c.image()
    }

    static func flareFrames(_ n: Int = 12) -> [CGImage] { (0..<n).map { flareFrame(CGFloat($0) / CGFloat(n)) } }
    static func flameFrames(_ n: Int = 12) -> [CGImage] { (0..<n).map { flameFrame(CGFloat($0) / CGFloat(n)) } }
    static func staticFlame() -> CGImage { flameFrame(0.15) }
}
