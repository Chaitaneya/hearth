import AppKit
import Security

// Secret Santa on the Mac. The website's "Connect my Mac" opens hearth://connect?code=…; this Mac trades the code
// for a device key (kept in the Keychain) and from then on syncs quietly: your circles and your missions. No
// accounts or passwords in the app. Everything synced is cached, so the menu works offline.
// On exchange day the sync also says who your own Secret Santa was (the reveal), and the sleigh brings a gold gift.
// Notes from your Santa come by sleigh too, as envelopes; you can write to your giftee and tick "I have their gift".

struct SantaCircle: Codable, Equatable {
    let id: String
    let name: String
    let status: String
    let gifts: Int
    let exchange_at: String
    let draw_at: String
    let drawn_at: String?
    var revealed_at: String? = nil
    let timezone: String
    let budget_amount: Int?
    let budget_currency: String?
    let is_organizer: Bool?
    let has_wish: Bool?
}
struct SantaGiftee: Codable, Equatable {
    let name: String
    let wish: String?
    let wish_waiting: Bool?
    let likes: [String]
    let dislikes: [String]
    let wishlist_url: String?
    let linkedin: String?
    let x: String?
    let instagram: String?
}
struct SantaMission: Codable, Equatable {
    let loop: Int
    var opened: Bool
    let giftee: SantaGiftee
    var gift_ready: Bool? = nil
    /// Your giftee turned notes off.
    var notes_off: Bool? = nil
    /// Today's note, waiting in the sleigh (it arrives tomorrow morning).
    var note_today: SantaNoteToday? = nil
}
struct SantaNoteToday: Codable, Equatable {
    let body: String
    let deliver_at: String
}
/// A note from one of your Santas (which loop, never who).
struct SantaNote: Codable, Equatable {
    let id: String
    let loop: Int
    let body: String
    let at: String
}
/// After the reveal: your Santa in one loop, by name, or hidden ("only if both say yes" and you didn't both).
struct SantaReveal: Codable, Equatable {
    let loop: Int
    var name: String? = nil
    var hidden: Bool? = nil
}
struct SantaCircleMissions: Codable, Equatable {
    let circle: SantaCircle
    var missions: [SantaMission]
    /// Only there once the circle is revealed.
    var santas: [SantaReveal]? = nil
    /// You said no to the reveal in an "only if both say yes" circle.
    var chose_mystery: Bool? = nil
    /// Notes your Santa(s) sent you, newest first, and the loops whose notes you turned off.
    var notes: [SantaNote]? = nil
    var muted_loops: [Int]? = nil

    var isRevealed: Bool { circle.status == "revealed" && santas != nil }
    /// The names you may see (the rest stay a mystery).
    var santaNames: [String] { (santas ?? []).compactMap(\.name) }
    /// Notes and "I have their gift" are for the days before the exchange.
    var isBeforeExchange: Bool { circle.status == "drawn" && (SantaFormat.date(circle.exchange_at).map { $0 > Date() } ?? false) }
    /// Who signs a note: "your Secret Santa", their name once revealed, or which one with 2–3 Santas.
    func signature(loop: Int) -> String {
        if let name = santas?.first(where: { $0.loop == loop })?.name { return "\(name), your Secret Santa" }
        return circle.gifts > 1 ? "Secret Santa #\(loop)" : "your Secret Santa"
    }
    /// This circle's gold gift, while it's still wrapped under the tree.
    func wrappedReveal(in gifts: [Gift]) -> Gift? { gifts.first { $0.mission?.isReveal == true && $0.mission?.circle == circle.id } }
    /// The circle as a note sees it. While the gold gift is still wrapped, who your Santa was waits inside it: the note
    /// signs "your Secret Santa" (or "Secret Santa #2") and can't spoil the reveal. Once it's opened, or if it never
    /// came (no room under the tree, so the reveal went straight to the menu), the note signs with their name.
    func forNotes(under gifts: [Gift]) -> SantaCircleMissions {
        guard wrappedReveal(in: gifts) != nil else { return self }
        var sealed = self
        sealed.santas = nil
        return sealed
    }
}
struct SantaSync: Codable, Equatable {
    let name: String?
    let circles: [SantaCircle]
    var missions: [SantaCircleMissions]

