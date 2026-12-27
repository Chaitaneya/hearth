import AppKit

/// `HEARTH_API=http://localhost:8790 Hearth --firetest <sessions.json>`: the Mac side of the Big Fire, end to end, against
/// the local stack (web/test/run-local.sh writes the file: made-up people, signed in to a throwaway database).
@MainActor
enum FireTest {
    static func run(sessions path: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard SecretSanta.base.host != "santa.hearth-christmas.workers.dev" else { print("set HEARTH_API to a test server"); exit(2) }
        guard let d = FileManager.default.contents(atPath: path), let all = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] else {
            print("no sessions at \(path)"); exit(2)
        }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓" : "  ✗", what); if !ok { failures += 1 } }
        func wait(_ cond: () -> Bool, _ secs: Double = 10) { let end = Date().addingTimeInterval(secs); while !cond() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        /// The website's calls, as one of the made-up people.
        func web(_ who: String, _ method: String, _ body: [String: Any]? = nil) -> [String: Any] {
            var r = URLRequest(url: SecretSanta.base.appendingPathComponent(method == "ME" ? "api/me" : "api/fire"))
            r.httpMethod = method == "ME" ? "GET" : method
            r.setValue("Bearer \(all[who]?["access_token"] as? String ?? "")", forHTTPHeaderField: "authorization")
            if let body { r.setValue("application/json", forHTTPHeaderField: "content-type"); r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
            final class Box: @unchecked Sendable { var data: Data?; var done = false }
            let box = Box()
            URLSession.shared.dataTask(with: r) { data, _, _ in DispatchQueue.main.async { box.data = data; box.done = true } }.resume()
            wait { box.done }
            return box.data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        func leave(_ who: String, _ wish: String) {
            _ = web(who, "ME")
            let r = web(who, "POST", ["name": who, "country": "IN", "city": "Pune", "wish": wish, "note": "Stay warm.", "born": 1999, "consent": true])
            if (r["wish"] as? [String: Any])?["status"] as? String != "ok" { print("  ! couldn't leave a wish as \(who): \(r)") }
        }
        let fire = BigFire.shared, store = Store.shared
        func look() { let before = fire.lastLookAt; fire.look(force: true); wait { fire.lastLookAt != before } }
        func gift(_ s: Sender?) -> Gift { Gift(seed: 5, rarity: .common, arrived: Date(), slot: 4, sleptSeconds: 0, sender: s) }
        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("fire") || k == "strangers" || k == "gifts" { UserDefaults.standard.removeObject(forKey: k) }

        for who in ["Olivia", "Riya", "Arjun"] { _ = web(who, "DELETE") }
        check(fire.isOn, "strangers' wishes are on to begin with")
        check(fire.next() == nil, "nothing waiting: Santa writes his own note")
        leave("Olivia", "a garden that blooms again"); leave("Riya", "one long weekend with friends"); leave("Arjun", "to see real snow")
        look()
        check(fire.waiting.count == 2, "fetches two wishes, and no more today (\(fire.waiting.count))")
        look()
        check(fire.waiting.count == 2, "asking again the same day brings nothing new")

        // the sleigh takes one; it opens as a stranger's wish
        guard let first = fire.next() else { check(false, "the sleigh takes a wish"); exit(1) }
        check(first.id != nil && first.city == "Pune" && first.note == "Stay warm." && !first.demo && first.circle == nil, "a first name, a place, a wish and a note")
        check(!first.showsHandles && first.bestHandle == nil, "no handles")
        let g1 = gift(first)
        store.gifts = [g1]
        check(fire.asItIsNow(g1).sender == first && Quotes.note(for: g1).title == "A GIFT FROM A STRANGER", "opens as a gift from a stranger")

        // its writer deletes it while it's still wrapped
        _ = web(first.name, "DELETE")
        look()
        check(store.gifts.first?.sender == nil && fire.asItIsNow(g1).sender == nil, "deleted while still wrapped: Santa's note takes its place")
        check(Quotes.note(for: fire.asItIsNow(g1)).title == "A GIFT FROM SANTA", "and the gift still opens")

        // report the other one
        guard let second = fire.next(), let id = second.id else { check(false, "a second wish"); exit(1) }
        fire.report(id)
        check(fire.asItIsNow(gift(second)).sender == nil, "reported: gone from this Mac at once")
        wait { store.fireReports.isEmpty }
        check(store.fireReports.isEmpty, "and the server has heard")
        check((web(second.name, "GET")["held"] as? Bool) == true, "nobody gets it until a person has looked")

        // before the sleigh: never keeps you waiting, even with no server
        var flew = false
        fire.beforeSleigh { flew = true }
        check(flew, "looked a moment ago: the sleigh leaves at once")

        // the switch, and the made-up people of 1.7
        let old = gift(SamplePeople.all[0]), friend = gift(Sender(name: "Riya", city: nil, wish: "hi", circle: "Team"))
        check(fire.asItIsNow(old).sender == nil, "a made-up person's gift from 1.7 opens as Santa's note")
        check(fire.asItIsNow(friend).sender != nil, "a gift from your circle is left alone")
        let stranger = gift(Sender(id: "x", name: "Tom", city: "Ireland", wish: "a good book"))
        store.gifts = [stranger, friend]
        fire.turn(on: false)
        check(fire.waiting.isEmpty && fire.next() == nil && store.gifts.map { $0.sender == nil } == [true, false], "switched off: strangers' wishes go, nothing else")
        let before = fire.lastLookAt
        fire.look(force: true); RunLoop.main.run(until: Date().addingTimeInterval(1))
        check(fire.lastLookAt == before, "and the Mac stops asking")
        fire.turn(on: true); wait { fire.lastLookAt != before }
        check(fire.lastLookAt != before, "switched on: it asks again")

        // the card
        let v = SenderCardView(note: Quotes.note(for: stranger), gift: stranger, sender: stranger.sender!)
        var reported: String?
        v.onReport = { reported = $0 }
        let b = v.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Report" }
        b?.performClick(nil)
        check(b != nil && reported == nil && b?.title == "Yes, report it", "Report asks once first")
        b?.performClick(nil)
        check(reported == "x", "then reports")
        let plain = SenderCardView(note: Quotes.note(for: friend), gift: friend, sender: friend.sender!)
        check(!plain.subviews.contains { ($0 as? NSButton)?.title == "Report" }, "no Report on a gift from your circle")

        // the whole trip, on screen: the app itself, a sleigh, and the gift it drops (a new Mac, so there's a wish to bring)
        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("fire") || k == "gifts" { UserDefaults.standard.removeObject(forKey: k) }
        store.welcomed = true
        for who in ["Dani", "Esha", "Farid"] { leave(who, "a wish from \(who)") }
        let app = AppDelegate()
        NSApp.delegate = app
        NSApp.setActivationPolicy(.accessory)
        app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        fire.look(force: true); wait { fire.waiting.count == 2 }
        let expected = fire.waiting.first
        for _ in 0..<4 where !store.gifts.contains(where: { $0.sender != nil }) {       // (now and then Santa sends his own letter instead)
            let had = store.gifts.count
            app.santaVisit(slept: 3600)
            wait({ store.gifts.count > had }, 9)
        }
        let landed = store.gifts.first { $0.sender != nil }
        check(landed?.sender?.id == expected?.id && expected != nil, "the sleigh drops the waiting wish under the tree")
        check(fire.waiting.count == 1, "and the other one still waits")
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        check(landed.map { app.openForTest($0.id) } == true, "the gift is there to open")
        wait({ QuoteCard.current != nil }, 3)
        let card = QuoteCard.current?.panel.contentView as? SenderCardView
        let words = (card?.subviews ?? []).compactMap { ($0 as? NSTextField)?.stringValue }
        check(words.contains("“\(expected?.wish ?? "?")”") && words.contains(expected?.name ?? "?") && words.contains("Pune"), "and the card shows the stranger's wish, name and city")
        card?.onReport?(expected?.id ?? "")
        wait({ store.fireReports.isEmpty && QuoteCard.current == nil }, 5)
        check(QuoteCard.current == nil && store.fireReports.isEmpty && store.fireGone == [expected?.id ?? ""], "Report closes the card and tells the server")
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))

        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("fire") || k == "strangers" || k == "gifts" { UserDefaults.standard.removeObject(forKey: k) }
        print(failures == 0 ? "all fire checks passed" : "\(failures) fire check(s) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
