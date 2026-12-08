import AppKit
import Security

// Secret Santa on the Mac. The website's "Connect my Mac" opens hearth://connect?code=…; this Mac trades the code
// for a device key (kept in the Keychain) and from then on syncs quietly: your circles and your missions. No
// accounts or passwords in the app. Everything synced is cached, so the menu works offline.
// On exchange day the sync also says who your own Secret Santa was (the reveal), and the sleigh brings a gold gift.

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

    var isRevealed: Bool { circle.status == "revealed" && santas != nil }
    /// The names you may see (the rest stay a mystery).
    var santaNames: [String] { (santas ?? []).compactMap(\.name) }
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
}

/// The device key, in the login Keychain.
enum DeviceKey {
    private static let service = "app.hearth.cozy"
    /// A build pointed at a test server (HEARTH_API) keeps its own key, so testing never touches the real one.
    private static var account: String {
        let b = SecretSanta.base
        return b.host == "santa.hearth-christmas.workers.dev" ? "secret-santa-device" : "secret-santa-device-\(b.host ?? "")-\(b.port ?? 0)"
    }
    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func load() -> String? {
        var q = baseQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func save(_ token: String) {
        delete()
        var q = baseQuery
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func delete() { SecItemDelete(baseQuery as CFDictionary) }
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
        case .server: return "Something went wrong on Secret Santa's side. Try again in a minute."
        }
    }
}

@MainActor
final class SecretSanta {
    static let shared = SecretSanta()
    /// The website and API. HEARTH_API=http://localhost:8790 points a test build at a local copy.
    nonisolated static var base: URL { URL(string: ProcessInfo.processInfo.environment["HEARTH_API"] ?? "https://santa.hearth-christmas.workers.dev")! }

    /// Missions and reveals this Mac hasn't brought yet (newest sync). The app decides when the sleigh delivers them.
    var onNewGifts: ((_ missions: [(SantaCircle, SantaMission)], _ reveals: [SantaCircleMissions]) -> Void)?
    var onDisconnected: (() -> Void)?

    private(set) var last: SantaSync?
    private(set) var lastSyncAt: Date?
    private var syncing = false
    private var timer: Timer?

    var isConnected: Bool { DeviceKey.load() != nil }

    private init() {
        last = Store.shared.santaCache.flatMap { try? JSONDecoder().decode(SantaSync.self, from: $0) }
    }

    /// Sync on a schedule: every 6 hours (and when the app asks: launch, wake, unlock, "Sync Now").
    func start() {
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in MainActor.assumeIsolated { SecretSanta.shared.sync() } }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
        after(4) { SecretSanta.shared.sync(force: true) }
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
                Store.shared.santaCache = data
                Store.shared.santaName = s.name
                let delivered = Set(Store.shared.deliveredMissions)
                // missions until the exchange (a Mac connected afterwards doesn't get a mission for a swap that's over)
                let fresh = s.missions.filter { $0.circle.status == "drawn" }.flatMap { cm in cm.missions.map { (cm.circle, $0) } }
                    .filter { !delivered.contains(SecretSanta.key($0.0, $0.1)) }
                // a gold gift when there's a name to show (an all-mystery reveal just sits in the menu)
                let reveals = s.missions.filter { $0.isRevealed && !$0.santaNames.isEmpty && !delivered.contains(SecretSanta.revealKey($0)) }
                if !fresh.isEmpty || !reveals.isEmpty { self.onNewGifts?(fresh, reveals) }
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

    func disconnect() {
        Task { @MainActor in
            _ = try? await self.request("POST", "api/device/disconnect", body: [:], device: true)
            self.forget()
        }
    }

    private func forget() {
        DeviceKey.delete()
        last = nil
        Store.shared.santaCache = nil
        Store.shared.santaName = nil
        onDisconnected?()
    }

    /// The same mission keeps its key; a new giftee (someone left, a latecomer) makes a new one, and a new gift.
    static func key(_ c: SantaCircle, _ m: SantaMission) -> String { "\(c.id)|\(m.loop)|\(m.giftee.name)" }
    /// The reveal's gift keeps its key while the names stay the same (a late "yes" brings a new one).
    static func revealKey(_ cm: SantaCircleMissions) -> String { "reveal|\(cm.circle.id)|\(cm.santaNames.joined(separator: ","))" }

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
