import AppKit

/// Tree window: 240×330 pt = 80×110 art pixels.
enum TreeGeo {
    static let size = CGSize(width: 240, height: 330)
    static let gw = 80, gh = 110
    static let cx: CGFloat = 40   // pixel units

    struct Tier { let base: CGFloat; let top: CGFloat; let hw: CGFloat; var h: CGFloat { top - base } }
    /// In pixel units.
    static let tiers = [
        Tier(base: 22, top: 50, hw: 32),
        Tier(base: 37, top: 64, hw: 26),
        Tier(base: 52, top: 78, hw: 20),
        Tier(base: 66, top: 92, hw: 13),
    ]
    static let starPx = P(40, 96)
    static let star = P(starPx.x * PX, starPx.y * PX)

    /// Gift slots in points: (bottom-centre, z).
    static let slots: [(CGPoint, CGFloat)] = [
        (P(24, 10), 1), (P(56, 10), 1), (P(40, 7), 2),
        (P(14, 1), 3), (P(33, 0), 3), (P(51, 1), 3), (P(68, 2), 3),
    ].map { (P($0.0.x * PX, $0.0.y * PX), $0.1) }

    static func half(_ t: Tier, at y: CGFloat) -> CGFloat { t.hw * max(0, (t.top - y) / t.h) }

    /// String-light positions in points + colour index.
    static let lights: [(CGPoint, Int)] = {
        var out: [(CGPoint, Int)] = []
        var ci = 0
        for (i, t) in tiers.enumerated() {
            let y0 = t.base + t.h * 0.30, y1 = t.base + t.h * 0.14
            let x0 = cx - half(t, at: y0) * 0.85, x1 = cx + half(t, at: y1) * 0.85
            let n = [6, 5, 4, 3][i]
            for k in 0..<n {
                let u = (CGFloat(k) + 0.5) / CGFloat(n)
                let px = (x0 + (x1 - x0) * u).rounded(.down)
                let py = (y0 + (y1 - y0) * u - 3 * sin(.pi * u)).rounded(.down)
                out.append((P((px + 0.5) * PX, (py + 0.5) * PX), ci % 5))
                ci += 2
            }
        }
        return out
    }()

    static func contains(_ p: CGPoint) -> Bool {
        let x = p.x / PX, y = p.y / PX
        if CGRect(x: 28, y: 7, width: 24, height: 16).contains(P(x, y)) { return true }
        for t in tiers where y >= t.base - 3 && y <= t.top {
            if abs(x - cx) <= half(t, at: y) + 2 { return true }
        }
        return hypot(x - starPx.x, y - starPx.y) < 6
    }
}

enum TreeArt {
    static let O = rgb(0x163F24)
    static let baubles: [UInt32] = [0xE8384A, 0xFFC93C, 0x4A8CFF, 0xE9EEF5, 0xB06CFF, 0xFF8AC0]
    static let lightColors: [UInt32] = [0xFFE08A, 0xFF6A6A, 0x8CFFA8, 0x7CC4FF, 0xFFB347]

    static let ornaments: [[(Int, Int)]] = [
        [(17, 27), (28, 25), (52, 26), (63, 28), (22, 33), (40, 30), (57, 33)],
        [(21, 41), (34, 40), (50, 42), (59, 41), (28, 47), (46, 47)],
        [(25, 55), (40, 56), (54, 55), (32, 61), (48, 61)],
        [(32, 69), (47, 69), (38, 75), (43, 81)],
    ]

