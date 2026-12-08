import AppKit

// MARK: - The wardrobe: one new snowman decoration for every 15 minutes Hearth keeps you company

enum DecoSlot { case head, eyes, nose, mouth, neck, chest, arms, hands, held, badge }

struct Deco {
    let id: String
    let name: String
    let slot: DecoSlot
    let minutes: Int
}

enum Decos {
    static let all: [Deco] = [
        Deco(id: "eyes", name: "Coal eyes", slot: .eyes, minutes: 0),
        Deco(id: "nose", name: "Carrot nose", slot: .nose, minutes: 0),
        Deco(id: "smile", name: "Coal smile", slot: .mouth, minutes: 15),
        Deco(id: "arms", name: "Twig arms", slot: .arms, minutes: 30),
        Deco(id: "scarf", name: "Red scarf", slot: .neck, minutes: 45),
        Deco(id: "buttons", name: "Coal buttons", slot: .chest, minutes: 60),
        Deco(id: "tophat", name: "Top hat", slot: .head, minutes: 75),
        Deco(id: "santahat", name: "Santa hat", slot: .head, minutes: 90),
        Deco(id: "mittens", name: "Mittens", slot: .hands, minutes: 105),
        Deco(id: "earmuffs", name: "Earmuffs", slot: .head, minutes: 120),
        Deco(id: "bowtie", name: "Bow tie", slot: .neck, minutes: 135),
        Deco(id: "candycane", name: "Candy cane", slot: .held, minutes: 150),
        Deco(id: "star", name: "Gold star", slot: .badge, minutes: 165),
        Deco(id: "crown", name: "Golden crown", slot: .head, minutes: 180),
    ]
    static func byId(_ id: String) -> Deco? { all.first { $0.id == id } }
    static func earned(minutes: Double) -> [Deco] { all.filter { Double($0.minutes) <= minutes } }
    static func next(after minutes: Double) -> Deco? { all.first { Double($0.minutes) > minutes } }
}

// MARK: - Pixel art for snow, snowballs, snowmen and their clothes

enum SnowArt {
    static let snow = rgb(0xF4F7FF), snowL = rgb(0xFFFFFF), snowD = rgb(0xC9D4F5), snowO = rgb(0x8FA3D6)
    static let coal = rgb(0x2B2B33), carrot = rgb(0xFF8A2A), carrotD = rgb(0xD9601A)
    static let red = rgb(0xE5383B), redD = rgb(0xA8242A), white = rgb(0xFFFFFF), gold = rgb(0xFFD84A), goldD = rgb(0xC99A1C)
    static let twig = rgb(0x6B4226), black = rgb(0x1E1E26), pink = rgb(0xFF8FB4), grey = rgb(0x9AA0AE), water = rgb(0x9FC4FF, 0.55)

    /// Snow lying on the ground, one column per art pixel.
    static func ground(_ heights: [CGFloat], maxH: Int) -> CGImage {
        var c = Canvas(max(1, heights.count), maxH)
        for (x, hf) in heights.enumerated() {
            let h = min(maxH, Int(hf.rounded()))
            guard h > 0 else { continue }
            for y in 0..<h {
                c[x, y] = y == h - 1 ? snowL : (y >= h - 3 ? snow : snowD)
            }
            if (x * 13 + h * 7) % 29 == 0 { c[x, h - 1] = rgb(0xE6F0FF) }
        }
        return c.image()
    }

    struct Rendered {
        let image: CGImage
        let canvas: Canvas
        let centerX: Int
        /// Art-pixel rows from the bottom of the image to the bottom of the lowest ball.
        let base: Int
        let headTop: Int
    }

