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
    if let i = args.firstIndex(of: "--missioncard"), i + 1 < args.count {
        // a sample mission card, rendered to PNG (fictional people)
        let c = SantaCircle(id: "x", name: "Design team", status: "drawn", gifts: 2, exchange_at: "2026-12-18T12:30:00Z", draw_at: "2026-12-15T12:30:00Z",
                            drawn_at: nil, timezone: "Asia/Kolkata", budget_amount: 1000, budget_currency: "INR", is_organizer: false, has_wish: true)
        let full = SantaMission(loop: 1, opened: false, giftee: SantaGiftee(name: "Riya", wish: "a plant I can’t kill, and good coffee for the mornings",
            wish_waiting: false, likes: ["plants", "coffee"], dislikes: ["candles"], wishlist_url: "https://amazon.in/hz/wishlist/ls/ABC", linkedin: "riya-s", x: nil, instagram: "riya.s"))
        let empty = SantaMission(loop: 2, opened: false, giftee: SantaGiftee(name: "Arjun", wish: nil, wish_waiting: false, likes: [], dislikes: [],
            wishlist_url: nil, linkedin: nil, x: nil, instagram: nil))
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, m) in [("mission-full", full), ("mission-empty", empty)] {
            let v = MissionCardView(circle: c, mission: m, total: 2)
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }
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
