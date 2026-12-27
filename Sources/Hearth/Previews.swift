import AppKit

/// Offline renders of every asset, used to iterate on the art and to build the app icon.
@MainActor
enum Previews {
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ img: CGImage, _ name: String) { try? Art.savePNG(img, to: dir.appendingPathComponent(name)) }

        // 1. Whole scene on a desktop-like wallpaper
        let sceneSize = CGSize(width: 700, height: 420)
        let g1 = Gift(seed: 11, rarity: .common, arrived: Date(), slot: 4, sleptSeconds: 0)
        let g2 = Gift(seed: 23, rarity: .rare, arrived: Date(), slot: 5, sleptSeconds: 0)
        let g3 = Gift(seed: 31, rarity: .legendary, arrived: Date(), slot: 3, sleptSeconds: 0)
        let g4 = Gift(seed: 47, rarity: .common, arrived: Date(), slot: 0, sleptSeconds: 0)
        let scene = Art.image(sceneSize) { ctx in
            gradient(NSColor(hex: 0x2b3f6b), NSColor(hex: 0x6a5a8e), NSColor(hex: 0xd99a8a), at: [0, 0.6, 1])
                .draw(in: CGRect(origin: .zero, size: sceneSize), angle: 90)
            let fo = P(80, 21), to = P(399, 21)
            let fFull = CGRect(origin: fo, size: FireGeo.size)
            for img in [FireArt.halo(), FireArt.base(), FireArt.firelight()] { ctx.draw(img, in: fFull) }
            ctx.draw(FireArt.staticFlame(), in: FireGeo.flameRect.offsetBy(dx: fo.x, dy: fo.y))
            for img in [FireArt.logs(), FireArt.embers()] { ctx.draw(img, in: fFull) }
            ctx.draw(TreeArt.tree(), in: CGRect(origin: to, size: TreeGeo.size))
            ctx.draw(TreeArt.lightsStatic(), in: CGRect(origin: to, size: TreeGeo.size))
            ctx.draw(TreeArt.starGlow(), in: CGRect(x: to.x + TreeGeo.star.x - 45, y: to.y + TreeGeo.star.y - 45, width: 90, height: 90))
            ctx.draw(TreeArt.star(), in: CGRect(x: to.x + TreeGeo.star.x - 19.5, y: to.y + TreeGeo.star.y - 19.5, width: 39, height: 39))
            for g in [g4, g3, g1, g2] {
                let img = GiftArt.picture(for: g)
                let (b, _) = TreeGeo.slots[g.slot]
                let sz = Pix.size(img)
                ctx.draw(img, in: CGRect(x: to.x + b.x - sz.width / 2, y: to.y + b.y, width: sz.width, height: sz.height))
            }
            let co = P(fo.x + FireGeo.o.x + 172 - 60, fo.y + FireGeo.o.y + 2 - CatGeo.feetY)
            ctx.saveGState()
            ctx.translateBy(x: co.x + CatGeo.size.width, y: co.y); ctx.scaleBy(x: -1, y: 1)
            ctx.draw(CatArt.shadow(rx: 42), in: CGRect(origin: .zero, size: CatGeo.size))
            ctx.draw(CatArt.sleep(), in: CGRect(origin: .zero, size: CatGeo.size))
            ctx.restoreGState()
        }
        save(scene, "scene.png")

        // 2. Cat sheet
        let poses: [CGImage] = [CatArt.sit(eyes: .open), CatArt.sit(eyes: .happy), CatArt.wave(0), CatArt.wave(1), CatArt.pawsUp(0), CatArt.pawsUp(1), CatArt.sit(eyes: .sleepy), CatArt.sleep()]
            + (0..<4).map { CatArt.walk($0, of: 6, run: false) }
        let cols = 4, cw = CatGeo.size.width * 2, chh = CatGeo.size.height * 2
        let rows = (poses.count + cols - 1) / cols
        let sheet = Art.image(CGSize(width: cw * CGFloat(cols), height: chh * CGFloat(rows))) { ctx in
            NSColor(hex: 0x7d8fb3).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 9999, height: 9999)).fill()
            let tail = CatArt.sitTail()
            for (i, img) in poses.enumerated() {
                let r = CGRect(x: CGFloat(i % cols) * cw, y: CGFloat(rows - 1 - i / cols) * chh, width: cw, height: chh)
                ctx.draw(CatArt.shadow(rx: 32), in: r)
                if i < 4 || i == 6 { ctx.draw(tail, in: r) }
                ctx.draw(img, in: r)
            }
        }
        save(sheet, "cat.png")

        // 3. Gifts
        var gifts: [Gift] = []
        for i in 0..<10 {
            let rarity: Rarity = i == 8 ? .rare : (i == 9 ? .legendary : .common)
            gifts.append(Gift(seed: UInt64(i * 97 + 5), rarity: rarity, arrived: Date(), slot: 0, sleptSeconds: 0))
        }
        let gimg = Art.image(CGSize(width: 600, height: 80)) { ctx in
            NSColor(hex: 0x3a2a3a).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 600, height: 80)).fill()
            for (i, g) in gifts.enumerated() {
                let img = GiftArt.picture(for: g)
                let sz = Pix.size(img)
                ctx.draw(img, in: CGRect(x: 8 + CGFloat(i) * 59, y: 10, width: sz.width, height: sz.height))
            }
        }
        save(gimg, "gifts.png")

        // 4. Sleigh
        let sl = Art.image(CGSize(width: 520, height: 190)) { ctx in
            NSColor(hex: 0x6d88b8).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 520, height: 190)).fill()
            ctx.draw(SleighArt.frame(0), in: CGRect(x: 6, y: 96, width: SleighArt.size.width * 2, height: SleighArt.size.height * 2))
            ctx.draw(SleighArt.frame(0), in: CGRect(origin: P(4, 4), size: SleighArt.size))
            ctx.draw(SleighArt.frame(1), in: CGRect(origin: P(262, 4), size: SleighArt.size))
        }
        save(sl, "sleigh.png")

        // 5. Share card + quote card
        let note = Quotes.note(for: g1)
        save(ShareCard.render(note: note, gift: g1), "share-common.png")
        save(ShareCard.render(note: Quotes.note(for: g3), gift: g3), "share-letter.png")
        let g5 = Gift(seed: 77, rarity: .common, arrived: Date(), slot: 4, sleptSeconds: 0, sender: SamplePeople.all[3])
        let g6 = Gift(seed: 78, rarity: .rare, arrived: Date(), slot: 4, sleptSeconds: 0, sender: SamplePeople.all[0])
        let circleFriend = Sender(name: "Riya", city: "Mumbai", x: "riya_demo", instagram: "riya.demo",
                                  wish: "a cozy movie night with all of us", note: "guess who 👀", demo: true, circle: "Design Team")
        let g7 = Gift(seed: 79, rarity: .common, arrived: Date(), slot: 4, sleptSeconds: 0, sender: circleFriend)
        save(ShareCard.render(note: Quotes.note(for: g5), gift: g5), "share-sender.png")
        let g8 = Gift(seed: 80, rarity: .common, arrived: Date(), slot: 4, sleptSeconds: 0,
                      sender: Sender(id: "x", name: "Lucas", city: "São Paulo", wish: "to learn the piano before I turn 30", note: "Hope your fire stays warm tonight."))
        let g9 = Gift(seed: 81, rarity: .rare, arrived: Date(), slot: 4, sleptSeconds: 0,
                      sender: Sender(id: "x", name: "Maria-Magdalena Ann", city: "St. Vincent & Grenadines", wish: String(repeating: "a long slow wish that ", count: 7).prefix(140).description,
                                     note: String(repeating: "and a long note ", count: 7).prefix(100).description))
        for (g, name) in [(g8, "card-fire.png"), (g9, "card-fire-long.png"), (g1, "card-common.png"), (g2, "card-rare.png"), (g3, "card-letter.png"), (g5, "card-sender.png"), (g6, "card-sender-rare.png"), (g7, "card-circle.png")] {
            let n = Quotes.note(for: g)
            let v: NSView = n.sender.map { SenderCardView(note: n, gift: g, sender: $0) } ?? CardView(note: n, gift: g)
            let host = Art.image(CGSize(width: v.bounds.width + 40, height: v.bounds.height + 40)) { ctx in
                NSColor(hex: 0x55688f).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 999, height: 999)).fill()
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    if let cg = rep.cgImage { ctx.draw(cg, in: CGRect(x: 20, y: 20, width: v.bounds.width, height: v.bounds.height)) }
                }
            }
            save(host, name)
        }
        // 6. Flame flipbook strip (every other frame) over the fireplace
        let frames = FireArt.flameFrames(12)
        let strip = Art.image(CGSize(width: 100 * 10, height: 100)) { ctx in
            NSColor(hex: 0x120805).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 1000, height: 100)).fill()
            for k in 0..<10 { ctx.draw(frames[k], in: CGRect(x: CGFloat(k) * 100 + 2, y: 4, width: 96, height: 90)) }
        }
        save(strip, "flames.png")

        // 7. Fire at full blaze (flare overlay on)
        let blaze = Art.image(CGSize(width: FireGeo.size.width * 2, height: FireGeo.size.height * 2)) { ctx in
            NSColor(hex: 0x55688f).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 9999, height: 9999)).fill()
            ctx.scaleBy(x: 2, y: 2)
            let full = CGRect(origin: .zero, size: FireGeo.size)
            for img in [FireArt.halo(), FireArt.halo(), FireArt.base(), FireArt.firelight()] { ctx.draw(img, in: full) }
            ctx.draw(FireArt.staticFlame(), in: FireGeo.flameRect)
            let fr = FireArt.flareRect
            ctx.draw(FireArt.flareFrame(0.3), in: CGRect(x: fr.minX, y: fr.minY, width: fr.width, height: fr.height * 1.0))
            for img in [FireArt.logs(), FireArt.embers()] { ctx.draw(img, in: full) }
        }
        save(blaze, "blaze.png")

        // 9. Snow: the ground, snowballs, snowmen in different outfits, melting, and the wardrobe icons
        let k: CGFloat = 3
        var heights: [CGFloat] = []
        for i in 0..<230 {
            let wave: CGFloat = 1.5 * sin(CGFloat(i) * 0.09)
            let trail: CGFloat = (i > 60 && i < 80) ? -3 : 0          // where a snowball was rolled
            heights.append(max(0, 3 + wave + trail))
        }
        let outfits: [YardStack] = [
            YardStack(x: 0, balls: [YardBall(r: 4)]),
            YardStack(x: 0, balls: [YardBall(r: 13), YardBall(r: 8)], worn: ["eyes", "nose"]),
            YardStack(x: 0, balls: [YardBall(r: 14), YardBall(r: 10), YardBall(r: 7)], worn: ["eyes", "nose", "smile", "arms", "scarf", "buttons", "tophat", "mittens"]),
            YardStack(x: 0, balls: [YardBall(r: 13), YardBall(r: 9), YardBall(r: 7)], worn: ["eyes", "nose", "smile", "arms", "bowtie", "santahat", "candycane", "star"]),
            YardStack(x: 0, balls: [YardBall(r: 12), YardBall(r: 8), YardBall(r: 6)], worn: ["eyes", "nose", "earmuffs", "scarf", "arms"]),
            YardStack(x: 0, balls: [YardBall(r: 14), YardBall(r: 10), YardBall(r: 7)], worn: ["eyes", "nose", "smile", "crown", "buttons", "arms"], melt: 0.55),
        ]
        let snowImg = Art.image(CGSize(width: 230 * k, height: 130 * k), scale: 1) { ctx in
            ctx.interpolationQuality = .none
            NSColor(hex: 0x16204a).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 9999, height: 9999)).fill()
            ctx.draw(SnowArt.ground(heights, maxH: 9), in: CGRect(x: 0, y: 0, width: 230 * k, height: 9 * k))
            var x: CGFloat = 4
            for (i, st) in outfits.enumerated() {
                let r = SnowArt.stack(st, spin: CGFloat(i), sweating: i == 5)
                let w = CGFloat(r.canvas.w), h = CGFloat(r.canvas.h)
                ctx.draw(r.image, in: CGRect(x: x * k, y: (4 - CGFloat(r.base)) * k, width: w * k, height: h * k))
                x += w + 1
            }
            for (i, d) in Decos.all.enumerated() {
                ctx.draw(SnowArt.icon(d.id), in: CGRect(x: (4 + CGFloat(i) * 16) * k, y: 108 * k, width: 18 * k, height: 18 * k))
            }
        }
        save(snowImg, "snow.png")

        // 10. Cat coats: sitting, happy, grumpy, waving, asleep, walking — one row per coat
        let savedCoat = CatArt.coat
        let coatW: CGFloat = 40 * 3, coatRows = CGFloat(CatArt.coats.count)
        let coatsImg = Art.image(CGSize(width: coatW * 6, height: coatW * coatRows), scale: 1) { ctx in
            ctx.interpolationQuality = .none
            NSColor(hex: 0x3a3550).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 9999, height: 9999)).fill()
            for (row, coat) in CatArt.coats.enumerated() {
                CatArt.coat = coat
                let y = (coatRows - 1 - CGFloat(row)) * coatW
                let poses = [CatArt.sit(eyes: .open), CatArt.sit(eyes: .happy), CatArt.sit(eyes: .grumpy), CatArt.wave(0), CatArt.sleep(), CatArt.walk(1, of: 6, run: false)]
                for (i, img) in poses.enumerated() {
                    let r = CGRect(x: CGFloat(i) * coatW, y: y, width: coatW, height: coatW)
                    if i < 3 { ctx.draw(CatArt.sitTail(), in: r) }
                    ctx.draw(img, in: r)
                }
            }
        }
        CatArt.coat = savedCoat
        save(coatsImg, "cat-coats.png")
        print("previews written to \(dir.path)")
    }

    static func icon(_ px: CGFloat) -> CGImage {
        Art.image(CGSize(width: 1024, height: 1024), scale: px / 1024) { ctx in
            let r = CGRect(x: 100, y: 100, width: 824, height: 824)
            let sq = NSBezierPath.rrect(r, 185)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.a(0.35).cgColor)
            NSColor(hex: 0x1a0c08).setFill(); sq.fill()
            ctx.restoreGState()
            ctx.saveGState(); sq.addClip()
            gradient(NSColor(hex: 0x120806), NSColor(hex: 0x3a1710), at: [0, 1]).draw(in: r, angle: 90)
            Art.radial(ctx, center: P(512, 420), rx: 520, ry: 460, gradient(NSColor(hex: 0xff8a3a).a(0.45), NSColor(hex: 0xff6a20).a(0)))
            let s: CGFloat = 4
            let o = P(512 - (FireGeo.o.x + 90) * s, 150)
            let full = CGRect(x: o.x, y: o.y, width: FireGeo.size.width * s, height: FireGeo.size.height * s)
            for img in [FireArt.base(), FireArt.firelight()] { ctx.draw(img, in: full) }
            let fr = FireGeo.flameRect
            ctx.draw(FireArt.staticFlame(), in: CGRect(x: o.x + fr.minX * s, y: o.y + fr.minY * s, width: fr.width * s, height: fr.height * s))
            for img in [FireArt.logs(), FireArt.embers()] { ctx.draw(img, in: full) }
            let cs: CGFloat = 3
            let co = P(512 + 70 - 60 * cs + 40, 108)
            ctx.saveGState()
            ctx.translateBy(x: co.x + CatGeo.size.width * cs, y: co.y); ctx.scaleBy(x: -1, y: 1)
            ctx.draw(CatArt.sleep(), in: CGRect(x: 0, y: 0, width: CatGeo.size.width * cs, height: CatGeo.size.height * cs))
            ctx.restoreGState()
            ctx.restoreGState()
            NSColor.white.a(0.12).setStroke(); sq.lineWidth = 3; sq.stroke()
        }
    }

    static func iconset(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            try? Art.savePNG(icon(CGFloat(base)), to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
            try? Art.savePNG(icon(CGFloat(base * 2)), to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
        }
    }
}
