import AppKit

/// `HEARTH_API=http://localhost:8790 Hearth --santatest <code>`: the Mac side of Connect my Mac, end to end, against a
/// test server (its own Keychain entry, never the real one).
@MainActor
enum SantaTest {
    static func run(code: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard SecretSanta.base.host != "santa.hearth-christmas.workers.dev" else { print("set HEARTH_API to a test server"); exit(2) }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓" : "  ✗", what); if !ok { failures += 1 } }
        func wait(_ cond: () -> Bool, _ secs: Double = 10) { let end = Date().addingTimeInterval(secs); while !cond() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) } }
        let santa = SecretSanta.shared
        DeviceKey.delete()
        Store.shared.deliveredMissions = []
        var arrived: [(SantaCircle, SantaMission)] = [], reveals: [SantaCircleMissions] = [], notes: [(SantaCircleMissions, SantaNote)] = []
        santa.onNewGifts = { arrived = $0; reveals = $1; notes = $2 }

        let plain = code.uppercased().filter { $0.isLetter || $0.isNumber }
        check(SecretSanta.code(from: URL(string: "hearth://connect?code=\(plain)")!) == plain, "reads the code from a hearth:// link")
        check(SecretSanta.code(from: URL(string: "hearth://connect?code=short")!) == nil, "ignores a broken link")
        var name: String?? = nil, failed: String? = nil
        Task { @MainActor in
            do { name = .some(try await santa.connect(code: "abcd-efgh")) } catch let e as SantaError { failed = e.message } catch {}
        }
        wait { failed != nil || name != nil }
        check(failed != nil && !santa.isConnected, "a wrong code is refused with a clear message")
        failed = nil; name = nil
        Task { @MainActor in
            do { name = .some(try await santa.connect(code: code)) } catch let e as SantaError { failed = e.message } catch {}
        }
        wait { failed != nil || name != nil }
        check(santa.isConnected && failed == nil, "connects with the website's code (\(failed ?? "ok"))")
        wait { !arrived.isEmpty }
        check(!arrived.isEmpty && santa.last?.circles.isEmpty == false, "syncs circles and brings the missions (\(arrived.map { $0.1.giftee.name }))")
        check(arrived.allSatisfy { $0.0.status == "drawn" }, "missions only for circles whose exchange is still ahead")
        // the reveal (if this person is in a revealed circle with a name to show)
        let revealed = santa.last?.missions.filter { $0.isRevealed } ?? []
        if revealed.contains(where: { !$0.santaNames.isEmpty }) {
            check(!reveals.isEmpty && reveals.allSatisfy { !$0.santaNames.isEmpty }, "brings a gold gift for each reveal with a name (\(reveals.map { $0.santaNames }))")
            check(reveals.allSatisfy { santa.last?.reveal(circle: $0.circle.id) != nil }, "finds a reveal by circle")
            Store.shared.deliveredMissions = reveals.map { SecretSanta.revealKey($0) }
            reveals = []
            santa.sync(force: true)
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            check(reveals.isEmpty, "a delivered reveal isn't brought twice")
        }
        if revealed.contains(where: { $0.santaNames.isEmpty }) {
            check(!reveals.contains { $0.santaNames.isEmpty }, "an all-mystery reveal brings no gift")
        }
        // notes your Santa sent: each comes as an envelope (at most three per sync)
        let received = santa.last?.missions.flatMap { $0.notes ?? [] } ?? []
        if !received.isEmpty {
            check(!notes.isEmpty && notes.count <= 3 && notes.allSatisfy { santa.last?.note(id: $0.1.id) != nil }, "brings an envelope for each new note (\(notes.count))")
            check(notes.allSatisfy { !$0.1.body.isEmpty } && !(santa.last.map { String(describing: $0) } ?? "").contains("santa_id"), "notes never say who wrote them")
            Store.shared.deliveredMissions += notes.map { SecretSanta.noteKey($0.1) }
            notes = []
            santa.sync(force: true)
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            check(notes.isEmpty, "a delivered note isn't brought twice")
        }
        // writing to your giftee, and "I have their gift"
        if let (c, m) = arrived.first {
            var sentNote: SantaNoteToday?, noteError: String?
            Task { @MainActor in
                do { sentNote = try await santa.sendNote(circle: c.id, loop: m.loop, body: "  Written on the Mac test  ") } catch let e as SantaError { noteError = e.message } catch {}
            }
            wait { sentNote != nil || noteError != nil }
            check(sentNote?.body == "Written on the Mac test", "writes today's note to the giftee (\(noteError ?? "ok"))")
            var linkError: String?
            Task { @MainActor in
                do { _ = try await santa.sendNote(circle: c.id, loop: m.loop, body: "see www.example.com/x") } catch let e as SantaError { linkError = e.message } catch {}
            }
            wait { linkError != nil }
            check(linkError?.contains("links") == true, "a note with a link is refused with a clear message")
            santa.setGiftReady(circle: c.id, loop: m.loop, ready: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            santa.sync(force: true)
            wait({ santa.lastSyncAt.map { Date().timeIntervalSince($0) < 2 } == true && santa.last?.mission(circle: c.id, loop: m.loop)?.1.gift_ready == true }, 6)
            let after = santa.last?.mission(circle: c.id, loop: m.loop)?.1
            check(after?.gift_ready == true && after?.note_today?.body == "Written on the Mac test", "the server keeps the ticked gift and today's note")
            santa.setGiftReady(circle: c.id, loop: m.loop, ready: false)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        if let (c, m) = arrived.first {
            check(santa.last?.mission(circle: c.id, loop: m.loop) != nil, "finds a mission by circle and loop")
            santa.markOpened(circle: c.id, loop: m.loop)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            santa.sync(force: true)
            wait({ santa.last?.mission(circle: c.id, loop: m.loop)?.1.opened == true && santa.lastSyncAt.map { Date().timeIntervalSince($0) < 3 } == true }, 6)
            check(santa.last?.mission(circle: c.id, loop: m.loop)?.1.opened == true, "opening it on the Mac counts as opened on the server")
            Store.shared.deliveredMissions = arrived.map { SecretSanta.key($0.0, $0.1) }
            arrived = []
            santa.sync(force: true)
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            check(arrived.isEmpty, "a delivered mission isn't brought twice")
        }
        santa.disconnect()
        wait { !santa.isConnected }
        check(!santa.isConnected && santa.last == nil, "disconnects and forgets everything synced")
        Store.shared.deliveredMissions = []
        print(failures == 0 ? "all santa checks passed" : "\(failures) santa check(s) FAILED")
    }
}