    /// A stack of snowballs (bottom first), dressed in what it wears. `spin` rolls the speckles,
    /// `melt` 0…1 shrinks it into a puddle, `sweating` adds a worried drop.
    static func stack(_ s: YardStack, spin: CGFloat, sweating: Bool) -> Rendered {
        let melt = CGFloat(s.melt)
        let radii = s.balls.map { max(2, Int((CGFloat($0.r) * (1 - 0.55 * melt)).rounded())) }
        let maxR = radii.max() ?? 3
        let worn = Set(s.worn)
        let snowman = radii.count >= 2
        let armReach = snowman && worn.contains("arms") ? Int(CGFloat(radii[radii.count - 2]) * 1.1) + 7 : 0
        let W = 2 * maxR + 14 + 2 * armReach
        let base = 2
        var centers: [Int] = []
        var y = base
        for (i, r) in radii.enumerated() {
            if i == 0 { centers.append(y + r) } else {
                let prev = radii[i - 1]
                centers.append(centers[i - 1] + prev + r - max(1, min(prev, r) / 3))
            }
            y = centers[i] + r
        }
        let headR = radii.last ?? 3
        let headY = centers.last ?? base + headR
        let H = headY + headR + 14
        let cx = W / 2
        var c = Canvas(W, H)

        if melt > 0.08 {                                     // puddle
            var m = Mask(W, H)
            m.ellipse(CGFloat(cx) + 0.5, 1, CGFloat(maxR) * (0.7 + melt * 0.9), 1.6)
            c.fill(m, water)
        }
        for (i, r) in radii.enumerated() {
            let cy = centers[i]
            var m = Mask(W, H)
            let squash: CGFloat = i == 0 ? 1 - 0.22 * melt : 1
            m.ellipse(CGFloat(cx) + 0.5, CGFloat(cy) + 0.5 - (1 - squash) * CGFloat(r), CGFloat(r), CGFloat(r) * squash)
            c.draw(m, outline: snowO) { x, y in Pix.shade(m, x, y, snow, snowL, snowD) }
            for k in 0..<3 {                                // speckles roll with the ball
                let a = spin + CGFloat(k) * 2.094 + CGFloat(i)
                let sx = cx + Int((cos(a) * CGFloat(r) * 0.55).rounded()), sy = cy + Int((sin(a) * CGFloat(r) * 0.55).rounded())
                if m[sx, sy] { c[sx, sy] = rgb(0xD6E0F8) }
            }
        }

        if snowman {
            let head = (x: cx, y: headY, r: headR)
            let body = (x: cx, y: centers[centers.count - 2], r: radii[radii.count - 2])
            let ordered = ["arms", "buttons", "star", "scarf", "bowtie", "eyes", "smile", "nose", "tophat", "santahat", "earmuffs", "crown", "mittens", "candycane"]
            for id in ordered where worn.contains(id) { dress(&c, id, head: head, body: body, arms: armReach) }
        } else if worn.contains("eyes") || worn.contains("nose") {
            let head = (x: cx, y: centers.first ?? base, r: radii.first ?? 3)
            for id in ["eyes", "nose"] where worn.contains(id) { dress(&c, id, head: head, body: head, arms: 0) }
        }

        if sweating {                                        // worried drop by the head
            let x = cx - headR - 2, y0 = headY + headR / 2
            c.set([(x, y0), (x, y0 - 1), (x - 1, y0 - 1), (x + 1, y0 - 1), (x, y0 - 2)], rgb(0x7FB2FF))
            c[x, y0 + 1] = rgb(0x7FB2FF)
        }
        return Rendered(image: c.image(), canvas: c, centerX: cx, base: base, headTop: headY + headR)
    }

