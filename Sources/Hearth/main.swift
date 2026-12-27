import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--previews"), i + 1 < args.count {
        Previews.render(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
    if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
        Previews.iconset(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
    if let i = args.firstIndex(of: "--snowtest"), i + 1 < args.count {
        SnowTest.run(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
    if let i = args.firstIndex(of: "--santatest"), i + 1 < args.count {
        // HEARTH_API=http://localhost:8790 Hearth --santatest <code>: connect, sync, open, disconnect against a test server
        SantaTest.run(code: args[i + 1])
        exit(0)
    }
    if let i = args.firstIndex(of: "--firetest"), i + 1 < args.count {
        FireTest.run(sessions: args[i + 1])
        exit(0)
    }
    if args.contains("--cardtest") {
        // Hearth --cardtest: the Secret Santa cards on their own (writing a note, every card builds)
        MainActor.assumeIsolated { CardTest.run() }
        exit(0)
    }
    if args.contains("--keytest") {
        // HEARTH_API=http://localhost:9 Hearth --keytest: where the Secret Santa key lives (no Keychain dialogs)
        KeyTest.run()
        exit(0)
    }
    if let i = args.firstIndex(of: "--missioncard"), i + 1 < args.count {
        // sample mission and reveal cards, rendered to PNG (fictional people)
        let c = SantaCircle(id: "x", name: "Design team", status: "drawn", gifts: 2, exchange_at: "2026-12-18T12:30:00Z", draw_at: "2026-12-15T12:30:00Z",
                            drawn_at: nil, timezone: "Asia/Kolkata", budget_amount: 1000, budget_currency: "INR", is_organizer: false, has_wish: true)
        let full = SantaMission(loop: 1, opened: false, giftee: SantaGiftee(name: "Riya", wish: "a plant I can’t kill, and good coffee for the mornings",
            wish_waiting: false, likes: ["plants", "coffee"], dislikes: ["candles"], wishlist_url: "https://amazon.in/hz/wishlist/ls/ABC", linkedin: "riya-s", x: nil, instagram: "riya.s"))
        let empty = SantaMission(loop: 2, opened: false, giftee: SantaGiftee(name: "Arjun", wish: nil, wish_waiting: false, likes: [], dislikes: [],
            wishlist_url: nil, linkedin: nil, x: nil, instagram: nil))
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func png(_ v: NSView, _ name: String) {
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }
        for (name, m) in [("mission-full", full), ("mission-empty", empty)] { png(MissionCardView(circle: c, mission: m, total: 2), name) }
        // the reveal: one name; two names and a mystery; all a mystery by your own choice
        var r = c; r.revealed_at = "2026-12-18T12:30:00Z"
        let shown = SantaCircleMissions(circle: r, missions: [full], santas: [SantaReveal(loop: 1, name: "Olivia")], chose_mystery: false)
        let mixed = SantaCircleMissions(circle: r, missions: [full], santas: [SantaReveal(loop: 1, name: "Olivia"), SantaReveal(loop: 2, name: "Arjun"),
                                                                             SantaReveal(loop: 3, hidden: true)], chose_mystery: false)
        let quiet = SantaCircleMissions(circle: r, missions: [full], santas: [SantaReveal(loop: 1, hidden: true)], chose_mystery: true)
        for (name, cm) in [("reveal-one", shown), ("reveal-mixed", mixed), ("reveal-mystery", quiet)] { png(RevealCardView(reveal: cm), name) }
        // notes: one from your Santa (postmarked), and the letter you write
        var d = c; d = SantaCircle(id: "x", name: "Design team", status: "drawn", gifts: 1, exchange_at: "2026-12-18T12:30:00Z", draw_at: "2026-12-15T12:30:00Z",
                                   drawn_at: nil, timezone: "Asia/Kolkata", budget_amount: 1000, budget_currency: "INR", is_organizer: false, has_wish: true)
        let note = SantaNote(id: "n1", loop: 1, body: "Your plants have been looking a little thirsty lately. Just saying. Hope Monday is gentle with you ☕",
                             at: "2026-12-09T01:30:00Z")
        let box = SantaCircleMissions(circle: d, missions: [full], notes: [note], muted_loops: [])
        png(NoteCardView(box, note), "note-card")
        png(WriteCardView(circle: d, mission: SantaMission(loop: 1, opened: true, giftee: full.giftee)), "write-empty")
        png(WriteCardView(circle: d, mission: SantaMission(loop: 1, opened: true, giftee: full.giftee,
                                                           note_today: SantaNoteToday(body: "Rumour has it you've been eyeing a new board game. The elves are taking notes.", deliver_at: "2026-12-09T01:30:00Z"))), "write-sent")
        for (name, img) in [("envelope", NoteArt.full()), ("envelope-body", NoteArt.body()), ("envelope-flap", NoteArt.flap())] {
            try? NSBitmapImageRep(cgImage: Pix.upscale(img, 8)).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }
        // toasts: words only, and with a pixel icon
        png(ToastView(text: "The cat is getting grumpy. Let her rest for a bit.", icon: nil), "toast")
        png(ToastView(text: "New for your snowman: Red scarf", icon: Pix.upscale(GiftArt.full(GiftArt.missionLook), 2)), "toast-icon")
        let gift = Pix.upscale(GiftArt.full(GiftArt.revealLook), 8)
        try? NSBitmapImageRep(cgImage: gift).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("reveal-gift.png"))
        exit(0)
    }
    if let i = args.firstIndex(of: "--sprites"), i + 1 < args.count {
        Sprites.export(to: URL(fileURLWithPath: args[i + 1]))
        exit(0)
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