/// `HEARTH_API=http://localhost:9 Hearth --keytest`: where the device key lives, and moving one out of the Keychain.
/// Uses the test server's own key name, never the real one. Never shows a Keychain dialog.
@MainActor
enum KeyTest {
    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard SecretSanta.base.host != "santa.hearth-christmas.workers.dev" else { print("set HEARTH_API to a test server"); exit(2) }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓" : "  ✗", what); if !ok { failures += 1 } }
        /// What the move reported (it answers from another thread).
        final class Seen: @unchecked Sendable {
            private let lock = NSLock()
            private var r: DeviceKey.Move?, a = false
            func done(_ m: DeviceKey.Move) { lock.withLock { r = m } }
            func ask() { lock.withLock { a = true } }
            var result: DeviceKey.Move? { lock.withLock { r } }
            var asked: Bool { lock.withLock { a } }
        }
        func move() -> (DeviceKey.Move, Bool) {
            let seen = Seen()
            DeviceKey.moveOutOfKeychain(asking: { seen.ask() }, done: { seen.done($0) })
            let end = Date().addingTimeInterval(8)
            while seen.result == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return (seen.result ?? .declined, seen.asked)
        }
        func perms(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1 }
        func cli(_ args: [String]) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/security"); p.arguments = args
                                     p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
        let account = DeviceKey.file.lastPathComponent

        DeviceKey.delete()
        DeviceKey.forgetAskedForTest()
        check(DeviceKey.load() == nil, "starts with no key")
        DeviceKey.save("key-one")
        check(DeviceKey.load() == "key-one", "saves and reads the key from its file")
        check(perms(DeviceKey.file.path) == 0o600 && perms(DeviceKey.file.deletingLastPathComponent().path) & 0o077 == 0,
              "only you can read it (file \(String(perms(DeviceKey.file.path), radix: 8)))")
        DeviceKey.save("key-two")
        check(DeviceKey.load() == "key-two", "saving again replaces it")

        // a key Hearth 1.1–1.2 left in the Keychain, readable by this build: moved without any dialog
        DeviceKey.delete()
        DeviceKey.saveLegacyForTest("old-key")
        let (r1, asked1) = move()
        check(r1 == .moved && !asked1 && DeviceKey.load() == "old-key", "an old Keychain key moves to the file, no dialog")
        check(DeviceKey.legacyStatusForTest() == errSecItemNotFound, "and leaves the Keychain")
        let (r2, asked2) = move()
        check(r2 == .nothing && !asked2, "nothing more to do next launch")

