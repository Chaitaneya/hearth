import AppKit
import Security

// The Big Fire on the Mac: strangers' wishes, up to 2 a day, waiting here until the sleigh drops them under the tree. When
// none are waiting, Santa leaves a note of his own instead.
// No account needed. The Mac makes up a random key, so the server doesn't send the same wish twice; it's tied to no name.
// A wish that was deleted, changed or reported goes away at the next look, even if it's still wrapped under the tree.

@MainActor
final class BigFire {
    static let shared = BigFire()

    struct Wish: Codable, Equatable {
        let id: String
        let name: String
        let place: String
        let wish: String
        let note: String?
    }
    private struct Answer: Codable {
        let wishes: [Wish]
        let gone: [String]
    }

    /// Wishes this Mac has fetched and the sleigh hasn't brought yet.
    private(set) var waiting: [Wish] {
        get { Store.shared.fireWaiting.flatMap { try? JSONDecoder().decode([Wish].self, from: $0) } ?? [] }
        set { Store.shared.fireWaiting = try? JSONEncoder().encode(newValue) }
    }
    private(set) var lastLookAt: Date?
    private var looking: Task<Bool, Never>?
    private var timer: Timer?

    var isOn: Bool { Store.shared.strangers }

    /// The server's key for this Mac: 32 random bytes. A build pointed at a test server (HEARTH_API) keeps its own.
    private var key: String {
        let d = UserDefaults.standard, b = SecretSanta.base
        let name = b.host == "santa.hearth-christmas.workers.dev" ? "fireKey" : "fireKey-\(b.host ?? "")-\(b.port ?? 0)"
        if let k = d.string(forKey: name) { return k }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        let k = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        d.set(k, forKey: name)
        return k
    }

    func start() {
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in MainActor.assumeIsolated { BigFire.shared.look() } }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        after(6) { BigFire.shared.look() }
    }

    /// Ask for new wishes, and which old ones are gone. At most once an hour unless forced.
    func look(force: Bool = false) { _ = startLook(force: force) }

    private func startLook(force: Bool) -> Task<Bool, Never>? {
        guard isOn else { return nil }
        if let looking { return looking }
        if !force, let at = lastLookAt, Date().timeIntervalSince(at) < 3600 { return nil }
        let t = Task { @MainActor in
            defer { self.looking = nil }
            await self.sendReports()
            let have = self.waiting.map(\.id) + Store.shared.gifts.compactMap { $0.sender?.id }
            guard let data = try? await SecretSanta.shared.request("POST", "api/fire/gifts", body: ["key": self.key, "have": have], device: true),
                  let a = try? JSONDecoder().decode(Answer.self, from: data), self.isOn else { return false }
            self.lastLookAt = Date()
            self.forget(Set(a.gone))
            let known = Set(self.waiting.map(\.id))
            self.waiting += a.wishes.filter { !known.contains($0.id) }
            return true
        }
        looking = t
        return t
    }

    /// Just before the sleigh sets off: a last look, so it doesn't bring a wish that's gone. Waits a few seconds at most
    /// (the Wi-Fi may still be waking up too).
    func beforeSleigh(_ go: @escaping @MainActor () -> Void) {
        guard let look = startLook(force: false) else { return go() }
        var left = false
        func leave() { if !left { left = true; go() } }
        Task { @MainActor in _ = await look.value; leave() }
        after(4) { leave() }
    }

    /// The next wish for the sleigh, or nil: Santa writes one himself.
    func next() -> Sender? {
        guard isOn, let w = waiting.first else { return nil }
        waiting.removeFirst()
        return Sender(id: w.id, name: w.name, city: w.place, wish: w.wish, note: w.note)
    }

    /// The gift as it should open now. Santa's own note stands in for a wish that's gone, for every stranger's wish once
    /// they're switched off, and for the made-up people Hearth had before the Big Fire was lit.
    func asItIsNow(_ g: Gift) -> Gift {
        guard let s = g.sender, s.circle == nil, s.demo || !isOn || s.id.map(Store.shared.fireGone.contains) == true else { return g }
        var g = g
        g.sender = nil
        return g
    }

    private func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        waiting.removeAll { ids.contains($0.id) }
        Store.shared.fireGone = Array((Store.shared.fireGone + ids.filter { !Store.shared.fireGone.contains($0) }).suffix(200))
        Store.shared.gifts = Store.shared.gifts.map(asItIsNow)
    }

    /// Gone from this Mac at once, and from everybody else's when the server hears. Kept until it does, so a report made
    /// offline isn't lost.
    func report(_ id: String) {
        forget([id])
        if !Store.shared.fireReports.contains(id) { Store.shared.fireReports.append(id) }
        Task { @MainActor in await self.sendReports() }
    }

    private func sendReports() async {
        for id in Store.shared.fireReports {
            do { _ = try await SecretSanta.shared.request("POST", "api/fire/report", body: ["key": key, "wish": id]) }
            catch SantaError.server("not_found") {}                 // already deleted
            catch { return }                                        // try again at the next look
            Store.shared.fireReports.removeAll { $0 == id }
        }
    }

    func turn(on: Bool) {
        Store.shared.strangers = on
        if on { return look(force: true) }
        waiting = []
        Store.shared.gifts = Store.shared.gifts.map(asItIsNow)
    }
}