    static func tree() -> CGImage {
        var c = Canvas(TreeGeo.gw, TreeGeo.gh)
        var sh = Mask(c.w, c.h); sh.ellipse(40, 4, 36, 3)
        c.fill(sh, rgb(0x000000, 0.15))
        var sh2 = Mask(c.w, c.h); sh2.ellipse(40, 4.5, 24, 2.2)
        c.fill(sh2, rgb(0x000000, 0.22))

        // pot
        var pot = Mask(c.w, c.h)
        pot.poly([P(31, 8), P(49, 8), P(51, 17), P(29, 17)])
        c.draw(pot, outline: rgb(0x3A0E09)) { x, y in
            if y == 12 && x % 2 == 0 { return rgb(0xF2C94C) }
            return Pix.shade(pot, x, y, rgb(0xC8323B), rgb(0xE8545C), rgb(0x8E222A))
        }
        var rim = Mask(c.w, c.h); rim.rect(28, 17, 24, 3)
        c.draw(rim, outline: rgb(0x5C3F0C)) { x, y in y == 19 ? rgb(0xFFE08A) : (y == 17 ? rgb(0xC9962E) : rgb(0xE8B94A)) }
        var trunk = Mask(c.w, c.h); trunk.rect(37, 20, 6, 3)
        c.fill(trunk, rgb(0x6B4226), outline: rgb(0x2C1A12))

        for (i, t) in TreeGeo.tiers.enumerated() {
            var m = Mask(c.w, c.h)
            m.poly([P(TreeGeo.cx, t.top + 0.6), P(TreeGeo.cx - t.hw, t.base), P(TreeGeo.cx + t.hw, t.base)])
            let n = max(4, Int(2 * t.hw / 6))
            let s = 2 * t.hw / CGFloat(n)
            for k in 0..<n { m.ellipse(TreeGeo.cx - t.hw + s * (CGFloat(k) + 0.5), t.base + 0.3, s / 2 + 0.35, s / 2 + 0.35) }
            // shadow cast on the tier below
            if i > 0 {
                var shade = Mask(c.w, c.h)
                shade.each { x, y in y < t.base - 1 && y > t.base - 7 && abs(x - TreeGeo.cx) < t.hw + 1 }
                c.darkenWhere(shade, 0.22)
            }
            c.draw(m, outline: O) { x, y in
                let fx = CGFloat(x) + 0.5
                var col = Pix.shade(m, x, y, rgb(0x3FA05A), rgb(0x7AD688), rgb(0x2A7A44))
                if fx > TreeGeo.cx + 2, col == rgb(0x3FA05A) { col = rgb(0x369150) }
                if (x * 3 + y * 5) % 11 == 0, col != rgb(0x2A7A44) { col = rgb(0x5DC070) }
                return col
            }
            if i < 3 {
                // golden bead garland
                let y0 = t.base + t.h * 0.5, y1 = t.base + t.h * 0.36
                let x0 = TreeGeo.cx - TreeGeo.half(t, at: y0) + 2, x1 = TreeGeo.cx + TreeGeo.half(t, at: y1) - 2
                var x = x0
                var k = 0
                while x <= x1 {
                    let u = (x - x0) / (x1 - x0)
                    let y = y0 + (y1 - y0) * u - 3 * sin(.pi * u)
                    let px = Int(x), py = Int(y)
                    if m[px, py] { c[px, py] = k % 2 == 0 ? rgb(0xF2C94C) : rgb(0xFFF0A8) }
                    x += 1; k += 1
                }
            }
            for (j, (ox, oy)) in TreeArt.ornaments[i].enumerated() {
                bauble(&c, ox, oy, baubles[(Pix.hash(ox, oy, 1) + j) % baubles.count])
            }
        }
        return c.image()
    }

    static func bauble(_ c: inout Canvas, _ x: Int, _ y: Int, _ hex: UInt32) {
        let b = rgb(hex)
        var m = Mask(c.w, c.h)
        m.rect(x - 1, y - 1, 3, 3)
        c.draw(m, outline: rgb(0x14381F)) { px, py in
            if px == x - 1 && py == y + 1 { return rgb(0xFFFFFF) }
            if px == x + 1 && py == y - 1 { return darken(b, 0.4) }
            if py == y - 1 || px == x + 1 { return darken(b, 0.18) }
            return b
        }
        c[x, y + 2] = rgb(0xC8C8C8)
    }