        // a key saved by another build (here: the security tool), which macOS would ask about
        DeviceKey.delete()
        cli(["add-generic-password", "-s", "app.hearth.cozy", "-a", account, "-w", "other-build-key"])
        let quiet = DeviceKey.legacyStatusForTest()
        check(quiet != errSecSuccess && quiet != errSecItemNotFound, "a key from another build is noticed without a dialog (status \(quiet))")
        DeviceKey.setAnsweredForTest()
        let (r3, asked3) = move()
        check(r3 == .nothing && !asked3 && DeviceKey.load() == nil, "once answered (Deny), never asked again")
        DeviceKey.forgetAskedForTest()
        // the decisions, on their own (the dialog itself can't be clicked in a test)
        check(DeviceKey.shouldAsk(quiet: quiet, answered: false), "a key macOS won't hand over: ask (once)")
        check(!DeviceKey.shouldAsk(quiet: quiet, answered: true), "…but not after a Deny")
        check(!DeviceKey.shouldAsk(quiet: errSecSuccess, answered: false) && !DeviceKey.shouldAsk(quiet: errSecItemNotFound, answered: false),
              "readable or no key at all: no dialog")
        UserDefaults.standard.set(true, forKey: "secretSantaKeychainAsked")
        check(DeviceKey.shouldAsk(quiet: quiet, answered: UserDefaults.standard.bool(forKey: "secretSantaKeychainAnswered")),
              "1.3's early 'asked' note no longer stops it (a dialog that closed unanswered comes back)")
        UserDefaults.standard.removeObject(forKey: "secretSantaKeychainAsked")
        check(DeviceKey.isAnswer(errSecAuthFailed) && DeviceKey.isAnswer(errSecUserCanceled), "Deny counts as an answer")
        check(!DeviceKey.isAnswer(errSecInteractionNotAllowed), "no dialog shown (locked screen) doesn't count")
        cli(["delete-generic-password", "-s", "app.hearth.cozy", "-a", account])

        DeviceKey.save("key-three")
        DeviceKey.delete()
        check(DeviceKey.load() == nil && !FileManager.default.fileExists(atPath: DeviceKey.file.path), "disconnecting removes the file")
        DeviceKey.forgetAskedForTest()
        print(failures == 0 ? "all key checks passed" : "\(failures) key check(s) FAILED")
    }
}

/// `Hearth --cardtest`: the Secret Santa cards on their own (no server): writing a note, and every card builds.
@MainActor
enum CardTest {
    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓" : "  ✗", what); if !ok { failures += 1 } }
        let c = SantaCircle(id: "x", name: "Design team", status: "drawn", gifts: 1, exchange_at: "2030-12-18T12:30:00Z", draw_at: "2030-12-15T12:30:00Z",
                            drawn_at: nil, timezone: "Asia/Kolkata", budget_amount: 1000, budget_currency: "INR", is_organizer: false, has_wish: true)
        let g = SantaGiftee(name: "Riya", wish: nil, wish_waiting: false, likes: [], dislikes: [], wishlist_url: nil, linkedin: nil, x: nil, instagram: nil)
        func writer(_ start: String? = nil) -> (WriteCardView, NSTextView) {
            let m = SantaMission(loop: 1, opened: true, giftee: g, note_today: start.map { SantaNoteToday(body: $0, deliver_at: "2030-12-16T01:30:00Z") })
            let v = WriteCardView(circle: c, mission: m)
            return (v, v.subviews.compactMap { $0 as? NSTextView }.first!)
        }
        func left(_ v: NSView) -> String? { v.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first { $0.hasSuffix(" left") } }

        var (v, t) = writer()
        t.insertText("Hope your week\nis cozy\n☕", replacementRange: NSRange(location: 0, length: 0))
        check(t.string == "Hope your week is cozy ☕", "pasted line breaks become spaces, and nothing is sent (\(t.string))")
        check(left(v) == "\(150 - t.string.unicodeScalars.count) left", "the counter counts what the server counts (\(left(v) ?? "-"))")
        (v, t) = writer()
        t.insertText(String(repeating: "x", count: 200), replacementRange: NSRange(location: 0, length: 0))
        check(t.string.count == 150, "a long paste is cut to 150 (\(t.string.count))")
        t.insertText("y", replacementRange: NSRange(location: 150, length: 0))
        check(t.string.count == 150 && left(v) == "0 left", "typing more when full does nothing")
        (v, t) = writer(String(repeating: "x", count: 148))
        t.insertText("👨‍👩‍👧", replacementRange: NSRange(location: 148, length: 0))
        check(t.string.unicodeScalars.count <= 150, "an emoji that wouldn't fit isn't squeezed in (\(t.string.unicodeScalars.count))")
        (v, t) = writer("Already sent today")
        check(t.string == "Already sent today", "today's note opens ready to change")