    /// Put one piece of clothing on: the snowman faces right.
    static func dress(_ c: inout Canvas, _ id: String, head h: (x: Int, y: Int, r: Int), body b: (x: Int, y: Int, r: Int), arms reach: Int) {
        let neckY = h.y - h.r
        switch id {
        case "eyes":
            let ex = max(2, h.r / 3), ey = h.y + max(1, h.r / 4)
            for dx in [-ex + 1, ex + 1] { c.set([(h.x + dx, ey), (h.x + dx + 1, ey), (h.x + dx, ey + 1), (h.x + dx + 1, ey + 1)], coal) }
        case "nose":
            let y = h.y, len = max(3, h.r * 2 / 3)
            for i in 0..<len { c[h.x + 1 + i, y] = carrot }
            for i in 0..<max(1, len - 2) { c[h.x + 1 + i, y - 1] = carrotD }
        case "smile":
            let y = h.y - max(2, h.r / 2)
            for (dx, dy) in [(-3, 1), (-2, 0), (-1, 0), (1, 0), (2, 0), (3, 1)] { c[h.x + dx + 1, y + dy] = coal }
        case "arms":
            for side in [-1, 1] {
                let x0 = b.x + side * (b.r - 1), y0 = b.y + b.r / 3
                for i in 0..<reach {
                    let x = x0 + side * i, y = y0 + i / 2
                    c[x, y] = twig
                    if i == reach / 2 { c.set([(x + side, y + 2), (x, y + 1)], twig) }
                }
            }
        case "mittens":
            guard reach > 0 else { return }
            for side in [-1, 1] {
                let x = b.x + side * (b.r - 1 + reach), y = b.y + b.r / 3 + reach / 2
                for dx in -1...1 { for dy in -1...1 { c[x + dx, y + dy] = red } }
                c[x + side * 2, y + 1] = red
                c.set([(x - 1, y - 2), (x, y - 2), (x + 1, y - 2)], white)
            }
        case "candycane":
            let x = b.x + (b.r - 1 + max(reach, 4)), y = b.y + b.r / 3 + max(reach, 4) / 2
            c.pattern(["RW.", "..R", "..W", "..R", "..W", "..R"].map { $0 }, at: x - 1, y - 3, ["R": red, "W": white])
        case "scarf":
            let w = h.r + 2
            for x in (h.x - w)...(h.x + w) { for dy in 0..<3 { c[x, neckY + dy - 1] = (x + dy) % 4 == 0 ? white : red } }
            for dy in 0..<6 { for dx in 0..<3 { c[h.x - w + 1 + dx, neckY - 2 - dy] = (dy % 3 == 2) ? white : redD } }
        case "bowtie":
            c.pattern(["RR...RR", "RRRDRRR", "RRRDRRR", "RR...RR"], at: h.x - 2, neckY - 3, ["R": red, "D": redD])
        case "buttons":
            for i in 0..<3 {
                let y = b.y + b.r / 2 - i * max(3, b.r / 2)
                c.set([(b.x + 1, y), (b.x + 2, y), (b.x + 1, y - 1), (b.x + 2, y - 1)], coal)
            }
        case "star":
            c.pattern([".Y.", "YYY", "Y.Y"], at: b.x - b.r / 2 - 1, b.y + b.r / 4, ["Y": gold])
        case "tophat":
            let top = h.y + h.r - 1
            c.pattern(["..KKKKKKK..", "..KKKKKKK..", "..KKKKKKK..", "..KKKKKKK..", "..RRRRRRR..", "..KKKKKKK..", "KKKKKKKKKKK"],
                      at: h.x - 4, top, ["K": black, "R": red])
        case "santahat":
            let top = h.y + h.r - 2
            c.pattern(["........WW.", ".......WWW.", "......RR...", ".....RRRR..", "....RRRRRR.", "...RRRRRRRR", "..RRRRRRRRR", ".WWWWWWWWWWW", ".WWWWWWWWWWW"],
                      at: h.x - 5, top, ["R": red, "W": white])
        case "earmuffs":
            for x in (h.x - h.r + 1)...(h.x + h.r + 1) {
                let dx = CGFloat(x - h.x - 1) / CGFloat(h.r)
                c[x, h.y + Int((CGFloat(h.r) * sqrt(max(0, 1 - dx * dx))).rounded()) + 1] = grey
            }
            for side in [-1, 1] {
                let x = h.x + 1 + side * (h.r + 1)
                for dx in -1...1 { for dy in -1...2 { c[x + dx, h.y + dy] = pink } }
            }
        case "crown":
            c.pattern(["Y...Y...Y", "YY.YRY.YY", "YYYYYYYYY", "DDDDDDDDD"], at: h.x - 3, h.y + h.r - 1, ["Y": gold, "R": red, "D": goldD])
        default: break
        }
    }

    /// Pieces that read better on their own than on a little snowball.
    private static let standalone: [String: [String]] = [
        "arms": ["..............T.", "...........T.T..", "............T...", "...........T....", "..........T.....", ".........T......",
                 "........T.......", ".......T........", "......T.........", ".....T.T........", "....T...T.......", "...T............"],
        "mittens": ["................", "..RRR......RRR..", ".RRRRR....RRRRR.", ".RRRRRR..RRRRRR.", ".RRRRR....RRRRR.", "..RRRR....RRRR..",
                    "..RRRR....RRRR..", "..WWWW....WWWW..", "..WWWW....WWWW.."],
        "candycane": ["....RWRW....", "...W....R...", "...R....W...", "........R...", "........W...", "........R...", "........W...",
                      "........R...", "........W...", "........R...", "........W...", "........R..."],
        "scarf": ["RRWRRRWRRRWRRR", "RRWRRRWRRRWRRR", "RRWRRRWRRRWRRR", "..........RRR.", "..........WWW.", "..........RRR.", "..........RRR.",
                  "..........WWW.", "..........RRR."],
        "bowtie": ["RR.....RR", "RRRR.RRRR", "RRRRDRRRR", "RRRRDRRRR", "RRRR.RRRR", "RR.....RR"],
        "star": ["....Y....", "...YYY...", "YYYYYYYYY", ".YYYYYYY.", "..YYYYY..", ".YYY.YYY.", ".YY...YY."],
    ]