    static func star() -> CGImage {
        var c = Canvas(13, 13)
        let rows = [
            "....x....",
            "....x....",
            "...xxx...",
            "xxxxxxxxx",
            ".xxxxxxx.",
            "..xxxxx..",
            "..xx.xx..",
            ".xx...xx.",
            ".x.....x.",
        ]
        var m = Mask(13, 13)
        m.pattern(rows, at: 2, 2)
        c.draw(m, outline: rgb(0x8A5A08)) { x, y in Pix.shade(m, x, y, rgb(0xFFD84A), rgb(0xFFF3A8), rgb(0xE8A020)) }
        c[5, 8] = rgb(0xFFFFFF)
        return c.image()
    }

    static func starGlow() -> CGImage { Art.glow(90, NSColor(hex: 0xffd76a).a(0.55), hardness: 0.25) }

    static func lightSprite(_ idx: Int) -> CGImage {
        let col = lightColors[idx % lightColors.count]
        var c = Canvas(3, 3)
        c.set([(1, 0), (0, 1), (2, 1), (1, 2)], rgb(col, 0.55))
        c.set([(0, 0), (2, 0), (0, 2), (2, 2)], rgb(col, 0.18))
        c[1, 1] = lighten(rgb(col), 0.55)
        return c.image()
    }

    static func lightsStatic() -> CGImage {
        var c = Canvas(TreeGeo.gw, TreeGeo.gh)
        for (p, i) in TreeGeo.lights {
            let x = Int(p.x / PX), y = Int(p.y / PX)
            let col = lightColors[i]
            c.set([(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)], rgb(col, 0.55))
            c[x, y] = lighten(rgb(col), 0.55)
        }
        return c.image()
    }
}

// MARK: - Gifts

struct GiftLook {
    var wrap: UInt32
    var ribbon: UInt32
    var pattern: Int
    var wp: Int   // box width in art pixels
    var hp: Int   // box height in art pixels
}

enum GiftArt {
    /// The pieces a gift is drawn from: a box and its lid, or for a note from your Santa, an envelope and its flap.
    static func parts(for gift: Gift) -> (body: CGImage, lid: CGImage, dims: Dims) {
        if gift.mission?.isNote == true { return (NoteArt.body(), NoteArt.flap(), NoteArt.dims) }
        let l = look(for: gift)
        return (body(l), lid(l), dims(l))
    }
    /// The whole gift as one picture (menus, cards, the share card).
    static func picture(for gift: Gift) -> CGImage {
        gift.mission?.isNote == true ? NoteArt.full() : full(look(for: gift))
    }
    static let missionLook = GiftLook(wrap: 0xC8202E, ribbon: 0xFFD84A, pattern: 3, wp: 16, hp: 12)
    /// gold, red ribbon, white and green dots (pattern 4): unlike any gift Santa brings himself
    static let revealLook = GiftLook(wrap: 0xFFC93C, ribbon: 0xC8202E, pattern: 4, wp: 16, hp: 12)
    static func look(for gift: Gift) -> GiftLook {
        // a Secret Santa mission: hat red, gold ribbon, a size up. The reveal: the other way round, gold with a red ribbon.
        if let m = gift.mission { return m.isReveal ? GiftArt.revealLook : GiftArt.missionLook }
        var r = Rand(gift.seed)
        switch gift.rarity {
        case .common:
            let palettes: [(UInt32, UInt32)] = [
                (0xE8384A, 0xFFD84A), (0x34A35A, 0xFF4A5A), (0x4A8CFF, 0xFFFFFF), (0xF6F0E6, 0xE8384A),
                (0xB06CFF, 0xFFD84A), (0x2CC0B8, 0xFFFFFF), (0xFF8AC0, 0xFFFFFF), (0x3550B8, 0xFFD84A),
                (0xD8303C, 0xFFFFFF), (0x22803E, 0xFFD84A), (0xFFC93C, 0x34A35A), (0xB3262F, 0x34A35A),
            ]
            let p = palettes[r.int(palettes.count)]
            return GiftLook(wrap: p.0, ribbon: p.1, pattern: r.int(3), wp: 10 + r.int(5), hp: 7 + r.int(4))
        case .rare:
            return GiftLook(wrap: 0xFFC93C, ribbon: 0xE8384A, pattern: 3, wp: 13, hp: 10)
        case .legendary:
            return GiftLook(wrap: 0x8E1A2E, ribbon: 0xFFD84A, pattern: 3, wp: 15, hp: 11)
        }
    }

