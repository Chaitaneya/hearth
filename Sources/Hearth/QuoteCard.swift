import AppKit

/// The little paper card that pops out of an opened gift.
@MainActor
final class QuoteCard {
    static var current: QuoteCard?

    let panel: PetPanel
    private let note: Note
    private let gift: Gift
    private var monitors: [Any] = []
    private var closeTimer: Timer?
    private weak var copyButton: NSButton?

    static let width: CGFloat = 320

    static func show(note: Note, gift: Gift, near anchor: CGRect, level: NSWindow.Level) {
        current?.dismiss()
        let c = QuoteCard(note: note, gift: gift)
        current = c
        c.present(near: anchor, level: level)
    }

    static func serif(_ size: CGFloat, italic: Bool = false, weight: NSFont.Weight = .regular) -> NSFont {
        var d = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.serif) ?? NSFont.systemFont(ofSize: size).fontDescriptor
        if italic { d = d.withSymbolicTraits(.italic) }
        return NSFont(descriptor: d, size: size) ?? NSFont.systemFont(ofSize: size)
    }

    init(note: Note, gift: Gift) {
        self.note = note
        self.gift = gift
        let view: NSView & GiftCardContent = note.sender.map { SenderCardView(note: note, gift: gift, sender: $0) } ?? CardView(note: note, gift: gift)
        panel = PetPanel(size: view.frame.size, scaled: false)
        panel.hasShadow = true
        panel.ignoresMouseEvents = false
        panel.contentView = view
        view.onClose = { [weak self] in self?.dismiss() }
        view.onCopy = { [weak self] in self?.copyCard() }
        view.onSave = { [weak self] in self?.saveCard() }
        (view as? SenderCardView)?.onReport = { [weak self] id in
            guard let self else { return }
            BigFire.shared.report(id)
            let frame = self.panel.frame, level = self.panel.level
            self.dismiss()
            Toast.show("Reported. The fire won’t carry that wish to anybody else.", icon: nil, near: frame, level: level)
        }
        copyButton = view.copyButton
    }

    private func present(near a: CGRect, level: NSWindow.Level) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = P(a.midX - size.width / 2, a.maxY + 70)
        if o.y + size.height > vf.maxY - 8 { o.y = max(vf.minY + 8, a.minY + 40) ; o.x = a.minX - size.width - 30 }
        if o.x < vf.minX + 8 { o.x = a.maxX + 30 }
        o.x = min(max(o.x, vf.minX + 8), vf.maxX - size.width - 8)
        o.y = min(max(o.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrameOrigin(o)
        panel.level = level
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        if let layer = panel.contentView?.layer {
            layer.anchorPoint = P(0.5, 0)
            layer.position = P(size.width / 2, 0)
            let spring = CASpringAnimation(keyPath: "transform.scale")
            spring.fromValue = 0.6
            spring.toValue = 1
            spring.damping = 11
            spring.stiffness = 170
            spring.mass = 0.9
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "in")
            let rot = CASpringAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = -0.08
            rot.toValue = 0
            rot.damping = 9
            rot.stiffness = 120
            rot.duration = rot.settlingDuration
            layer.add(rot, forKey: "tilt")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }

        // Click anywhere else to close.
        after(0.15) { [weak self] in
            guard let self else { return }
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
                MainActor.assumeIsolated { QuoteCard.current?.dismiss() }
            }) { self.monitors.append(g) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { e in
                MainActor.assumeIsolated {
                    if let c = QuoteCard.current, e.window !== c.panel { c.dismiss() }
                }
                return e
            }) { self.monitors.append(l) }
        }
        scheduleAutoClose(30)
    }

    private func scheduleAutoClose(_ s: Double) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let c = QuoteCard.current else { return }
                if c.panel.frame.contains(NSEvent.mouseLocation) { c.scheduleAutoClose(8) } else { c.dismiss() }
            }
        }
    }

    func dismiss() {
        closeTimer?.invalidate()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if QuoteCard.current === self { QuoteCard.current = nil }
        let p = panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { p.orderOut(nil) }
        })
    }

    private func copyCard() {
        let img = ShareCard.render(note: note, gift: gift)
        let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([ns])
        retitle(copyButton, "Copied!")
        after(1.6) { [weak self] in self.map { $0.retitle($0.copyButton, "Copy card") } }
    }

    /// Change a button's words but keep its look (and the gap after its icon, if it has one).
    private func retitle(_ b: NSButton?, _ text: String) {
        guard let b else { return }
        let style = b.attributedTitle.length > 0 ? b.attributedTitle.attributes(at: 0, effectiveRange: nil) : [:]
        b.attributedTitle = NSAttributedString(string: (b.image != nil ? "  " : "") + text, attributes: style)
    }

    private func saveCard() {
        let img = ShareCard.render(note: note, gift: gift)
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Hearth", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = dir.appendingPathComponent("Gift \(f.string(from: Date())).png")
        do {
            try Art.savePNG(img, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSLog("Hearth: could not save card: \(error)")
        }
    }
}