        // every card builds, with sensible sizes
        let note = SantaNote(id: "n", loop: 2, body: String(repeating: "A long note that wraps. ", count: 6), at: "2030-12-16T01:30:00Z")
        // when Hearth looks again: a minute after the server's 5-minute job runs a draw, a reveal or the 7 AM notes
        func circle(_ status: String, draw: String, exchange: String) -> SantaCircle {
            SantaCircle(id: status, name: status, status: status, gifts: 1, exchange_at: exchange, draw_at: draw, drawn_at: nil,
                        timezone: "Asia/Kolkata", budget_amount: nil, budget_currency: nil, is_organizer: false, has_wish: true)
        }
        func look(_ cs: [SantaCircle], at now: String) -> String {
            guard let n = SantaFormat.date(now), let d = SecretSanta.nextLook(SantaSync(name: nil, circles: cs, missions: []), now: n) else { return "none" }
            let f = ISO8601DateFormatter(); return f.string(from: d)
        }
        let draw = "2030-12-15T12:30:00Z", exch = "2030-12-18T12:30:00Z"
        check(look([circle("open", draw: draw, exchange: exch)], at: "2030-12-15T11:00:00Z") == "2030-12-15T12:31:00Z", "a draw at 6 PM is looked for at 6:01")
        check(look([circle("open", draw: "2030-12-15T12:32:00Z", exchange: exch)], at: "2030-12-15T11:00:00Z") == "2030-12-15T12:36:00Z", "a draw between the job's runs waits for the next run")
        check(look([circle("open", draw: draw, exchange: exch)], at: "2030-12-15T12:33:00Z") == "2030-12-15T12:36:00Z", "a draw that hasn't happened yet is looked for again at the next run")
        check(look([circle("open", draw: draw, exchange: exch)], at: "2030-12-15T13:10:00Z") == "none", "after half an hour it stops looking (a circle too small to draw)")
        check(look([circle("drawn", draw: draw, exchange: exch)], at: "2030-12-16T00:00:00Z") == "2030-12-16T01:31:00Z", "a drawn circle looks for notes at 7:01 AM in its time zone")
        check(look([circle("drawn", draw: draw, exchange: "2030-12-16T01:00:00Z")], at: "2030-12-16T00:00:00Z") == "2030-12-16T01:01:00Z", "and for the reveal, if that comes first")
        check(look([circle("revealed", draw: draw, exchange: exch)], at: "2030-12-16T00:00:00Z") == "none", "a revealed circle needs nothing more")

        // a latecomer changes your person before you've opened your red gift: that gift takes the new person, no second one
        func person(_ name: String, loop: Int = 1) -> SantaMission {
            SantaMission(loop: loop, opened: false, giftee: SantaGiftee(name: name, wish: nil, wish_waiting: false, likes: [], dislikes: [],
                                                                       wishlist_url: nil, linkedin: nil, x: nil, instagram: nil))
        }
        func red(_ m: SantaMission, slot: Int) -> Gift {
            Gift(seed: 1, rarity: .legendary, arrived: Date(), slot: slot, sleptSeconds: 0, sender: nil,
                 mission: MissionRef(circle: c.id, loop: m.loop, key: SecretSanta.key(c, m)))
        }
        let riya = red(person("Riya"), slot: 4)
        let envelope = Gift(seed: 2, rarity: .rare, arrived: Date(), slot: 5, sleptSeconds: 0, sender: nil,
                            mission: MissionRef(circle: c.id, loop: 1, key: "note|n1"))
        var s = SecretSanta.retarget([riya, envelope], for: [(c, person("Dani"))])
        check(s.rest.isEmpty && s.moved == [SecretSanta.key(c, person("Dani"))], "an unopened gift whose person changed brings no second gift")
        check(s.gifts[0].id == riya.id && s.gifts[0].mission?.key == SecretSanta.key(c, person("Dani")), "the gift under the tree now belongs to the new person")
        check(s.gifts[1] == envelope, "an envelope from the same loop is left alone")
        s = SecretSanta.retarget([envelope], for: [(c, person("Dani"))])
        check(s.moved.isEmpty && s.rest.count == 1, "an opened gift (gone from the tree) means the new person comes as a new gift")
        s = SecretSanta.retarget([riya], for: [(c, person("Arjun", loop: 2))])
        check(s.moved.isEmpty && s.rest.count == 1 && s.gifts == [riya], "two gifts each: the second loop's gift doesn't take the first one's place")
        let other = SantaCircle(id: "y", name: "Other", status: "drawn", gifts: 1, exchange_at: exch, draw_at: draw, drawn_at: nil,
                                timezone: "Asia/Kolkata", budget_amount: nil, budget_currency: nil, is_organizer: false, has_wish: true)
        s = SecretSanta.retarget([riya], for: [(other, person("Dani"))])
        check(s.moved.isEmpty && s.rest.count == 1, "another circle's mission is never mixed up with this one")