    struct Dims { let W: CGFloat; let bodyH: CGFloat; let lidH: CGFloat; let overlap: CGFloat
        var H: CGFloat { bodyH - overlap + lidH } }
    static func dims(_ g: GiftLook) -> Dims {
        Dims(W: CGFloat(g.wp + 4) * PX, bodyH: CGFloat(g.hp + 1) * PX, lidH: 10 * PX, overlap: 1 * PX)
    }

    static func body(_ g: GiftLook) -> CGImage {
        var c = Canvas(g.wp + 4, g.hp + 1)
        var m = Mask(c.w, c.h); m.rect(2, 1, g.wp, g.hp)
        let wrap = rgb(g.wrap), rib = rgb(g.ribbon)
        let mid = c.w / 2
        let accent = (g.wrap & 0xFF) > 0xD0 && ((g.wrap >> 16) & 0xFF) > 0xD0 && ((g.wrap >> 8) & 0xFF) > 0xD0 ? darken(rib, 0.1) : lighten(wrap, 0.3)
        c.draw(m, outline: darken(wrap, 0.65)) { x, y in
            if x == mid - 1 { return rib }
            if x == mid { return darken(rib, 0.18) }
            var col = Pix.shade(m, x, y, wrap, lighten(wrap, 0.22), darken(wrap, 0.25))
            switch g.pattern {
            case 1: if (x + y) % 4 == 0 { col = accent }
            case 2: if x % 3 == 0 && y % 3 == 1 { col = accent }
            case 3: if (x % 4 == 1 && y % 4 == 3) || (x % 4 == 3 && y % 4 == 1) { col = (g.wrap >> 16) > 0xC0 ? rgb(0xFFFFFF) : rgb(0xFFD84A) }
            case 4: if x % 4 == 1 && y % 4 == 3 { col = rgb(0xFFFFFF) } else if x % 4 == 3 && y % 4 == 1 { col = rgb(0x2E9A4E) }
            default: break
            }
            return col
        }
        return c.image()
    }

    static func lid(_ g: GiftLook) -> CGImage {
        var c = Canvas(g.wp + 4, 10)
        var m = Mask(c.w, c.h); m.rect(1, 1, g.wp + 2, 3)
        let wrap = rgb(g.wrap), rib = rgb(g.ribbon)
        let mid = c.w / 2
        c.draw(m, outline: darken(wrap, 0.65)) { x, y in
            if x == mid - 1 { return rib }
            if x == mid { return darken(rib, 0.18) }
            return y == 3 ? lighten(wrap, 0.3) : (y == 1 ? darken(wrap, 0.15) : wrap)
        }
        let rows = [".RR.RR.", "R..K..R", ".RRKRR.", "..R.R.."]
        var bm = Mask(c.w, c.h)
        bm.pattern(rows, at: mid - 4, 4)
        c.draw(bm, outline: darken(rib, 0.6)) { _, _ in nil }
        c.pattern(rows, at: mid - 4, 4, ["R": rib, "K": lighten(rib, 0.35)])
        return c.image()
    }