@MainActor
protocol GiftCardContent: AnyObject {
    var onClose: (() -> Void)? { get set }
    var onCopy: (() -> Void)? { get set }
    var onSave: (() -> Void)? { get set }
    var copyButton: NSButton! { get }
}

final class CardView: NSView, GiftCardContent {
    var onClose: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    private(set) var copyButton: NSButton!
    private let rarity: Rarity
    private let seed: UInt64

    // A gift tag: a framed card, the gift on top, the words centred under a little ornament.
    private let pad: CGFloat = 30
    private static let frameInset: CGFloat = 9
    private let ink = NSColor(hex: 0x3b2a20)
    private let muted = NSColor(hex: 0x8b7563)
    private let brown = NSColor(hex: 0x7a4a2c)
    private var ornamentY: CGFloat = 0
    private static func centered() -> NSParagraphStyle { let p = NSMutableParagraphStyle(); p.alignment = .center; return p }
    private static func right() -> NSParagraphStyle { let p = NSMutableParagraphStyle(); p.alignment = .right; return p }

    /// The frame's colour, and the title's.
    static func accent(_ r: Rarity) -> NSColor {
        switch r {
        case .common: return NSColor(hex: 0xb8323a)
        case .rare: return NSColor(hex: 0xc0901c)
        case .legendary: return NSColor(hex: 0x8e1a22)
        }
    }

    init(note: Note, gift: Gift) {
        rarity = gift.rarity
        seed = gift.seed
        let W = QuoteCard.width
        let inner = W - pad * 2
        let isLetter = gift.rarity == .legendary

        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = isLetter ? 1.16 : 1.14
        para.paragraphSpacing = 4
        para.alignment = isLetter ? .left : .center
        var body = note.text
        if isLetter { body = "Dear friend,\n" + body }
        let quoteAttr = NSAttributedString(string: body, attributes: [
            .font: QuoteCard.serif(isLetter ? 16 : 19, italic: isLetter), .foregroundColor: ink, .paragraphStyle: para,
        ])
        func height(_ w: CGFloat) -> CGFloat {
            ceil(quoteAttr.boundingRect(with: CGSize(width: w, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        }
        // balanced lines: the narrowest width that still needs no extra line, so the last line isn't a lonely word
        var qw = inner
        if !isLetter {
            let full = height(inner)
            var lo = inner * 0.55, hi = inner
            while hi - lo > 2 { let mid = (lo + hi) / 2; if height(mid) > full { lo = mid } else { hi = mid } }
            qw = ceil(hi)
        }
        // measured at qw; the label gets a little more room than that, so it never wraps an extra line
        let qh = height(qw) + 6
        qw += 8
        let sigH: CGFloat = note.signature == nil ? 0 : 26
        let H = 22 + 38 + 12 + 14 + 10 + 8 + 14 + qh + sigH + 16 + 15 + 12 + 24 + 14
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        // the gift, centred at the top
        var y = H - 22 - 38
        let look = GiftArt.look(for: gift)
        let icon = NSImageView(frame: CGRect(x: (W - 38) / 2, y: y, width: 38, height: 38))
        let gimg = Pix.upscale(GiftArt.full(look), 6)
        icon.image = NSImage(cgImage: gimg, size: NSSize(width: gimg.width, height: gimg.height))
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)

        // what it is, in small capitals
        y -= 12 + 14
        let title = note.title.replacingOccurrences(of: "✦ ", with: "")
        let t = NSTextField(labelWithAttributedString: NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold), .kern: 2, .foregroundColor: CardView.accent(rarity),
            .paragraphStyle: CardView.centered(),
        ]))
        t.alignment = .center
        t.frame = CGRect(x: pad - 10, y: y, width: inner + 20, height: 14)
        addSubview(t)

