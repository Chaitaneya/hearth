import AppKit

enum CatGeo {
    static let size = CGSize(width: 120, height: 120)   // 40 × 40 art pixels (room for the Santa hat)
    static let feetY: CGFloat = 9
    /// Window is taller than the sprite so hearts / zzz can float up.
    static let window = CGSize(width: 120, height: 150)
    static let gw = 40, gh = 40
    /// Head centres (in points, facing right) used to place hearts / zzz.
    static let sitHead = P(75, 58)
    static let sleepHead = P(87, 32)
}

enum Eyes { case open, closed, happy, sleepy, grumpy }

/// A cat's colouring. Everything about the cat's art reads its colours from the current coat.
struct CatCoat {
    let id: String, name: String
    let O: UInt32, fur: UInt32, furL: UInt32, furD: UInt32, stripe: UInt32, cream: UInt32, creamD: UInt32
    let eye: UInt32       // open eyes
    let lid: UInt32       // closed / happy / sleepy eye lines, brows (must show on the fur)
    let mouth: UInt32
    let whisker: UInt32
}

/// Chibi tabby, authored on a 40×32 grid, facing right.
enum CatArt {
    static let coats: [CatCoat] = [
        CatCoat(id: "ginger", name: "Ginger", O: rgb(0x4A2410), fur: rgb(0xF7A24E), furL: rgb(0xFFC985), furD: rgb(0xDE7B2E),
                stripe: rgb(0xC9662A), cream: rgb(0xFFF4E2), creamD: rgb(0xF0D8B6), eye: rgb(0x2B1A10), lid: rgb(0x2B1A10),
                mouth: rgb(0x4A2410), whisker: rgb(0x9A6A48)),
        CatCoat(id: "midnight", name: "Midnight", O: rgb(0x0E0B12), fur: rgb(0x302B3B), furL: rgb(0x4C4659), furD: rgb(0x201C28),
                stripe: rgb(0x3D374B), cream: rgb(0xF5F5F7), creamD: rgb(0xD8D8E0), eye: rgb(0xF2D24B), lid: rgb(0xA79FBA),
                mouth: rgb(0xA79FBA), whisker: rgb(0xC9C3D4)),
        CatCoat(id: "smoke", name: "Smoke", O: rgb(0x2B2D38), fur: rgb(0x9AA2B4), furL: rgb(0xC6CCD9), furD: rgb(0x727B8F),
                stripe: rgb(0x5B6375), cream: rgb(0xF1F3F7), creamD: rgb(0xD5DAE3), eye: rgb(0x2F7A4A), lid: rgb(0x23262F),
                mouth: rgb(0x2B2D38), whisker: rgb(0x60687A)),
        CatCoat(id: "snow", name: "Snow", O: rgb(0x6B5D52), fur: rgb(0xF7F3EE), furL: rgb(0xFFFFFF), furD: rgb(0xDCD4C9),
                stripe: rgb(0xE6DED2), cream: rgb(0xFFFFFF), creamD: rgb(0xECE6DC), eye: rgb(0x3A72C4), lid: rgb(0x5E5046),
                mouth: rgb(0x6B5D52), whisker: rgb(0xB9AEA1)),
    ]
    nonisolated(unsafe) static var coat = coats[0]
    static func coat(_ id: String) -> CatCoat { coats.first { $0.id == id } ?? coats[0] }

    static var O: UInt32 { coat.O }
    static var fur: UInt32 { coat.fur }
    static var furL: UInt32 { coat.furL }
    static var furD: UInt32 { coat.furD }
    static var stripe: UInt32 { coat.stripe }
    static var cream: UInt32 { coat.cream }
    static var creamD: UInt32 { coat.creamD }
    static var eye: UInt32 { coat.eye }
    static var whisker: UInt32 { coat.whisker }
    static let pink = rgb(0xFF8FA6), white = rgb(0xFFFFFF)

