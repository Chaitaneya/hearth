import AppKit

/// Santa's sleigh: 84×30 art pixels (252×90 pt), two gallop frames.
enum SleighArt {
    static let gw = 84, gh = 30
    static let size = CGSize(width: CGFloat(gw) * PX, height: CGFloat(gh) * PX)
    static let O = rgb(0x2A160C)

    static func frame(_ f: Int) -> CGImage {
        var c = Canvas(gw, gh)
        // reins
        for x in 32...66 {
            let y = 11 + Int((CGFloat(x - 32) / 34 * 3).rounded()) - (x > 48 && x < 58 ? 1 : 0)
            c[x, y] = rgb(0xE8B94A)
        }
        reindeer(&c, x: 48, y: 11 + (f == 0 ? 0 : 1), frame: f, nose: false)
        reindeer(&c, x: 69, y: 12 + (f == 0 ? 1 : 0), frame: 1 - f, nose: true)

        // sack of toys
        var sack = Mask(gw, gh); sack.ellipse(9.5, 16, 4.6, 4.2)
        c.draw(sack, outline: O) { x, y in Pix.shade(sack, x, y, rgb(0x9A6A3A), rgb(0xC08E58), rgb(0x6E4423)) }
        c.pattern(["bb.yy", "bbryy", "..rr."], at: 7, 19, ["b": rgb(0x4A8CFF), "y": rgb(0xFFD84A), "r": rgb(0xE8384A)])

        // Santa
        var coat = Mask(gw, gh); coat.ellipse(19.5, 14, 4.6, 4.2)
        c.draw(coat, outline: O) { x, y in y == 12 ? rgb(0x1D1D1D) : Pix.shade(coat, x, y, rgb(0xE23B3B), rgb(0xFF6A6A), rgb(0xA81F24)) }
        c[20, 12] = rgb(0xFFD84A)
        var arm = Mask(gw, gh); arm.chain([P(22, 14.5), P(27, 13.5)], r: 0.9)
        c.draw(arm, outline: O) { x, _ in x >= 27 ? rgb(0x2F8A4E) : rgb(0xE23B3B) }
        var face = Mask(gw, gh); face.ellipse(21.5, 19, 2.4, 2.3)
        var beard = Mask(gw, gh); beard.ellipse(22.5, 17.2, 2.6, 1.9)
        c.draw(face.union(beard), outline: O) { x, y in beard[x, y] ? rgb(0xFAF7F2) : rgb(0xF6CAA8) }
        c[22, 19] = rgb(0x2A160C); c[23, 18] = rgb(0xFF8F8F)
        var hat = Mask(gw, gh); hat.poly([P(18.5, 20.5), P(25, 20.5), P(24, 23.5), P(15.5, 22.5)])
        c.draw(hat, outline: O) { x, y in y == 20 ? rgb(0xFAF7F2) : Pix.shade(hat, x, y, rgb(0xE23B3B), rgb(0xFF6A6A), rgb(0xA81F24)) }
        var pom = Mask(gw, gh); pom.rect(13, 21, 2, 2)
        c.fill(pom, rgb(0xFFFFFF), outline: O)

        // sleigh body
        var s = Mask(gw, gh)
        s.poly([P(4, 4.5), P(28, 4.5), P(32.5, 8), P(32, 11.5), P(14, 11.5), P(7, 17.5), P(3.5, 17), P(3, 8)])
        c.draw(s, outline: O) { x, y in
            if y == 7 { return rgb(0xFFD84A) }
            return Pix.shade(s, x, y, rgb(0xD8343E), rgb(0xFF6A70), rgb(0x9E1E28))
        }
        c.set([(12, 9), (13, 10), (14, 9), (15, 10), (16, 9)], rgb(0xFFD84A))

        // runner
        var run = Mask(gw, gh)
        run.chain([P(2, 1.6), P(30, 1.6), P(34, 3.4), P(34.6, 6), P(33, 7)], r: 0.6)
        run.rect(9, 2, 1, 3); run.rect(24, 2, 1, 3)
        c.draw(run, outline: rgb(0x5C3F0C)) { _, _ in rgb(0xFFD84A) }
        return c.image()
    }

    static func reindeer(_ c: inout Canvas, x: Int, y: Int, frame f: Int, nose: Bool) {
        let X = CGFloat(x), Y = CGFloat(y)
        let brown = rgb(0x9A6232), belly = rgb(0xD8AA72), dark = rgb(0x5E3A1A)
        var legs = Mask(c.w, c.h)
        let L: [(CGPoint, CGPoint)] = f == 0
            ? [(P(X + 3.5, Y - 1.5), P(X + 7, Y - 5)), (P(X + 2.5, Y - 1.5), P(X + 5, Y - 5.5)),
               (P(X - 3.5, Y - 1.5), P(X - 7, Y - 4.5)), (P(X - 4.5, Y - 1.5), P(X - 8, Y - 3.5))]
            : [(P(X + 3.5, Y - 1.5), P(X + 2.5, Y - 5.5)), (P(X + 2.5, Y - 1.5), P(X + 1, Y - 5)),
               (P(X - 3.5, Y - 1.5), P(X - 2.5, Y - 5.5)), (P(X - 4.5, Y - 1.5), P(X - 4, Y - 5.5))]
        for (a, b) in L { legs.chain([a, b], r: 0.55) }
        c.draw(legs, outline: O) { _, _ in dark }
        var body = Mask(c.w, c.h)
        body.ellipse(X + 0.5, Y + 0.5, 5.8, 2.7)
        body.chain([P(X + 4.5, Y + 1.5), P(X + 6.5, Y + 5)], r: 1.1)
        body.ellipse(X + 8, Y + 5.8, 2.4, 1.6)
        c.draw(body, outline: O) { xx, yy in
            if !body[xx, yy - 1] && yy < y + 1 { return belly }
            return Pix.shade(body, xx, yy, brown, lighten(brown, 0.2), darken(brown, 0.25))
        }
        c[x + 9, y + 5] = belly; c[x + 10, y + 5] = belly
        c[x + 8, y + 6] = rgb(0x1A0D06)
        c[x - 5, y + 1] = rgb(0xF3E6D2)
        // harness + bell
        for yy in (y - 1)...(y + 2) { c[x + 1, yy] = rgb(0xD0262F) }
        c[x + 1, y - 1] = rgb(0xFFD84A)
        // antlers
        c.set([(x + 6, y + 8), (x + 5, y + 9), (x + 5, y + 10), (x + 4, y + 10), (x + 6, y + 10),
               (x + 8, y + 8), (x + 9, y + 9), (x + 9, y + 10), (x + 10, y + 10), (x + 8, y + 10)], rgb(0xE0C394))
        if nose {
            c[x + 11, y + 5] = rgb(0xFF3B3B)
            c.set([(x + 12, y + 5), (x + 11, y + 6), (x + 11, y + 4)], rgb(0xFF3B3B, 0.45))
        } else {
            c[x + 11, y + 5] = rgb(0x2A160C)
        }
    }
}