        // a little ornament (drawn), then the words
        y -= 10 + 8
        ornamentY = y + 4
        y -= 14 + qh
        let quote = NSTextField(wrappingLabelWithString: "")
        quote.attributedStringValue = quoteAttr
        quote.frame = CGRect(x: (W - qw) / 2 - 2, y: y, width: qw + 4, height: qh)
        quote.isSelectable = false
        addSubview(quote)

        if let sig = note.signature {
            y -= sigH
            let s = NSTextField(labelWithAttributedString: NSAttributedString(string: sig, attributes: [
                .font: QuoteCard.serif(17, italic: true), .foregroundColor: NSColor(hex: 0x8e1a22),
                .paragraphStyle: CardView.right(),
            ]))
            s.frame = CGRect(x: pad, y: y, width: inner, height: 24)
            addSubview(s)
        }

        // when
        y -= 16 + 15
        let df = DateFormatter(); df.dateFormat = "d MMMM"
        let when = NSTextField(labelWithAttributedString: NSAttributedString(string: "\(df.string(from: Date())) · \(Holiday.countdown())", attributes: [
            .font: QuoteCard.serif(12.5, italic: true), .foregroundColor: muted, .paragraphStyle: CardView.centered(),
        ]))
        when.alignment = .center
        when.frame = CGRect(x: pad - 10, y: y, width: inner + 20, height: 16)
        addSubview(when)