    static func furShade(_ m: Mask, _ x: Int, _ y: Int) -> UInt32 { Pix.shade(m, x, y, fur, furL, furD) }

    static func head(_ c: inout Canvas, _ cx: Int, _ cy: Int, eyes: Eyes, ears: Bool = false) {
        let X = CGFloat(cx), Y = CGFloat(cy)
        var m = Mask(c.w, c.h)
        m.ellipse(X, Y, 8.7, 7.1)
        var inner = Mask(c.w, c.h)
        if ears {
            m.poly([P(X - 8.4, Y + 2.2), P(X - 6.9, Y + 10.6), P(X - 1.6, Y + 6.2)])
            m.poly([P(X + 8.4, Y + 2.2), P(X + 6.9, Y + 10.6), P(X + 1.6, Y + 6.2)])
            inner.poly([P(X - 7.0, Y + 4.2), P(X - 6.4, Y + 8.9), P(X - 3.4, Y + 6.3)])
            inner.poly([P(X + 7.0, Y + 4.2), P(X + 6.4, Y + 8.9), P(X + 3.4, Y + 6.3)])
        }
        var muzzle = Mask(c.w, c.h)
        muzzle.ellipse(X, Y - 4.1, 3.6, 2.3)
        c.draw(m, outline: O) { x, y in
            if inner[x, y] { return pink }
            if muzzle[x, y] { return cream }
            return furShade(m, x, y)
        }
        // tabby "M" on the forehead + cheek tufts
        c.set([(cx - 1, cy + 5), (cx, cy + 5), (cx - 1, cy + 6), (cx, cy + 6), (cx - 3, cy + 6), (cx + 2, cy + 6),
                (cx - 4, cy + 5), (cx + 3, cy + 5), (cx - 8, cy), (cx + 7, cy)], stripe)
        // eyes
        switch eyes {
        case .open:
            for (ex, hx) in [(cx - 5, cx - 4), (cx + 3, cx + 4)] {
                c.set([(ex, cy - 1), (ex + 1, cy - 1), (ex, cy), (ex + 1, cy), (ex, cy + 1), (ex + 1, cy + 1)], eye)
                c[hx, cy + 1] = white
            }
        case .closed:
            c.set([(cx - 6, cy), (cx - 5, cy - 1), (cx - 4, cy - 1), (cx - 3, cy),
                   (cx + 2, cy), (cx + 3, cy - 1), (cx + 4, cy - 1), (cx + 5, cy)], coat.lid)
        case .happy:
            c.set([(cx - 6, cy - 1), (cx - 5, cy), (cx - 4, cy), (cx - 3, cy - 1),
                   (cx + 2, cy - 1), (cx + 3, cy), (cx + 4, cy), (cx + 5, cy - 1)], coat.lid)
        case .sleepy:
            c.set([(cx - 6, cy), (cx - 5, cy), (cx - 4, cy), (cx - 3, cy), (cx - 5, cy - 1), (cx - 4, cy - 1),
                   (cx + 2, cy), (cx + 3, cy), (cx + 4, cy), (cx + 5, cy), (cx + 3, cy - 1), (cx + 4, cy - 1)], coat.lid)
        case .grumpy:
            // narrowed eyes under brows that slope down toward the nose
            for ex in [cx - 5, cx + 3] { c.set([(ex, cy - 1), (ex + 1, cy - 1), (ex, cy), (ex + 1, cy)], eye) }
            c.set([(cx - 7, cy + 3), (cx - 6, cy + 2), (cx - 5, cy + 2), (cx - 4, cy + 1), (cx - 3, cy + 1),
                   (cx + 2, cy + 1), (cx + 3, cy + 1), (cx + 4, cy + 2), (cx + 5, cy + 2), (cx + 6, cy + 3)], coat.lid)
        }
        // nose, mouth (a frown when grumpy), blush
        c.set([(cx - 1, cy - 3), (cx, cy - 3)], pink)
        if eyes == .grumpy {
            c.set([(cx - 2, cy - 5), (cx - 1, cy - 4), (cx, cy - 4), (cx + 1, cy - 5)], coat.mouth)
        } else {
            c.set([(cx - 2, cy - 4), (cx - 1, cy - 5), (cx, cy - 5), (cx + 1, cy - 4)], coat.mouth)
        }
        c.set([(cx - 7, cy - 2), (cx - 6, cy - 2), (cx + 5, cy - 2), (cx + 6, cy - 2)], pink)
    }