    /// A mission by circle and loop, with its circle.
    func mission(circle: String, loop: Int) -> (SantaCircle, SantaMission)? {
        guard let cm = missions.first(where: { $0.circle.id == circle }), let m = cm.missions.first(where: { $0.loop == loop }) else { return nil }
        return (cm.circle, m)
    }
    /// A revealed circle, by id.
    func reveal(circle: String) -> SantaCircleMissions? { missions.first { $0.circle.id == circle && $0.isRevealed } }
    /// A note you received, with its circle.
    func note(id: String) -> (SantaCircleMissions, SantaNote)? {
        for cm in missions { if let n = cm.notes?.first(where: { $0.id == id }) { return (cm, n) } }
        return nil
    }
}

/// The device key: a small file only you can read, in ~/Library/Application Support/Hearth.
/// Until 1.3 it lived in the Keychain. There it was tied to the exact build that saved it, and every Hearth build is
/// signed afresh, so each update made macOS ask "Hearth wants to use your confidential information…" (and Hearth
/// waited for the answer). A key still in the Keychain is moved out once; see moveOutOfKeychain.
enum DeviceKey {
    private static let service = "app.hearth.cozy"
    /// A build pointed at a test server (HEARTH_API) keeps its own key, so testing never touches the real one.
    private static var name: String {
        let b = SecretSanta.base
        return b.host == "santa.hearth-christmas.workers.dev" ? "secret-santa-device" : "secret-santa-device-\(b.host ?? "")-\(b.port ?? 0)"
    }
    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hearth", isDirectory: true).appendingPathComponent(name)
    }

    static func load() -> String? {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// Written with owner-only permissions from the first byte (the folder too).
    static func save(_ token: String) {
        let dir = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".\(name).\(UUID().uuidString)")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return }
        let bytes = Array(token.utf8)
        let wrote = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard wrote == bytes.count, rename(tmp.path, file.path) == 0 else { unlink(tmp.path); return }
    }

    static func delete() {
        try? FileManager.default.removeItem(at: file)
        quietly { _ = SecItemDelete(legacyQuery as CFDictionary) }     // and any old Keychain copy
    }

    // ───────── moving a key out of the Keychain (Hearth 1.1–1.2) ─────────

    private static var legacyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }
    /// Set once the person has answered the dialog (Deny). 1.3 used "secretSantaKeychainAsked", written *before* the
    /// dialog, so a dialog that closed unanswered (Hearth quit) never came back; that older flag is ignored now.
    private static let answeredKey = "secretSantaKeychainAnswered"

    /// Keychain calls with macOS's dialogs switched off: they answer "not allowed" instead of asking.
    private static func quietly<T>(_ f: () -> T) -> T {
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return f()
    }
    private static func readLegacy() -> (OSStatus, String?) {
        var q = legacyQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        guard st == errSecSuccess, let d = out as? Data, let t = String(data: d, encoding: .utf8), !t.isEmpty else { return (st, nil) }
        return (st, t)
    }

    enum Move: Equatable { case nothing, moved, declined }

    /// After a quiet look: ask only if there's a key macOS won't hand over silently, and the person hasn't said no.
    static func shouldAsk(quiet st: OSStatus, answered: Bool) -> Bool {
        st != errSecSuccess && st != errSecItemNotFound && !answered
    }
    /// Only a real answer counts. Deny comes back as "auth failed" or "cancelled"; anything else (no dialog could be
    /// shown, say the screen was locked) means: try again next launch.
    static func isAnswer(_ st: OSStatus) -> Bool { st == errSecAuthFailed || st == errSecUserCanceled }

    /// Runs off the main thread, so Hearth carries on even while macOS asks. First a quiet look: no old key, or one
    /// this build may read, needs no dialog at all. Only if macOS insists does it ask, and only ever once: `asking`
    /// runs first (to say why), then the dialog. Answering Allow is enough; the key leaves the Keychain right after.
    static func moveOutOfKeychain(asking: @escaping @Sendable () -> Void, done: @escaping @Sendable (Move) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard load() == nil else { return done(.nothing) }
            var (st, token) = quietly { readLegacy() }
            if st == errSecItemNotFound { return done(.nothing) }
            if token == nil {
                let d = UserDefaults.standard
                guard shouldAsk(quiet: st, answered: d.bool(forKey: answeredKey)) else { return done(.nothing) }
                asking()
                Thread.sleep(forTimeInterval: 1.5)                  // let the explanation show first
                (st, token) = readLegacy()                          // the dialog. If Hearth quits now, nothing below runs
                if token == nil {
                    guard isAnswer(st) else { return done(.nothing) }
                    d.set(true, forKey: answeredKey)
                    return done(.declined)
                }
            }
            guard let token else { return done(.nothing) }
            save(token)
            quietly { _ = SecItemDelete(legacyQuery as CFDictionary) }
            done(load() == token ? .moved : .declined)
        }
    }

    /// Tests only: put a key where Hearth 1.1–1.2 kept it.
    static func saveLegacyForTest(_ token: String) {
        SecItemDelete(legacyQuery as CFDictionary)
        var q = legacyQuery
        q[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
    static func legacyStatusForTest() -> OSStatus { quietly { readLegacy().0 } }
    static func forgetAskedForTest() { UserDefaults.standard.removeObject(forKey: answeredKey) }
    static func setAnsweredForTest() { UserDefaults.standard.set(true, forKey: answeredKey) }
}

enum SantaError: Error {
    case server(String)
    case offline
    var message: String {
        switch self {
        case .offline: return "Hearth couldn't reach Secret Santa. Check your connection and try again."
        case .server("code_invalid"): return "That code didn't work. Codes last 10 minutes: get a fresh one on the website."
        case .server("slow_down"): return "That's a lot of tries. Wait a few minutes, then try again."
        case .server("device_unknown"): return "This Mac isn't connected any more. Connect it again from the website."
        case .server("note_has_link"): return "Notes can't have links. Hints in words work better anyway."
        case .server("note_has_contact"): return "Leave out phone numbers and emails, or they'd know it's you."
        case .server("please_rephrase"): return "The elves can't pass that wording. Could you say it another way?"
        case .server("too_long"): return "That's a little long: notes are up to 150 characters."
        case .server("note_required"): return "Write a few words first."
        case .server("notes_off"): return "They've turned off notes. Your gift still says it all."
        case .server("notes_closed"): return "Notes are closed now: the exchange has happened."
        case .server("notes_paused"): return "Notes are paused for a little while. Try again later."
        case .server: return "Something went wrong on Secret Santa's side. Try again in a minute."
        }
    }
}

@MainActor
final class SecretSanta {
    static let shared = SecretSanta()
    /// The website and API. HEARTH_API=http://localhost:8790 points a test build at a local copy.
    nonisolated static var base: URL { URL(string: ProcessInfo.processInfo.environment["HEARTH_API"] ?? "https://santa.hearth-christmas.workers.dev")! }

    /// Missions, reveals and notes this Mac hasn't brought yet (newest sync). The app decides when the sleigh delivers.
    var onNewGifts: ((_ missions: [(SantaCircle, SantaMission)], _ reveals: [SantaCircleMissions],
                      _ notes: [(SantaCircleMissions, SantaNote)]) -> Void)?
    var onDisconnected: (() -> Void)?

    private(set) var last: SantaSync?
    private(set) var lastSyncAt: Date?
    private var syncing = false
    private var timer: Timer?
    private var dueTimer: Timer?

    var isConnected: Bool { DeviceKey.load() != nil }

    private init() {
        last = Store.shared.santaCache.flatMap { try? JSONDecoder().decode(SantaSync.self, from: $0) }
    }

    /// Called (on the main thread) just before macOS asks about the old Keychain key, so the app can say why.
    var onKeychainAsk: (() -> Void)?

    /// Sync on a schedule: every 6 hours (and when the app asks: launch, wake, unlock, "Sync Now").
    func start() {
        DeviceKey.moveOutOfKeychain(asking: {
            DispatchQueue.main.async { MainActor.assumeIsolated { SecretSanta.shared.onKeychainAsk?() } }
        }, done: { result in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if result == .moved { SecretSanta.shared.sync(force: true) }
                if result == .declined { SecretSanta.shared.onDisconnected?() }      // says so, and how to connect again
            } }
        })
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in MainActor.assumeIsolated { SecretSanta.shared.sync() } }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        after(4) { SecretSanta.shared.sync(force: true) }
    }

    /// The server's 5-minute job draws circles, reveals them, and lets the morning's notes out at 7 AM. Hearth looks
    /// again a minute after each of those moments, so a gift lands at 5:31 for a 5:30 draw instead of at the next
    /// 6-hour sync or unlock. A draw or reveal that hasn't happened yet is checked every 5 minutes for half an hour.
    nonisolated static func nextLook(_ s: SantaSync, now: Date = Date()) -> Date? {
        let tick: TimeInterval = 300, lag: TimeInterval = 60
        // the job runs on the 5-minute marks (…:00, …:05), so look just after the first mark at or past the moment
        func afterJob(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 / tick).rounded(.up) * tick + lag) }
        var looks: [Date] = []
        func pending(_ moment: Date?) {
            guard let m = moment else { return }
            if m > now { looks.append(afterJob(m)) }
            else if now.timeIntervalSince(m) < 1800 { looks.append(afterJob(now.addingTimeInterval(1))) }
        }
        for c in s.circles {
            switch c.status {
            case "open": pending(SantaFormat.date(c.draw_at))
            case "drawn":
                pending(SantaFormat.date(c.exchange_at))
                // notes come out at 7 AM in the circle's time zone (or at the exchange, if that's sooner)
                if let z = TimeZone(identifier: c.timezone) {
                    var cal = Calendar(identifier: .gregorian); cal.timeZone = z
                    if let seven = cal.nextDate(after: now, matching: DateComponents(hour: 7, minute: 0), matchingPolicy: .nextTime) {
                        looks.append(seven.addingTimeInterval(lag))
                    }
                }
            default: break
            }
        }
        return looks.filter { $0 > now }.min()
    }

    private func scheduleNextLook() {
        dueTimer?.invalidate()
        dueTimer = nil
        guard let s = last, let at = SecretSanta.nextLook(s), at.timeIntervalSinceNow < 7 * 86400 else { return }
        let t = Timer(fire: at, interval: 0, repeats: false) { _ in MainActor.assumeIsolated { SecretSanta.shared.sync(force: true) } }
        t.tolerance = 20
        RunLoop.main.add(t, forMode: .common)
        dueTimer = t
    }

    // MARK: talking to the server

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil, device: Bool = false) async throws -> Data {
        var r = URLRequest(url: SecretSanta.base.appendingPathComponent(path))
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "accept")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "content-type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if device, let key = DeviceKey.load() { r.setValue("Device \(key)", forHTTPHeaderField: "authorization") }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: r) } catch { throw SantaError.offline }
        guard let http = resp as? HTTPURLResponse else { throw SantaError.offline }
        if http.statusCode >= 400 {
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? "unknown"
            throw SantaError.server(code)
        }
        return data
    }

    /// Trade a code from the website for a device key. Returns the person's name.
    func connect(code: String) async throws -> String? {
        let label = Host.current().localizedName ?? "Mac"
        let data = try await request("POST", "api/connect/finish", body: ["code": code, "label": label])
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let token = obj["token"] as? String else {
            throw SantaError.server("unknown")
        }
        DeviceKey.save(token)
        Store.shared.santaName = obj["name"] as? String
        sync(force: true)
        return obj["name"] as? String
    }

    /// Quietly fetch circles and missions. At most every 10 minutes unless forced.
    func sync(force: Bool = false) {
        guard isConnected, !syncing else { return }
        if !force, let at = lastSyncAt, Date().timeIntervalSince(at) < 600 { return }
        syncing = true
        Task { @MainActor in
            defer { self.syncing = false }
            do {
                let data = try await self.request("GET", "api/device/sync", device: true)
                let s = try JSONDecoder().decode(SantaSync.self, from: data)
                self.lastSyncAt = Date()
                self.last = s
                self.scheduleNextLook()
                Store.shared.santaCache = data
                Store.shared.santaName = s.name
                let delivered = Set(Store.shared.deliveredMissions)
                // missions until the exchange (a Mac connected afterwards doesn't get a mission for a swap that's over)
                let fresh = s.missions.filter { $0.circle.status == "drawn" }.flatMap { cm in cm.missions.map { (cm.circle, $0) } }
                    .filter { !delivered.contains(SecretSanta.key($0.0, $0.1)) }
                // a gold gift when there's a name to show (an all-mystery reveal just sits in the menu)
                let reveals = s.missions.filter { $0.isRevealed && !$0.santaNames.isEmpty && !delivered.contains(SecretSanta.revealKey($0)) }
                // notes: the three newest come by sleigh; older ones (a Mac connected late) wait quietly in the menu
                let waiting = s.missions.flatMap { cm in (cm.notes ?? []).map { (cm, $0) } }
                    .filter { !delivered.contains(SecretSanta.noteKey($0.1)) }
                    .sorted { $0.1.at > $1.1.at }
                let notes = Array(waiting.prefix(3))
                Store.shared.deliveredMissions += waiting.dropFirst(3).map { SecretSanta.noteKey($0.1) }
                if !fresh.isEmpty || !reveals.isEmpty || !notes.isEmpty { self.onNewGifts?(fresh, reveals, notes) }
            } catch SantaError.server("device_unknown") {
                self.forget()                                   // disconnected from the website
            } catch {
                // offline or a hiccup: try again at the next wake, unlock or timer
            }
        }
    }

    /// Opening a mission on this Mac counts as opened (the organizer's count; no drawing again after).
    func markOpened(circle: String, loop: Int) {
        if var s = last, let i = s.missions.firstIndex(where: { $0.circle.id == circle }),
           let j = s.missions[i].missions.firstIndex(where: { $0.loop == loop }) {
            s.missions[i].missions[j].opened = true
            last = s
        }
        Task { @MainActor in _ = try? await self.request("POST", "api/device/open", body: ["circle": circle, "loop": loop], device: true) }
    }

    /// Write (or change) today's note to your giftee. It arrives tomorrow morning.
    func sendNote(circle: String, loop: Int, body: String) async throws -> SantaNoteToday {
        let data = try await request("POST", "api/device/note", body: ["circle": circle, "loop": loop, "body": body], device: true)
        let t = try JSONDecoder().decode(SantaNoteToday.self, from: data)
        change(circle, loop) { $0.note_today = t }
        return t
    }

    /// "I have their gift": ticked here at once, then told to the server (the next sync corrects it if that failed).
    func setGiftReady(circle: String, loop: Int, ready: Bool) {
        change(circle, loop) { $0.gift_ready = ready }
        Task { @MainActor in
            _ = try? await self.request("POST", "api/device/ready", body: ["circle": circle, "loop": loop, "ready": ready], device: true)
        }
    }

    /// Turn notes from one of your Santas off (or back on).
    func muteNotes(circle: String, loop: Int, muted: Bool) async throws {
        _ = try await request("POST", "api/device/mute", body: ["circle": circle, "loop": loop, "muted": muted], device: true)
        if var s = last, let i = s.missions.firstIndex(where: { $0.circle.id == circle }) {
            if muted {
                s.missions[i].notes = s.missions[i].notes?.filter { $0.loop != loop }
                s.missions[i].muted_loops = (s.missions[i].muted_loops ?? []) + [loop]
            }
            last = s
        }
        sync(force: true)
    }

    private func change(_ circle: String, _ loop: Int, _ f: (inout SantaMission) -> Void) {
        guard var s = last, let i = s.missions.firstIndex(where: { $0.circle.id == circle }),
              let j = s.missions[i].missions.firstIndex(where: { $0.loop == loop }) else { return }
        f(&s.missions[i].missions[j])
        last = s
    }

    func disconnect() {
        Task { @MainActor in
            _ = try? await self.request("POST", "api/device/disconnect", body: [:], device: true)
            self.forget()
        }
    }

    private func forget() {
        DeviceKey.delete()
        dueTimer?.invalidate()
        dueTimer = nil
        last = nil
        Store.shared.santaCache = nil
        Store.shared.santaName = nil
        onDisconnected?()
    }

    /// The same mission keeps its key; a new giftee (someone left, a latecomer) makes a new one, and a new gift
    /// unless the old one is still unopened under the tree (see retarget).
    static func key(_ c: SantaCircle, _ m: SantaMission) -> String { "\(c.id)|\(m.loop)|\(m.giftee.name)" }
    /// A red gift still unopened under the tree whose mission changed (a latecomer slotted in next to you) already opens
    /// to your new person, so it takes the new key and the sleigh doesn't bring a second one. Once a gift is opened it's
    /// gone from the tree, so a mission that changes after that (someone left) still comes as a new gift.
    static func retarget(_ gifts: [Gift], for missions: [(SantaCircle, SantaMission)])
        -> (gifts: [Gift], moved: [String], rest: [(SantaCircle, SantaMission)]) {
        var gifts = gifts, moved: [String] = [], rest: [(SantaCircle, SantaMission)] = []
        for (c, m) in missions {
            let k = key(c, m)
            if let i = gifts.firstIndex(where: { g in
                guard let r = g.mission, !r.isNote, !r.isReveal else { return false }
                return r.circle == c.id && r.loop == m.loop && r.key != k
            }) {
                gifts[i].mission?.key = k
                moved.append(k)
            } else {
                rest.append((c, m))
            }
        }
        return (gifts, moved, rest)
    }
    /// The reveal's gift keeps its key while the names stay the same (a late "yes" brings a new one).
    static func revealKey(_ cm: SantaCircleMissions) -> String { "reveal|\(cm.circle.id)|\(cm.santaNames.joined(separator: ","))" }
    /// Each note is its own envelope.
    static func noteKey(_ n: SantaNote) -> String { "note|\(n.id)" }

    /// "Olivia", "Olivia & Arjun", "Olivia, Arjun & Riya"
    static func together(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " & " + names.last!
    }

    /// A code from hearth://connect?code=… (or typed by hand): letters and digits only.
    static func code(from url: URL) -> String? {
        guard url.scheme == "hearth", url.host == "connect",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else { return nil }
        let clean = c.uppercased().filter { $0.isLetter || $0.isNumber }
        return clean.count == 8 ? clean : nil
    }
}

// MARK: dates and money, the way the website writes them

enum SantaFormat {
    static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }
    static func day(_ iso: String, zone: String) -> String {
        guard let d = date(iso) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM"
        f.timeZone = TimeZone(identifier: zone) ?? .current
        return f.string(from: d)
    }
    static func money(_ amount: Int?, _ currency: String?) -> String? {
        guard let amount, let currency else { return nil }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: amount)) ?? "\(amount) \(currency)"
    }
}