        // keep it: two quiet links, centred
        copyButton = link("Copy card", action: #selector(copyTapped))
        let save = link("Save image", action: #selector(saveTapped))
        let dot = NSTextField(labelWithAttributedString: NSAttributedString(string: "·", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: muted.a(0.6),
        ]))
        dot.sizeToFit()
        let gap: CGFloat = 8
        let rowW = copyButton.frame.width + gap + dot.frame.width + gap + save.frame.width
        var x = (W - rowW) / 2
        let by: CGFloat = 14
        copyButton.frame.origin = P(x, by); x += copyButton.frame.width + gap
        dot.frame.origin = P(x, by + 3); x += dot.frame.width + gap
        save.frame.origin = P(x, by)
        addSubview(dot)

        // its number, top left; close, top right
        let inset = CardView.frameInset
        let count = Store.shared.openedCount
        let no = NSTextField(labelWithAttributedString: NSAttributedString(string: "No. \(max(1, count))", attributes: [
            .font: QuoteCard.serif(11.5, italic: true), .foregroundColor: muted.a(0.85),
        ]))
        no.frame = CGRect(x: inset + 12, y: H - inset - 12 - 15, width: 80, height: 15)
        addSubview(no)
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - inset - 12 - 16, y: H - inset - 12 - 15, width: 18, height: 18)
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func link(_ title: String, action: Selector) -> NSButton {
        let b = FirstMouseButton(title: title, target: self, action: action)
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: brown,
        ])
        b.sizeToFit()
        b.frame.size = CGSize(width: b.frame.width + 2, height: 22)
        addSubview(b)
        return b
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func copyTapped() { onCopy?() }
    @objc private func saveTapped() { onSave?() }

    override func draw(_ dirtyRect: NSRect) {
        CardView.tag(bounds, rarity: rarity, seed: seed)
        CardView.ornament(center: P(bounds.midX, ornamentY), rarity: rarity)
    }

    /// The tag: warm paper with a faint grain, a double frame in the rarity's colour, a star at each corner.
    static func tag(_ bounds: CGRect, rarity: Rarity, seed: UInt64) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath.rrect(r, 14)
        let top: NSColor, bottom: NSColor
        switch rarity {
        case .common: top = NSColor(hex: 0xfffbf3); bottom = NSColor(hex: 0xf7ecda)
        case .rare: top = NSColor(hex: 0xfffcee); bottom = NSColor(hex: 0xf8e9bf)
        case .legendary: top = NSColor(hex: 0xfffaf3); bottom = NSColor(hex: 0xf5e3d2)
        }
        gradient(bottom, top).draw(in: p, angle: 90)
        NSGraphicsContext.current?.saveGraphicsState()
        p.addClip()
        var rnd = Rand(seed % 100_000 + 7)
        for _ in 0..<220 {
            NSColor(hex: 0x7a4a2c).a(rnd.range(0.025, 0.06)).setFill()
            let d = rnd.range(0.4, 0.8)
            NSBezierPath.oval(rnd.range(0, bounds.width), rnd.range(0, bounds.height), d, d).fill()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor(hex: 0xdcc6a2).setStroke()
        p.lineWidth = 1
        p.stroke()

        let a = accent(rarity)
        let fr = bounds.insetBy(dx: frameInset, dy: frameInset)
        let outer = NSBezierPath.rrect(fr, 8)
        outer.lineWidth = 1.4
        a.a(rarity == .rare ? 0.75 : 0.55).setStroke()
        outer.stroke()
        let innerP = NSBezierPath.rrect(fr.insetBy(dx: 3.5, dy: 3.5), 5.5)
        innerP.lineWidth = 0.7
        (rarity == .legendary ? NSColor(hex: 0xd4a537) : a).a(0.4).setStroke()
        innerP.stroke()
        // corner stars sit on the frame, with a little paper behind them so the lines stop short
        let paperBehind = rarity == .rare ? NSColor(hex: 0xfcf3d6) : NSColor(hex: 0xfcf4e8)
        for c in [P(fr.minX + 6, fr.minY + 6), P(fr.maxX - 6, fr.minY + 6), P(fr.minX + 6, fr.maxY - 6), P(fr.maxX - 6, fr.maxY - 6)] {
            paperBehind.setFill(); NSBezierPath.oval(c.x, c.y, 6, 6).fill()
            star(c, 5.5, rarity == .common ? NSColor(hex: 0x3f8f55) : a)
        }
    }

    /// A short rule, a star, a short rule.
    static func ornament(center c: CGPoint, rarity: Rarity) {
        let a = accent(rarity)
        a.a(0.45).setFill()
        NSBezierPath(rect: CGRect(x: c.x - 34, y: c.y - 0.5, width: 24, height: 1)).fill()
        NSBezierPath(rect: CGRect(x: c.x + 10, y: c.y - 0.5, width: 24, height: 1)).fill()
        star(c, 4.5, a)
        if rarity == .rare {
            star(P(c.x - 42, c.y), 2.2, a.a(0.7))
            star(P(c.x + 42, c.y), 2.2, a.a(0.7))
        }
    }

    /// A four-pointed star.
    static func star(_ c: CGPoint, _ r: CGFloat, _ color: NSColor) {
        let k = r * 0.28
        color.setFill()
        NSBezierPath.poly([P(c.x, c.y + r), P(c.x + k, c.y + k), P(c.x + r, c.y), P(c.x + k, c.y - k),
                           P(c.x, c.y - r), P(c.x - k, c.y - k), P(c.x - r, c.y), P(c.x - k, c.y + k)]).fill()
    }

    static func paper(_ bounds: CGRect, rarity: Rarity, pad: CGFloat, dividerY: CGFloat) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath.rrect(r, 16)
        let top: NSColor, bottom: NSColor
        switch rarity {
        case .common: top = NSColor(hex: 0xfffaf0); bottom = NSColor(hex: 0xf6e8d0)
        case .rare: top = NSColor(hex: 0xfffbea); bottom = NSColor(hex: 0xf6e3b0)
        case .legendary: top = NSColor(hex: 0xfff8f0); bottom = NSColor(hex: 0xf3dcc8)
        }
        gradient(bottom, top).draw(in: p, angle: 90)
        NSGraphicsContext.current?.saveGraphicsState()
        p.addClip()
        let band = CGRect(x: 0, y: bounds.height - 6, width: bounds.width, height: 6)
        let a: NSColor = rarity == .rare ? NSColor(hex: 0xe0b03a) : NSColor(hex: 0xc8323b)
        let b: NSColor = rarity == .legendary ? NSColor(hex: 0xf2c94c) : (rarity == .rare ? NSColor(hex: 0xfff3c4) : NSColor(hex: 0xfff4ea))
        a.setFill(); NSBezierPath(rect: band).fill()
        b.setFill()
        for x in stride(from: CGFloat(-10), to: bounds.width + 10, by: 12) {
            NSBezierPath.poly([P(x, band.minY), P(x + 5, band.minY), P(x + 11, band.maxY), P(x + 6, band.maxY)]).fill()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor(hex: 0xd9c3a0).setStroke()
        p.lineWidth = 1
        p.stroke()
        let d = NSBezierPath.segment(P(pad, dividerY), P(bounds.width - pad, dividerY))
        d.setLineDash([1.5, 3.5], count: 2, phase: 0)
        d.lineCapStyle = .round
        d.lineWidth = 1.2
        NSColor(hex: 0xc9b08e).setStroke()
        d.stroke()
    }
}