    /// A knitted red scarf tucked under the chin.
    static let hatR = rgb(0xE5383B), hatL = rgb(0xFF6B6B), hatD = rgb(0xA81F2A)
    static let furW = rgb(0xFFFFFF), furG = rgb(0xE2DCD4)

    /// A tall Santa hat: red cone whose top folds over to the back, fluffy white
    /// fur brim, and a white pom-pom on the drooping tip. The ears tuck under it.
    static func hat(_ c: inout Canvas, _ cx: Int, _ cy: Int) {
        let X = CGFloat(cx), Y = CGFloat(cy)
        var cone = Mask(c.w, c.h)
        cone.poly([P(X - 8, Y + 6), P(X + 8.5, Y + 6), P(X + 5.6, Y + 12.6), P(X + 2.2, Y + 15.6), P(X - 1.6, Y + 16.2),
                   P(X - 6.2, Y + 14.8), P(X - 10, Y + 12), P(X - 11.8, Y + 9.6), P(X - 9.6, Y + 9.9),
                   P(X - 6.6, Y + 11.4), P(X - 7.3, Y + 8.4)])
        c.draw(cone, outline: O) { x, y in
            let fx = CGFloat(x) + 0.5, fy = CGFloat(y) + 0.5
            // the folded-over flap is a touch darker so the fold reads
            if fx < X - 5 && fy > Y + 9.5 { return Pix.shade(cone, x, y, hatR, hatL, darken(hatR, 0.12)) }
            return Pix.shade(cone, x, y, hatR, hatL, hatD)
        }
        // crease where the tip folds over
        c.set([(cx - 4, cy + 14), (cx - 5, cy + 13), (cx - 6, cy + 12), (cx - 7, cy + 11)], hatD)
        // little highlight on the dome
        c.set([(cx - 1, cy + 14), (cx, cy + 14), (cx - 2, cy + 13)], hatL)
        // fluffy brim
        var brim = Mask(c.w, c.h)
        brim.rect(cx - 9, cy + 5, 18, 2)
        for k in stride(from: cx - 9, to: cx + 9, by: 3) { brim[k + 1, cy + 7] = true; brim[k, cy + 4] = true }
        c.draw(brim, outline: O) { x, y in
            if y <= cy + 4 || (y == cy + 5 && (x + y) % 2 == 0) { return furG }
            return furW
        }
        // pom-pom
        var pom = Mask(c.w, c.h)
        pom.ellipse(X - 12, Y + 9, 2.2, 2.2)
        c.draw(pom, outline: O) { x, y in
            if !pom[x, y - 1] || !pom[x + 1, y] { return furG }
            return furW
        }
    }

    static func paw(_ c: inout Canvas, _ x: CGFloat, _ y: CGFloat) {
        var m = Mask(c.w, c.h)
        m.ellipse(x, y, 1.95, 1.8)
        c.fill(m, cream, outline: O)
        c[Int(x), Int(y)] = pink   // toe bean
    }

    /// Short tabby stripes just under the top edge of a body mask.
    static func backStripes(_ c: inout Canvas, _ m: Mask, xs: [Int]) {
        for x in xs { if let t = m.topY(x) { c.set([(x, t - 1), (x, t - 2), (x + 1, t - 1)], stripe) } }
    }

