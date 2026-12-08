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
        var arrived: [(SantaCircle, SantaMission)] = [], reveals: [SantaCircleMissions] = []
        santa.onNewGifts = { arrived = $0; reveals = $1 }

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