/// A gift from a real person, as a postcard from their city: their wish written on the left; on the right a stamp,
/// cancelled with a postmark that names their city, and their name on the address lines (handles too, for people in
/// your circle; strangers stay anonymous).
final class SenderCardView: NSView, GiftCardContent {
    var onReport: ((String) -> Void)?
    private var reportButton: NSButton?
    var onClose: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    private(set) var copyButton: NSButton!
    private let rarity: Rarity
    private let sender: Sender
    private let arrived: Date
    private let pad: CGFloat = 22
    private let ink = NSColor(hex: 0x3b2a20)
    private let muted = NSColor(hex: 0x8b7563)
    private let brown = NSColor(hex: 0x7a4a2c)
    private static let width: CGFloat = 420
    private static let split: CGFloat = 248          // the postcard's middle line
    private static let lineH: CGFloat = 26
    private var contentTop: CGFloat = 0, addressTop: CGFloat = 0, addressLines = 1

    init(note: Note, gift: Gift, sender p: Sender) {
        rarity = gift.rarity
        sender = p
        arrived = gift.arrived
        let W = SenderCardView.width, split = SenderCardView.split, lineH = SenderCardView.lineH
        let leftX = pad, leftW = split - 16 - pad
        let rightX = split + 16, rightW = W - pad - rightX
        let city = p.city?.trimmingCharacters(in: .whitespaces).nilIfEmpty

        let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 1.08
        let wishAttr = NSAttributedString(string: "“\(p.wish)”", attributes: [
            .font: QuoteCard.serif(19, italic: true), .foregroundColor: ink, .paragraphStyle: para,
        ])
        let noteColor = brown
        let noteAttr = p.note.map { NSAttributedString(string: $0, attributes: [
            .font: QuoteCard.serif(14, italic: true), .foregroundColor: noteColor, .paragraphStyle: para,
        ]) }
        func h(_ a: NSAttributedString, _ w: CGFloat) -> CGFloat {
            ceil(a.boundingRect(with: CGSize(width: w, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        }
        let wishH = h(wishAttr, leftW)
        let noteH = noteAttr.map { h($0, leftW) } ?? 0
        let leftH = wishH + (noteH > 0 ? 10 + noteH : 0)
        // Handles exist only for gifts from your circle; strangers stay anonymous.
        let handles: [(String, Selector)] = p.showsHandles
            ? [Sender.clean(p.x).map { ("𝕏 @\($0)", #selector(SenderCardView.openX)) }, Sender.clean(p.instagram).map { ("Instagram @\($0)", #selector(SenderCardView.openIG)) }].compactMap { $0 }
            : []
        let lines = city == nil ? 1 : 2
        let rightH = 70 + 16 + CGFloat(lines) * lineH + CGFloat(handles.count) * 20
        let content = max(leftH, rightH)
        let H = 18 + 14 + 16 + content + 20 + 42
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        addressLines = lines

        // who it's from (stranger, someone in your circle), and close
        let titleColor: NSColor = gift.rarity == .rare ? NSColor(hex: 0xa0700c) : NSColor(hex: 0xa8362c)
        addLabel(NSAttributedString(string: note.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold), .kern: 1.4, .foregroundColor: titleColor,
        ]), CGRect(x: pad, y: H - 18 - 14, width: W - pad * 2 - 30, height: 14))
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 18 - 15, width: 18, height: 18)
        addSubview(close)

        // the message side: their wish
        contentTop = H - 18 - 14 - 16
        var y = contentTop - wishH
        addWrapping(wishAttr, CGRect(x: leftX - 2, y: y, width: leftW + 4, height: wishH))
        if let noteAttr {
            y -= 10 + noteH
            addWrapping(noteAttr, CGRect(x: leftX - 2, y: y, width: leftW + 4, height: noteH))
        }

        // the address side: stamp and postmark (drawn), then who it's from, on ruled lines
        addressTop = contentTop - 70 - 16
        addLabel(NSAttributedString(string: "FROM", attributes: [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .bold), .kern: 1.4, .foregroundColor: muted,
        ]), CGRect(x: rightX, y: addressTop + 2, width: 60, height: 12))
        addLabel(SenderCardView.fit(p.name, rightW, 18, 11, ink) { QuoteCard.serif($0, weight: .semibold) },
                 CGRect(x: rightX, y: addressTop - lineH + 3, width: rightW, height: 22))
        if let city {
            addLabel(SenderCardView.fit(city, rightW, 15, 10, brown) { QuoteCard.serif($0, italic: true) },
                     CGRect(x: rightX, y: addressTop - 2 * lineH + 4, width: rightW, height: 20))
        }
        var hy = addressTop - CGFloat(lines) * lineH - 20
        for (title, action) in handles {
            let b = cardLink(title, target: self, action: action, color: brown)
            b.frame.origin = P(rightX - 4, hy)
            b.toolTip = p.demo ? "A made-up person, for sample pictures" : "Say hi"
            if p.demo { b.isEnabled = false; b.alphaValue = 0.5 }
            addSubview(b)
            hy -= 20
        }

        // keep it, share it
        copyButton = cardLink("Copy card", target: self, action: #selector(copyTapped), color: brown)
        copyButton.frame.origin = P(pad - 4, 10)
        addSubview(copyButton)
        let save = cardLink("Save image", target: self, action: #selector(saveTapped), color: brown)
        save.frame.origin = P(copyButton.frame.maxX + 8, 10)
        addSubview(save)
        if p.id != nil, p.circle == nil {
            let r = cardLink("Report", target: self, action: #selector(reportTapped), color: muted)
            r.frame.origin = P(save.frame.maxX + 8, 10)
            r.toolTip = "Take this wish away from everybody until a person has looked at it"
            addSubview(r)
            reportButton = r
        }
        let tag = p.demo ? "Sample postcard" : "Gift #\(max(1, Store.shared.openedCount))"
        let toTheRight = NSMutableParagraphStyle(); toTheRight.alignment = .right
        let stat = NSTextField(labelWithAttributedString: NSAttributedString(string: tag, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: muted.a(0.85), .paragraphStyle: toTheRight,
        ]))
        stat.frame = CGRect(x: W - pad - 140, y: 11, width: 140, height: 15)
        addSubview(stat)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// One line that always fits: a long name or place is written smaller, and only then cut with "…".
    private static func fit(_ text: String, _ width: CGFloat, _ size: CGFloat, _ least: CGFloat, _ color: NSColor, font: (CGFloat) -> NSFont) -> NSAttributedString {
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        var s = size
        while s > least && ceil((text as NSString).size(withAttributes: [.font: font(s)]).width) + 6 > width { s -= 0.5 }
        return NSAttributedString(string: text, attributes: [.font: font(s), .foregroundColor: color, .paragraphStyle: para])
    }

    private func addLabel(_ a: NSAttributedString, _ r: CGRect) {
        let l = NSTextField(labelWithAttributedString: a)
        l.frame = r
        l.lineBreakMode = .byTruncatingTail
        l.maximumNumberOfLines = 1
        addSubview(l)
    }

    private func addWrapping(_ a: NSAttributedString, _ r: CGRect) {
        let l = NSTextField(wrappingLabelWithString: "")
        l.attributedStringValue = a
        l.isSelectable = false
        l.frame = r
        addSubview(l)
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func copyTapped() { onCopy?() }
    @objc private func saveTapped() { onSave?() }
    /// Asks once, on the button itself.
    @objc private func reportTapped() {
        guard let id = sender.id, let b = reportButton else { return }
        if b.tag == 1 { return onReport?(id) ?? () }
        b.tag = 1
        b.attributedTitle = NSAttributedString(string: "Yes, report it", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor(hex: 0xa8362c), .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        b.sizeToFit()
    }
    @objc private func openX() { if !sender.demo, let u = sender.xURL { NSWorkspace.shared.open(u) } }
    @objc private func openIG() { if !sender.demo, let u = sender.instagramURL { NSWorkspace.shared.open(u) } }

    override func draw(_ dirtyRect: NSRect) {
        let W = bounds.width, split = SenderCardView.split, rightX = split + 16
        Letter.paper(bounds, pad: pad, dividerY: 42, rarity: rarity)
        // the postcard's middle line
        NSColor(hex: 0xd9c3a0).setFill()
        NSBezierPath(rect: CGRect(x: split, y: 42 + 18, width: 1, height: contentTop - 42 - 18 + 4)).fill()
        // address lines
        Letter.rules(top: addressTop, x: rightX, width: W - pad - rightX, lines: addressLines)
        // the stamp, top right, and a postmark from their city cancelling it
        let st = NoteArt.stamp()
        let sr = CGRect(x: W - pad - 39, y: contentTop - 44, width: 39, height: 42)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: sr.midX, y: sr.midY); ctx.rotate(by: 0.07); ctx.translateBy(x: -sr.midX, y: -sr.midY)
            ctx.setShadow(offset: CGSize(width: 1.5, height: -1.5), blur: 0, color: NSColor(hex: 0x3b2a20).withAlphaComponent(0.18).cgColor)
            ctx.draw(st, in: sr)
            ctx.restoreGState()
        }
        let place = sender.city.map { String($0.uppercased().prefix(16)) }?.nilIfEmpty
        var ring = place.map { "\($0) ✶ SLEIGH POST ✶ " } ?? "SLEIGH POST ✶ HEARTH ✶ "
        if ring.count < 30 { ring += "HEARTH ✶ " }
        Letter.postmark(center: P(sr.minX - 22, sr.midY - 10), radius: 31, day: Letter.day(arrived), hour: Letter.hour(arrived), angle: -0.24, words: ring)
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

/// Round avatar with the person's initial in a colour picked from their name.
final class AvatarView: NSView {
    private let name: String
    init(name: String, frame: CGRect) { self.name = name; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let palette: [UInt32] = [0xE8384A, 0x34A35A, 0x4A8CFF, 0xB06CFF, 0xF39A3A, 0x2CB8B0, 0xE0559A]
        let h = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let c = NSColor(hex: palette[h % palette.count])
        let r = bounds.insetBy(dx: 1, dy: 1)
        gradient(c.mix(.black, 0.12), c.mix(.white, 0.12)).draw(in: NSBezierPath(ovalIn: r), angle: 90)
        NSColor.white.a(0.9).setStroke()
        let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)); ring.lineWidth = 2; ring.stroke()
        let initial = String(name.prefix(1)).uppercased()
        let a = NSAttributedString(string: initial, attributes: [.font: QuoteCard.serif(20, weight: .bold), .foregroundColor: NSColor.white])
        let s = a.size()
        a.draw(at: P(bounds.midX - s.width / 2, bounds.midY - s.height / 2))
    }
}