    /// 18×18 icon for the wardrobe.
    static func icon(_ id: String) -> CGImage {
        var c = Canvas(18, 18)
        if let rows = standalone[id] {
            let w = rows.map(\.count).max() ?? 0
            c.pattern(rows, at: (18 - w) / 2, (18 - rows.count) / 2, ["T": twig, "R": red, "W": white, "D": redD, "Y": gold])
            return c.image()
        }
        let headOnly: Set<String> = ["eyes", "nose", "smile", "tophat", "santahat", "earmuffs", "crown", "scarf", "bowtie"]
        if headOnly.contains(id) {
            var m = Mask(18, 18)
            let cy = ["tophat", "santahat", "crown"].contains(id) ? 6 : 8
            m.ellipse(8.5, CGFloat(cy) + 0.5, 6, 6)
            c.draw(m, outline: snowO) { x, y in Pix.shade(m, x, y, snow, snowL, snowD) }
            dress(&c, id, head: (x: 8, y: cy, r: 6), body: (x: 8, y: cy, r: 6), arms: 0)
        } else {
            var m = Mask(18, 18)
            m.ellipse(8.5, 8.5, 7, 7)
            c.draw(m, outline: snowO) { x, y in Pix.shade(m, x, y, snow, snowL, snowD) }
            dress(&c, id, head: (x: 8, y: 13, r: 3), body: (x: 8, y: 8, r: 7), arms: id == "arms" || id == "mittens" || id == "candycane" ? 3 : 0)
        }
        return c.image()
    }
}

// MARK: - A little toast: "New for your snowman: Red scarf"

@MainActor
enum Toast {
    private static var current: PetPanel?

    static func show(_ text: String, icon: CGImage?, near anchor: CGRect, level: NSWindow.Level) {
        current?.orderOut(nil)
        let view = ToastView(text: text, icon: icon)
        let size = view.frame.size
        let panel = PetPanel(size: size, scaled: false)
        panel.ignoresMouseEvents = false
        view.onClick = { [weak panel] in panel?.orderOut(nil) }
        panel.contentView = view
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = P(anchor.midX - size.width / 2, anchor.maxY + 12)
        o.x = min(max(o.x, vf.minX + 8), vf.maxX - size.width - 8)
        o.y = min(max(o.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrameOrigin(o)
        panel.level = level
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        current = panel
        after(5.5) {
            guard current === panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 }, completionHandler: {
                MainActor.assumeIsolated { panel.orderOut(nil) }
            })
        }
    }
}

class ClickView: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { onClick?() }
}

/// The toast's box, drawn by hand: cream paper, an ink border, an optional pixel icon, the words. Everything is
/// painted in draw(), so nothing the system manages (a text field, a styled backing layer) can repaint it dark later.
final class ToastView: ClickView {
    private static let ink = NSColor(srgbRed: 0.23, green: 0.16, blue: 0.13, alpha: 1)
    private static let paper = NSColor(srgbRed: 1, green: 0.973, blue: 0.925, alpha: 1)
    private let text: NSAttributedString
    private let icon: CGImage?
    private let iconSize: CGFloat

    init(text: String, icon: CGImage?) {
        self.text = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: ToastView.ink,
        ])
        self.icon = icon
        iconSize = icon == nil ? 0 : 36
        super.init(frame: CGRect(x: 0, y: 0, width: ceil(self.text.size().width) + iconSize + 38, height: 52))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        ToastView.paper.setFill()
        bounds.fill()
        ToastView.ink.setStroke()
        let edge = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        edge.lineWidth = 3
        edge.stroke()
        if let icon, let ctx = NSGraphicsContext.current?.cgContext {
            ctx.interpolationQuality = .none                  // pixel art stays crisp
            ctx.draw(icon, in: CGRect(x: 12, y: 8, width: iconSize, height: iconSize))
        }
        let ts = text.size()
        text.draw(at: P(18 + iconSize, ((bounds.height - ts.height) / 2).rounded()))
    }
}

// MARK: - The wardrobe panel: click a snowman to dress it

@MainActor
final class DressPanel {
    private static var current: DressPanel?
    private let panel: PetPanel
    private var monitor: Any?
    private var buttons: [String: NSButton] = [:]
    private let isWorn: (String) -> Bool
    private let toggle: (String) -> Void

    static func show(near anchor: CGRect, level: NSWindow.Level, unlocked: Set<String>, minutes: Double,
                     isWorn: @escaping (String) -> Bool, toggle: @escaping (String) -> Void) {
        current?.close()
        let p = DressPanel(unlocked: unlocked, minutes: minutes, isWorn: isWorn, toggle: toggle)
        p.present(near: anchor, level: level)
        current = p
    }

    static func closeAny() { current?.close() }

