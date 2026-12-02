import AppKit

/// Renders a 1080×1350 (Instagram portrait) image of the opened gift's note with
/// the cozy scene underneath. This is the thing people post.
@MainActor
enum ShareCard {
    static let size = CGSize(width: 1080, height: 1350)

    static func render(note: Note, gift: Gift) -> CGImage {
        let fireBase = FireArt.base(), logs = FireArt.logs(), flame = FireArt.staticFlame()
        let halo = FireArt.halo(), embers = FireArt.embers(), firelight = FireArt.firelight()
        let tree = TreeArt.tree(), lights = TreeArt.lightsStatic(), star = TreeArt.star(), starGlow = TreeArt.starGlow()
        let cat = CatArt.sleep(), catShadow = CatArt.shadow(rx: 42)

        return Art.image(size, scale: 1) { ctx in
            let W = size.width, H = size.height
            gradient(NSColor(hex: 0x0d0706), NSColor(hex: 0x1d0e0b), NSColor(hex: 0x2b1310), at: [0, 0.55, 1])
                .draw(in: CGRect(origin: .zero, size: size), angle: 90)
            Art.radial(ctx, center: P(360, 280), rx: 720, ry: 560, gradient(NSColor(hex: 0xff8a3a).a(0.22), NSColor(hex: 0xff6a20).a(0)))

            // falling snow specks
            var r = Rand(UInt64(gift.seed % 10_000))
            for _ in 0..<140 {
                let p = P(r.range(0, W), r.range(0, H))
                NSColor.white.a(r.range(0.05, 0.3)).setFill()
                let rr = r.range(1, 3.4)
                NSBezierPath.oval(p.x, p.y, rr, rr).fill()
            }

            // Scene (integer scale keeps the pixels square and crisp)
            let s: CGFloat = 2
            let fo = P(24, 92), to = P(556, 80)
            func put(_ img: CGImage, _ o: CGPoint, _ r: CGRect, _ alpha: CGFloat = 1) {
                ctx.setAlpha(alpha)
                ctx.draw(img, in: CGRect(x: o.x + r.minX * s, y: o.y + r.minY * s, width: r.width * s, height: r.height * s))
                ctx.setAlpha(1)
            }
            let fFull = CGRect(origin: .zero, size: FireGeo.size), tFull = CGRect(origin: .zero, size: TreeGeo.size)
            put(halo, fo, fFull)
            put(fireBase, fo, fFull)
            put(firelight, fo, fFull)
            put(flame, fo, FireGeo.flameRect)
            put(logs, fo, fFull)
            put(embers, fo, fFull)
            put(tree, to, tFull)
            put(lights, to, tFull)
            put(starGlow, to, CGRect(x: TreeGeo.star.x - 45, y: TreeGeo.star.y - 45, width: 90, height: 90), 0.9)
            put(star, to, CGRect(x: TreeGeo.star.x - 19.5, y: TreeGeo.star.y - 19.5, width: 39, height: 39))
            // still-wrapped gifts under the tree
            for (i, slot) in [3, 4, 5].enumerated() {
                let g = Gift(seed: gift.seed &+ UInt64(i + 1) &* 7919, rarity: .common, arrived: Date(), slot: slot, sleptSeconds: 0)
                let img = GiftArt.full(GiftArt.look(for: g))
                let (base, _) = TreeGeo.slots[slot]
                let sz = Pix.size(img)
                put(img, to, CGRect(x: base.x - sz.width / 2, y: base.y, width: sz.width, height: sz.height))
            }
            let catO = P(fo.x + (FireGeo.o.x + 172 - 60) * s, fo.y + (FireGeo.o.y + 2 - CatGeo.feetY) * s)
            ctx.saveGState()
            ctx.translateBy(x: catO.x + CatGeo.size.width * s, y: catO.y)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(catShadow, in: CGRect(x: 0, y: 0, width: CatGeo.size.width * s, height: CatGeo.size.height * s))
            ctx.draw(cat, in: CGRect(x: 0, y: 0, width: CatGeo.size.width * s, height: CatGeo.size.height * s))
            ctx.restoreGState()

            // Note
            let header = NSAttributedString(string: note.sender.map { $0.circle != nil ? "A WISH FROM MY CIRCLE" : "A STRANGER'S WISH, LEFT ON MY MAC" } ?? headerText(gift), attributes: [
                .font: NSFont.systemFont(ofSize: 25, weight: .bold), .kern: 5.5,
                .foregroundColor: NSColor(hex: gift.rarity == .rare ? 0xf2cf62 : 0xe8a26a),
            ])
            let hs = header.size()
            header.draw(at: P((W - hs.width) / 2, 1232))
            // ornament divider
            NSColor(hex: 0xe8a26a).a(0.6).setFill()
            NSBezierPath.rrect(CGRect(x: W / 2 - 70, y: 1212, width: 50, height: 2), 1).fill()
            NSBezierPath.rrect(CGRect(x: W / 2 + 20, y: 1212, width: 50, height: 2), 1).fill()
            NSBezierPath(rect: CGRect(x: W / 2 - 6, y: 1207, width: 12, height: 12)).fill()

            let isLetter = gift.rarity == .legendary
            var text = note.text
            if isLetter { text = "Dear friend,\n" + text }
            if note.sender != nil { text = "“\(text)”" }
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineHeightMultiple = 1.12
            var fs: CGFloat = text.count > 120 ? 42 : (text.count > 70 ? 50 : 58)
            var attr: NSAttributedString
            var box: CGRect
            repeat {
                attr = NSAttributedString(string: text, attributes: [
                    .font: QuoteCard.serif(fs, italic: isLetter, weight: isLetter ? .regular : .medium),
                    .foregroundColor: NSColor(hex: 0xfff1dc), .paragraphStyle: para,
                ])
                box = attr.boundingRect(with: CGSize(width: 900, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
                fs -= 2
            } while box.height > 300 && fs > 28
            let qy = 790 + (330 - box.height) / 2
            attr.draw(with: CGRect(x: 90, y: qy, width: 900, height: box.height + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
            var signature = note.signature
            if let p = note.sender {
                var who = "— \(p.name)"
                if let city = p.city { who += ", \(city)" }
                if let h = p.bestHandle { who += "  \(h)" }
                signature = who
            }
            if let sig = signature {
                let sa = NSAttributedString(string: sig, attributes: [.font: QuoteCard.serif(36, italic: true), .foregroundColor: NSColor(hex: 0xe8a26a)])
                sa.draw(at: P(note.sender != nil ? (W - sa.size().width) / 2 : W - 120 - sa.size().width, qy - 60))
            }

            let footer = NSAttributedString(string: "hearth  ·  \(Holiday.countdown().lowercased())", attributes: [
                .font: NSFont.systemFont(ofSize: 22, weight: .medium), .kern: 2, .foregroundColor: NSColor(hex: 0xfff1dc).a(0.45),
            ])
            footer.draw(at: P((W - footer.size().width) / 2, 36))
        }
    }

    static func headerText(_ g: Gift) -> String {
        switch g.rarity {
        case .common: return "SANTA LEFT THIS ON MY MAC"
        case .rare: return "✦ A RARE GOLDEN GIFT ✦"
        case .legendary: return "A LETTER FROM SANTA"
        }
    }
}