    static func shadow(rx: CGFloat) -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var m = Mask(CatGeo.gw, CatGeo.gh)
        m.ellipse(20.5, 2.5, rx / PX, 1.6)
        c.fill(m, rgb(0x000000, 0.22))
        var core = Mask(CatGeo.gw, CatGeo.gh)
        core.ellipse(20.5, 2.5, rx / PX * 0.7, 1.1)
        c.fill(core, rgb(0x000000, 0.3))
        return c.image()
    }

    // MARK: Sitting

    static func sit(eyes: Eyes) -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var body = Mask(c.w, c.h)
        body.ellipse(19.5, 9.5, 8.2, 6.6)
        body.ellipse(24, 11, 5.4, 5.4)
        body.rect(21, 3, 3, 5)
        body.rect(26, 3, 3, 5)
        var chest = Mask(c.w, c.h)
        chest.ellipse(25.6, 10, 2.6, 4.2)
        c.draw(body, outline: O) { x, y in
            if y == 3 && x >= 21 { return cream }
            if chest[x, y] { return cream }
            return furShade(body, x, y)
        }
        backStripes(&c, body, xs: [13, 16, 19])
        c.set([(14, 6), (15, 5)], furD)  // haunch line
        head(&c, 25, 19, eyes: eyes)
        hat(&c, 25, 19)
        return c.image()
    }

    static func sitTail() -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var m = Mask(c.w, c.h)
        m.chain([P(14, 6), P(10, 5.6), P(7, 7.6), P(5.8, 11.5), P(6.8, 15), P(9.6, 16.6)], r: 1.65)
        c.draw(m, outline: O) { x, y in (x + y) % 4 == 0 ? stripe : furShade(m, x, y) }
        return c.image()
    }
    static let tailAnchor = P(14.5 * PX / CatGeo.size.width, 6 * PX / CatGeo.size.height)

    /// Sitting, waving one front paw (two frames).
    static func wave(_ f: Int) -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var body = Mask(c.w, c.h)
        body.ellipse(19.5, 9.5, 8.2, 6.6)
        body.ellipse(24, 11, 5.4, 5.4)
        body.rect(21, 3, 3, 5)
        var chest = Mask(c.w, c.h)
        chest.ellipse(25.6, 10, 2.6, 4.2)
        c.draw(body, outline: O) { x, y in
            if y == 3 && x >= 21 { return cream }
            if chest[x, y] { return cream }
            return furShade(body, x, y)
        }
        backStripes(&c, body, xs: [13, 16, 19])
        let tip = f == 0 ? P(33.5, 12.5) : P(35, 15.5)
        var arm = Mask(c.w, c.h)
        arm.chain([P(26.5, 8.5), tip], r: 1.3)
        c.draw(arm, outline: O) { x, y in furShade(arm, x, y) }
        paw(&c, tip.x + 0.5, tip.y + 1)
        head(&c, 25, 19, eyes: .happy)
        hat(&c, 25, 19)
        return c.image()
    }

    /// Standing up on hind legs with both paws raised (frame 1 = grabby paws).
    static func pawsUp(_ f: Int) -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var tail = Mask(c.w, c.h)
        tail.chain([P(17, 4.5), P(12, 4), P(8.6, 6.4), P(8.2, 10.4), P(9.6, 12.6)], r: 1.5)
        c.draw(tail, outline: O) { x, y in (x + y) % 4 == 0 ? stripe : furShade(tail, x, y) }
        var body = Mask(c.w, c.h)
        body.ellipse(22, 8.5, 6.8, 6)
        body.ellipse(22, 13, 5.2, 4.5)
        var belly = Mask(c.w, c.h)
        belly.ellipse(22, 9, 3.4, 4.6)
        c.draw(body, outline: O) { x, y in belly[x, y] ? cream : furShade(body, x, y) }
        for fx in [CGFloat(18.5), 25.5] {
            var foot = Mask(c.w, c.h); foot.ellipse(fx, 3.2, 2.3, 1.3)
            c.fill(foot, cream, outline: O)
        }
        let l = f == 0 ? P(10.5, 16.5) : P(10, 19.5)
        let r = f == 0 ? P(33.5, 16.5) : P(34, 14)
        var arms = Mask(c.w, c.h)
        arms.chain([P(16.5, 10.5), l], r: 1.3)
        arms.chain([P(27.5, 10.5), r], r: 1.3)
        c.draw(arms, outline: O) { x, y in furShade(arms, x, y) }
        paw(&c, l.x, l.y + 1)
        paw(&c, r.x, r.y + 1)
        head(&c, 22, 20, eyes: .happy)
        hat(&c, 22, 20)
        return c.image()
    }

    // MARK: Walking / running

    static func walk(_ i: Int, of n: Int, run: Bool) -> CGImage {
        let ph = CGFloat(i) / CGFloat(n) * 2 * .pi
        let stride: CGFloat = run ? 2.6 : 1.7
        let lift: CGFloat = run ? 2 : 1.2
        let bob: CGFloat = (cos(2 * ph) > 0.3 ? 1 : 0) * (run ? 1 : 0.6)
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        let hipY: CGFloat = 8 + bob
        func leg(_ x: CGFloat, _ p: CGFloat) -> Mask {
            var m = Mask(c.w, c.h)
            let fx = x + stride * sin(p), fy = 3.4 + max(0, cos(p)) * lift
            m.chain([P(x, hipY), P(fx, fy)], r: 1.05)
            return m
        }
        let sway: CGFloat = sin(ph) * 0.8
        var back = Mask(c.w, c.h)
        back.chain([P(10, 10 + bob), P(6.6, 12.5), P(5.4, 16.5), P(6.4 + sway, 20)], r: 1.45)
        let far = leg(13.5, ph + .pi).union(leg(26, ph))
        c.draw(back, outline: O) { x, y in (x + y) % 4 == 0 ? stripe : furShade(back, x, y) }
        c.draw(far, outline: O) { x, y in far[x, y - 1] ? furD : creamD }

        var body = Mask(c.w, c.h)
        body.ellipse(18.5, 10 + bob, run ? 10.4 : 9.6, 4.8)
        body.ellipse(25.5, 11 + bob, 4.6, 4.6)
        let nearL = leg(11.5, ph).union(leg(24, ph + .pi))
        body = body.union(nearL)
        var belly = Mask(c.w, c.h)
        belly.ellipse(26.6, 10 + bob, 2.3, 3)
        c.draw(body, outline: O) { x, y in
            if nearL[x, y] && !nearL[x, y - 1] { return cream }
            if belly[x, y] { return cream }
            return furShade(body, x, y)
        }
        backStripes(&c, body, xs: [11, 14, 17, 20])
        head(&c, 30, Int(17 + bob), eyes: .open)
        hat(&c, 30, Int(17 + bob))
        return c.image()
    }

    // MARK: Sleeping loaf

    static func sleep() -> CGImage {
        var c = Canvas(CatGeo.gw, CatGeo.gh)
        var body = Mask(c.w, c.h)
        body.ellipse(19, 8, 11, 5.6)
        body.ellipse(12, 8, 6, 5.2)
        c.draw(body, outline: O) { x, y in furShade(body, x, y) }
        backStripes(&c, body, xs: [9, 12, 15, 18, 21])
        var tail = Mask(c.w, c.h)
        tail.chain([P(7, 4.6), P(12, 3.3), P(19, 3.1), P(25.5, 3.6)], r: 1.5)
        c.draw(tail, outline: O) { x, y in (x + y) % 4 == 0 ? stripe : furShade(tail, x, y) }
        var paw = Mask(c.w, c.h)
        paw.ellipse(23.5, 4.4, 2.2, 1.3)
        c.fill(paw, cream, outline: O)
        head(&c, 29, 10, eyes: .closed)
        hat(&c, 29, 10)
        return c.image()
    }
}