    static func full(_ g: GiftLook) -> CGImage {
        let b = body(g), l = lid(g)
        var c = Canvas(g.wp + 4, g.hp + 1 - 1 + 10)
        func blit(_ img: CGImage, _ dy: Int) {
            guard let data = img.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return }
            for y in 0..<img.height { for x in 0..<img.width {
                let i = ((img.height - 1 - y) * img.bytesPerRow) + x * 4
                let a = UInt32(ptr[i + 3])
                guard a > 0 else { continue }
                let r = UInt32(ptr[i]) * 255 / a, gg = UInt32(ptr[i + 1]) * 255 / a, bb = UInt32(ptr[i + 2]) * 255 / a
                c[x, y + dy] = (a << 24) | (r << 16) | (gg << 8) | bb
            } }
        }
        blit(b, 0)
        blit(l, g.hp)
        return c.image()
    }
}

/// A note from your Secret Santa, as a pixel envelope: cream paper, the pocket's folds, and a flap sealed with red wax.
/// Under the tree the flap is the "lid", so opening the envelope flips it up and away.
enum NoteArt {
    static let pal: [Character: UInt32] = [
        "K": rgb(0x3B2A20), "P": rgb(0xFFF4E0), "D": rgb(0xEFDDBF), "E": rgb(0xC9A77E),
        "L": rgb(0xFFFAF0), "R": rgb(0xA8242A), "r": rgb(0xE5383B),
        "S": rgb(0xFFFDF7), "F": rgb(0xE5383B), "b": rgb(0xEEF3FF), "G": rgb(0x3FA05A), "g": rgb(0x2E7D46), "Y": rgb(0xFFD84A), "T": rgb(0x7A4A2C),
    ]
    static let bodyRows = [
        ".KKKKKKKKKKKKKK.",
        "KPPPPPPPPPPPPPPK",
        "KPPPPPPPPPPPPPPK",
        "KPPPPPPPPPPPPPPK",
        "KPPPPPPPPPPPPPPK",
        "KEPPPPPPPPPPPPEK",
        "KDEPPPPPPPPPPEDK",
        "KDDEPPPPPPPPEDDK",
        "KDDDEEPPPPEEDDDK",
        "KDDDDDEEEEDDDDDK",
        ".KKKKKKKKKKKKKK.",
    ]
    static let flapRows = [
        ".KKKKKKKKKKKKKK.",
        "KLLLLLLLLLLLLLLK",
        ".KLLLLLLLLLLLLK.",
        "..KLLLLLLLLLLK..",
        "...KLLLRRLLLK...",
        "....KLRrRRLK....",
        ".....KRRRRK.....",
    ]
    /// A postage stamp with a little tree (the writing card's corner).
    static let stampRows = [
        "S.S.S.S.S.S.S",
        ".SSSSSSSSSSS.",
        "SSFFFFFFFFFSS",
        ".SFbbbYbbbFS.",
        "SSFbbGGGbbFSS",
        ".SFbGGgGGbFS.",
        "SSFbbGGGbbFSS",
        ".SFbGGGgGbFS.",
        "SSFGGgGGGGFSS",
        ".SFbbbTbbbFS.",
        "SSFbbbTbbbFSS",
        ".SFFFFFFFFFS.",
        "SSSSSSSSSSSSS",
        "S.S.S.S.S.S.S",
    ]
    static func draw(_ rows: [String]) -> CGImage {
        var c = Canvas(rows.map(\.count).max() ?? 0, rows.count)
        c.pattern(rows, at: 0, 0, pal)
        return c.image()
    }
    static func body() -> CGImage { draw(bodyRows) }
    static func flap() -> CGImage { draw(flapRows) }
    static func stamp() -> CGImage { draw(stampRows) }
    /// The sealed envelope in one piece: the flap laid over the body's top.
    static func full() -> CGImage {
        var rows = bodyRows
        for (i, f) in flapRows.enumerated() {
            rows[i] = String(zip(rows[i], f).map { b, t in t == "." ? b : t })
        }
        return draw(rows)
    }
    /// The flap hangs over the body's top, so it overlaps by its whole height.
    static var dims: GiftArt.Dims {
        GiftArt.Dims(W: 16 * PX, bodyH: CGFloat(bodyRows.count) * PX, lidH: CGFloat(flapRows.count) * PX, overlap: CGFloat(flapRows.count) * PX)
    }
}
