import AppKit

enum Rarity: String, Codable { case common, rare, legendary }

struct Gift: Codable, Identifiable, Equatable {
    var id = UUID()
    var seed: UInt64
    var rarity: Rarity
    var arrived: Date
    var slot: Int
    var sleptSeconds: Double
    /// Who this gift is from (nil = a note from Santa himself).
    var sender: Sender? = nil
    /// A Secret Santa mission brought by the sleigh (opens the mission card instead of a note).
    var mission: MissionRef? = nil
}

struct MissionRef: Codable, Equatable {
    var circle: String
    var loop: Int
    var key: String
    /// The gold gift of exchange day: who your Secret Santa was (loop 0, key "reveal|…").
    var isReveal: Bool { key.hasPrefix("reveal|") }
    /// An envelope: a note from your Secret Santa (key "note|<note id>").
    var isNote: Bool { key.hasPrefix("note|") }
    var noteID: String? { isNote ? String(key.dropFirst(5)) : nil }
}

/// Tiny persistence layer on top of UserDefaults.
@MainActor
final class Store {
    static let shared = Store()
    private let d = UserDefaults.standard

    var gifts: [Gift] {
        get { (d.data(forKey: "gifts")).flatMap { try? JSONDecoder().decode([Gift].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "gifts") }
    }

    func origin(_ key: String) -> CGPoint? {
        guard let a = d.array(forKey: "pos.\(key)") as? [Double], a.count == 2 else { return nil }
        return CGPoint(x: a[0], y: a[1])
    }
    func setOrigin(_ p: CGPoint, _ key: String) { d.set([Double(p.x), Double(p.y)], forKey: "pos.\(key)") }
    func clearOrigins() { for k in ["fire", "tree", "cat"] { d.removeObject(forKey: "pos.\(k)") } }

    private func flag(_ key: String, default def: Bool) -> Bool { d.object(forKey: key) == nil ? def : d.bool(forKey: key) }
    var onTop: Bool { get { flag("onTop", default: true) } set { d.set(newValue, forKey: "onTop") } }
    var sound: Bool { get { flag("sound", default: true) } set { d.set(newValue, forKey: "sound") } }
    var calm: Bool { get { flag("calm", default: false) } set { d.set(newValue, forKey: "calm") } }
    var hidden: Bool { get { flag("hidden", default: false) } set { d.set(newValue, forKey: "hidden") } }
    var welcomed: Bool { get { flag("welcomed", default: false) } set { d.set(newValue, forKey: "welcomed") } }
    /// Size setting: Small draws everything at 2/3.
    var small: Bool { get { flag("small", default: false) } set { d.set(newValue, forKey: "small") } }
    /// Always / Now and Then (default) / Stopped / Off. Carries over the old on-off switch.
    var snowMode: SnowMode {
        get {
            if let raw = d.string(forKey: "snowMode"), let m = SnowMode(rawValue: raw) { return m }
            return d.object(forKey: "snow") != nil && !d.bool(forKey: "snow") ? .off : .showers
        }
        set { d.set(newValue.rawValue, forKey: "snowMode") }
    }
    /// Which kind of snowfall "Let It Snow" brings back after "Stop the Snowfall".
    var lastSnowFall: SnowMode {
        get { d.string(forKey: "lastSnowFall").flatMap(SnowMode.init(rawValue:)).flatMap { $0 == .always || $0 == .showers ? $0 : nil } ?? .showers }
        set { d.set(newValue.rawValue, forKey: "lastSnowFall") }
    }
    /// Secret Santa: the last sync (so the menu works offline), the name it knows, missions already delivered here.
    var santaCache: Data? { get { d.data(forKey: "santaCache") } set { d.set(newValue, forKey: "santaCache") } }
    var santaName: String? { get { d.string(forKey: "santaName") } set { d.set(newValue, forKey: "santaName") } }
    var deliveredMissions: [String] { get { d.stringArray(forKey: "deliveredMissions") ?? [] } set { d.set(newValue, forKey: "deliveredMissions") } }
    /// The Big Fire: strangers' wishes on or off, the ones waiting for the sleigh, ids that are gone, reports not yet sent.
    var strangers: Bool { get { flag("strangers", default: true) } set { d.set(newValue, forKey: "strangers") } }
    var fireWaiting: Data? { get { d.data(forKey: "fireWaiting") } set { d.set(newValue, forKey: "fireWaiting") } }
    var fireGone: [String] { get { d.stringArray(forKey: "fireGone") ?? [] } set { d.set(newValue, forKey: "fireGone") } }
    var fireReports: [String] { get { d.stringArray(forKey: "fireReports") ?? [] } set { d.set(newValue, forKey: "fireReports") } }
    var snowHintShown: Bool { get { flag("snowHintShown", default: false) } set { d.set(newValue, forKey: "snowHintShown") } }
    var stackHintShown: Bool { get { flag("stackHintShown", default: false) } set { d.set(newValue, forKey: "stackHintShown") } }
    /// The cat's coat: ginger (default), midnight, smoke or snow.
    var catCoat: String { get { d.string(forKey: "catCoat") ?? "ginger" } set { d.set(newValue, forKey: "catCoat") } }
    /// Seconds Hearth has been running (awake and unlocked); a snowman decoration every 15 minutes.
    var warmSeconds: Double { get { d.double(forKey: "warmSeconds") } set { d.set(newValue, forKey: "warmSeconds") } }
    var unlocked: [String] { get { d.stringArray(forKey: "unlocked") ?? [] } set { d.set(newValue, forKey: "unlocked") } }
    var yard: Yard {
        get { d.data(forKey: "yard").flatMap { try? JSONDecoder().decode(Yard.self, from: $0) } ?? Yard() }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "yard") }
    }

    var openedCount: Int { get { d.integer(forKey: "opened") } set { d.set(newValue, forKey: "opened") } }
    var streak: Int { get { d.integer(forKey: "streak") } set { d.set(newValue, forKey: "streak") } }
    var lastOpenDay: String? { get { d.string(forKey: "lastOpenDay") } set { d.set(newValue, forKey: "lastOpenDay") } }
    var lastSleepAt: Date? { get { d.object(forKey: "lastSleepAt") as? Date } set { d.set(newValue, forKey: "lastSleepAt") } }
    var quoteBag: [Int] { get { d.array(forKey: "quoteBag") as? [Int] ?? [] } set { d.set(newValue, forKey: "quoteBag") } }
    var rareBag: [Int] { get { d.array(forKey: "rareBag") as? [Int] ?? [] } set { d.set(newValue, forKey: "rareBag") } }

    private static let dayFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    func recordOpen() {
        openedCount += 1
        let today = Store.dayFmt.string(from: Date())
        guard today != lastOpenDay else { return }
        let yesterday = Store.dayFmt.string(from: Date().addingTimeInterval(-86_400))
        streak = (lastOpenDay == yesterday) ? streak + 1 : 1
        lastOpenDay = today
    }

    func removeGift(_ id: UUID) { gifts.removeAll { $0.id == id } }
    func addGift(_ g: Gift) { var all = gifts; all.append(g); gifts = all }
}

enum Holiday {
    static func countdown(_ date: Date = Date()) -> String {
        let cal = Calendar.current
        let y = cal.component(.year, from: date)
        let today = cal.startOfDay(for: date)
        guard let xmas = cal.date(from: DateComponents(year: y, month: 12, day: 25)) else { return "" }
        let days = cal.dateComponents([.day], from: today, to: xmas).day ?? 0
        switch days {
        case 1...: return days == 1 ? "1 day to Christmas" : "\(days) days to Christmas"
        case 0: return "Merry Christmas!"
        default: return "Happy holidays"
        }
    }

    static func sleepText(_ s: Double) -> String {
        if s >= 3600 {
            let h = (s / 3600).rounded()
            return h == 1 ? "about an hour" : "about \(Int(h)) hours"
        }
        let m = max(1, Int((s / 60).rounded()))
        return m == 1 ? "a minute" : "\(m) minutes"
    }
}