    private init(unlocked: Set<String>, minutes: Double, isWorn: @escaping (String) -> Bool, toggle: @escaping (String) -> Void) {
        self.isWorn = isWorn
        self.toggle = toggle
        let cols = 5, cell = CGSize(width: 64, height: 74)
        let rows = (Decos.all.count + cols - 1) / cols
        let size = CGSize(width: CGFloat(cols) * cell.width + 36, height: CGFloat(rows) * cell.height + 104)
        panel = PetPanel(size: size, scaled: false)
        panel.ignoresMouseEvents = false
        panel.hasShadow = true
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(srgbRed: 1, green: 0.973, blue: 0.925, alpha: 1).cgColor
        view.layer?.borderColor = NSColor(srgbRed: 0.23, green: 0.16, blue: 0.13, alpha: 1).cgColor
        view.layer?.borderWidth = 4
        let ink = NSColor(srgbRed: 0.23, green: 0.16, blue: 0.13, alpha: 1)
        let muted = NSColor(srgbRed: 0.545, green: 0.459, blue: 0.388, alpha: 1)

        let stripe = CALayer()
        stripe.frame = CGRect(x: 0, y: size.height - 8, width: size.width, height: 8)
        stripe.backgroundColor = NSColor(srgbRed: 0.898, green: 0.22, blue: 0.231, alpha: 1).cgColor
        view.layer?.addSublayer(stripe)

        let title = NSTextField(labelWithString: "Dress your snowman")
        title.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        title.textColor = ink
        title.frame = CGRect(x: 18, y: size.height - 44, width: size.width - 36, height: 24)
        view.addSubview(title)
        let next = Decos.next(after: minutes)
        let sub = NSTextField(labelWithString: next.map { "Next: \($0.name) in \(max(1, Int((Double($0.minutes) - minutes).rounded(.up)))) min of Hearth time" } ?? "You've earned every piece. Merry Christmas!")
        sub.font = NSFont.systemFont(ofSize: 12)
        sub.textColor = muted
        sub.frame = CGRect(x: 18, y: size.height - 64, width: size.width - 36, height: 18)
        view.addSubview(sub)

        for (i, d) in Decos.all.enumerated() {
            let col = i % cols, row = i / cols
            let x = 18 + CGFloat(col) * cell.width, y = size.height - 76 - CGFloat(row + 1) * cell.height
            let b = FirstMouseButton(frame: CGRect(x: x + 4, y: y + 18, width: 56, height: 56))
            b.isBordered = false
            b.imageScaling = .scaleProportionallyUpOrDown
            b.image = NSImage(cgImage: Pix.upscale(SnowArt.icon(d.id), 6), size: CGSize(width: 54, height: 54))
            b.wantsLayer = true
            b.layer?.cornerRadius = 0
            let have = unlocked.contains(d.id)
            b.isEnabled = have
            b.alphaValue = have ? 1 : 0.3
            b.toolTip = have ? d.name : "\(d.name): unlocks after \(d.minutes) min of Hearth time"
            b.target = self
            b.action = #selector(tapped(_:))
            b.identifier = NSUserInterfaceItemIdentifier(d.id)
            view.addSubview(b)
            buttons[d.id] = b
            let name = NSTextField(labelWithString: have ? d.name : "\(d.minutes) min")
            name.font = NSFont.systemFont(ofSize: 10, weight: .medium)
            name.textColor = have ? ink : muted
            name.alignment = .center
            name.frame = CGRect(x: x, y: y + 2, width: cell.width, height: 14)
            view.addSubview(name)
        }

        let done = FirstMouseButton(title: "Done", target: nil, action: nil)
        done.bezelStyle = .rounded
        done.frame = CGRect(x: size.width - 96, y: 12, width: 80, height: 30)
        done.target = self
        done.action = #selector(closeTapped)
        view.addSubview(done)
        panel.contentView = view
        refresh()
    }

    private func refresh() {
        for (id, b) in buttons {
            b.layer?.backgroundColor = isWorn(id) ? NSColor(srgbRed: 1, green: 0.847, blue: 0.29, alpha: 0.55).cgColor : NSColor.clear.cgColor
        }
    }

    @objc private func tapped(_ b: NSButton) {
        guard let id = b.identifier?.rawValue else { return }
        toggle(id)
        refresh()
    }

    @objc private func closeTapped() { close() }

    private func present(near a: CGRect, level: NSWindow.Level) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = P(a.midX - size.width / 2, a.maxY + 16)
        o.x = min(max(o.x, vf.minX + 8), vf.maxX - size.width - 8)
        o.y = min(max(o.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrameOrigin(o)
        panel.level = level
        panel.orderFrontRegardless()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.panel.frame.contains(NSEvent.mouseLocation) { self.close() }
            }
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel.orderOut(nil)
        if DressPanel.current === self { DressPanel.current = nil }
    }
}