        let multi = SantaCircle(id: "y", name: "Big", status: "drawn", gifts: 2, exchange_at: c.exchange_at, draw_at: c.draw_at, drawn_at: nil,
                                timezone: "Asia/Kolkata", budget_amount: nil, budget_currency: nil, is_organizer: false, has_wish: true)
        let nc = NoteCardView(SantaCircleMissions(circle: multi, missions: [], notes: [note]), note)
        check(nc.frame.height > 150 && nc.frame.height < 600, "a long note card grows to fit (\(Int(nc.frame.height)))")
        check(nc.subviews.contains { ($0 as? NSTextField)?.stringValue.contains("SECRET SANTA #2") == true }, "with 2 Santas, the note says which one")
        // after the reveal, a note signs with their name, but only once the gold gift under the tree is opened
        let revealed = SantaCircleMissions(circle: multi, missions: [], santas: [SantaReveal(loop: 2, name: "Olivia")], notes: [note])
        func under(_ circle: String, _ key: String) -> Gift {
            Gift(seed: 1, rarity: .legendary, arrived: Date(), slot: 4, sleptSeconds: 0, mission: MissionRef(circle: circle, loop: 0, key: key))
        }
        let gold = under("y", SecretSanta.revealKey(revealed))
        func card(_ gifts: [Gift]) -> [String] { NoteCardView(revealed.forNotes(under: gifts), note).subviews.compactMap { ($0 as? NSTextField)?.stringValue } }
        let wrapped = card([gold])
        check(wrapped.contains("— Secret Santa #2") && wrapped.contains("FROM SECRET SANTA #2") && !wrapped.contains { $0.contains("Olivia") },
              "while the gold gift is wrapped, a note doesn't say who wrote it (\(wrapped.filter { $0.hasPrefix("—") }))")
        check(revealed.wrappedReveal(in: [gold])?.id == gold.id, "…and the menu knows the gold gift is still wrapped")
        check(card([]).contains("— Olivia, your Secret Santa"), "once it's opened, the note is signed with their name")
        check(card([under("x", "reveal|x|Sam"), under("y", "note|n")]).contains("— Olivia, your Secret Santa"),
              "another circle's gold gift, or an envelope, doesn't hide the name")
        let one = SantaCircleMissions(circle: c, missions: [], santas: [SantaReveal(loop: 1, name: "Bea")])
        check(one.forNotes(under: [under("x", SecretSanta.revealKey(one))]).signature(loop: 1) == "your Secret Santa"
              && one.forNotes(under: []).signature(loop: 1) == "Bea, your Secret Santa", "with one Santa: \"your Secret Santa\" until it's opened")
        for (name, s) in [("stranger", Sender(name: "Maya", city: "Bengaluru", wish: "a quiet morning", note: nil, demo: true)),
                          ("no city", Sender(name: "Sam", city: nil, wish: String(repeating: "a long wish ", count: 12), note: "hi", demo: false)),
                          ("circle", Sender(name: "Riya", city: "Mumbai", x: "riya", instagram: "riya.ig", wish: "movie night", note: "guess who", demo: false, circle: "Design Team"))] {
            let gift = Gift(seed: 1, rarity: .common, arrived: Date(), slot: 0, sleptSeconds: 0, sender: s)
            let v = SenderCardView(note: Quotes.note(for: gift), gift: gift, sender: s)
            check(v.frame.width == 420 && v.frame.height > 150 && v.frame.height < 520, "the postcard (\(name)) builds (\(Int(v.frame.height)) tall)")
        }
        print(failures == 0 ? "all card checks passed" : "\(failures) card check(s) FAILED")
    }
}
