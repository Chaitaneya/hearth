import AppKit

/// `Hearth --sprites <dir>` exports the art as PNGs plus `sprites.json`, so the website draws the exact
/// same cat, fire and tree as the app. Sprites are saved at 1 image pixel per art pixel (the web scales
/// them by whole numbers with `image-rendering: pixelated`). Soft glows are left out: the web draws them
/// with CSS gradients, which cost no bytes.
@MainActor
enum Sprites {
    struct Entry: Encodable {
        let file: String
        let w: Int, h: Int          // image pixels (for a strip: one frame)
        let ptW: CGFloat, ptH: CGFloat  // display size in points/CSS px (one frame)
        let frames: Int
        let pixel: Bool
    }

    struct Manifest: Encodable {
        let px: CGFloat
        let sprites: [String: Entry]
        /// Anchors in points, measured from the TOP-LEFT of their parent sprite (web coordinates).
        let anchors: [String: [CGFloat]]
        let lightColors: [String]
    }

    static func export(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var entries: [String: Entry] = [:]

        func add(_ name: String, _ frames: [CGImage], pt: CGSize) {
            let img = frames.count == 1 ? frames[0] : strip(frames)
            try? Art.savePNG(img, to: dir.appendingPathComponent("\(name).png"))
            let f = frames[0]
            entries[name] = Entry(file: "\(name).png", w: f.width, h: f.height, ptW: pt.width, ptH: pt.height,
                                  frames: frames.count, pixel: abs(CGFloat(f.width) * PX - pt.width) < 0.5)
        }

        // Cat (40×40 art px, facing right)
        let cat = CatGeo.size
        add("cat-sit", [CatArt.sit(eyes: .open)], pt: cat)
        add("cat-sit-happy", [CatArt.sit(eyes: .happy)], pt: cat)
        add("cat-sit-sleepy", [CatArt.sit(eyes: .sleepy)], pt: cat)
        add("cat-sit-blink", [CatArt.sit(eyes: .closed)], pt: cat)
        add("cat-tail", [CatArt.sitTail()], pt: cat)
        add("cat-wave", [CatArt.wave(0), CatArt.wave(1)], pt: cat)
        add("cat-paws", [CatArt.pawsUp(0), CatArt.pawsUp(1)], pt: cat)
        add("cat-walk", (0..<6).map { CatArt.walk($0, of: 6, run: false) }, pt: cat)
        add("cat-sleep", [CatArt.sleep()], pt: cat)
        add("cat-shadow", [CatArt.shadow(rx: 32)], pt: cat)

        // Fireplace (88×80 art px window; base + logs are full-window, flames sit at anchors fire.flame/flare)
        let fire = FireGeo.size
        add("fire-base", [FireArt.base()], pt: fire)
        add("fire-logs", [FireArt.logs()], pt: fire)
        add("fire-flame", FireArt.flameFrames(12), pt: FireGeo.flameRect.size)
        add("fire-flare", FireArt.flareFrames(12), pt: FireArt.flareRect.size)

        // Tree (80×110 art px)
        add("tree", [TreeArt.tree()], pt: TreeGeo.size)
        add("tree-lights", [TreeArt.lightsStatic()], pt: TreeGeo.size)
        add("tree-star", [TreeArt.star()], pt: CGSize(width: 39, height: 39))
        add("tree-light", (0..<TreeArt.lightColors.count).map { TreeArt.lightSprite($0) }, pt: CGSize(width: 9, height: 9))

        // Gifts: 8 everyday looks, then the gold (rare) and the legendary one; body + lid for unwrapping
        for i in 0..<10 {
            let rarity: Rarity = i == 8 ? .rare : (i == 9 ? .legendary : .common)
            let look = GiftArt.look(for: Gift(seed: UInt64(i * 97 + 5), rarity: rarity, arrived: Date(), slot: 0, sleptSeconds: 0))
            for (suffix, img) in [("", GiftArt.full(look)), ("-body", GiftArt.body(look)), ("-lid", GiftArt.lid(look))] {
                add("gift-\(i)\(suffix)", [img], pt: Pix.size(img))
            }
        }

        // Santa
        add("sleigh", [SleighArt.frame(0), SleighArt.frame(1)], pt: SleighArt.size)

        let manifest = Manifest(px: PX, sprites: entries, anchors: anchors(), lightColors: TreeArt.lightColors.map { String(format: "#%06X", $0) })
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(manifest) { try? data.write(to: dir.appendingPathComponent("sprites.json")) }
    }

    /// Positions the web needs to stack layers like the app does (converted to top-left origin).
    private static func anchors() -> [String: [CGFloat]] {
        func topLeft(_ r: CGRect, in parent: CGSize) -> [CGFloat] { [r.minX, parent.height - r.maxY, r.width, r.height] }
        var a: [String: [CGFloat]] = [
            "fire.flame": topLeft(FireGeo.flameRect, in: FireGeo.size),
            "fire.flare": topLeft(FireArt.flareRect, in: FireGeo.size),
            "fire.hit": topLeft(FireGeo.hitRect, in: FireGeo.size),
            "tree.star": [TreeGeo.star.x, TreeGeo.size.height - TreeGeo.star.y],
            "cat.feetY": [CatGeo.feetY],
            "cat.sitHead": [CatGeo.sitHead.x, CatGeo.size.height - CatGeo.sitHead.y],
        ]
        for (i, s) in TreeGeo.slots.enumerated() {
            a["tree.slot\(i)"] = [s.0.x, TreeGeo.size.height - s.0.y, s.1]   // bottom-centre x, bottom y, z
        }
        for (i, l) in TreeGeo.lights.enumerated() {
            a["tree.light\(i)"] = [l.0.x, TreeGeo.size.height - l.0.y, CGFloat(l.1)]  // centre, colour index
        }
        return a
    }

    /// Frames side by side, pixel-exact.
    private static func strip(_ frames: [CGImage]) -> CGImage {
        let w = frames[0].width, h = frames[0].height
        let ctx = CGContext(data: nil, width: w * frames.count, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        for (i, f) in frames.enumerated() { ctx.draw(f, in: CGRect(x: i * w, y: 0, width: w, height: h)) }
        return ctx.makeImage()!
    }
}
