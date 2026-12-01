import AppKit

/// A real person who joined Hearth: what they wished for and where to say hi.
struct Sender: Codable, Equatable {
    var name: String
    var city: String?
    var x: String?          // X / Twitter handle, without "@"
    var instagram: String?  // Instagram handle, without "@"
    var wish: String
    var note: String?
    /// Built-in sample people (before the backend exists). Their links are disabled.
    var demo: Bool = false

    static func clean(_ handle: String?) -> String? {
        guard let h = handle?.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")),
              !h.isEmpty else { return nil }
        let ok = h.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "." }
        return ok ? h : nil
    }

    var xURL: URL? { Sender.clean(x).flatMap { URL(string: "https://x.com/\($0)") } }
    var instagramURL: URL? { Sender.clean(instagram).flatMap { URL(string: "https://www.instagram.com/\($0)/") } }
    var bestHandle: String? { Sender.clean(x).map { "@\($0)" } ?? Sender.clean(instagram).map { "@\($0)" } }
}

/// Where gifts come from. Today: a local file (written by the future backend
/// sync) or, if that doesn't exist yet, a small set of clearly-marked demo people.
@MainActor
enum GiftPool {
    static var poolFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hearth/pool.json")
    }

    static let demo: [Sender] = [
        Sender(name: "Aarav", city: "Pune", x: "aarav_demo", wish: "that my grandmother's garden blooms again this spring",
               note: "Hope your fire stays warm tonight.", demo: true),
        Sender(name: "Lena", city: "Berlin", instagram: "lena.demo", wish: "to finally finish the novel I started in 2019",
               note: "Whatever you're building, keep going.", demo: true),
        Sender(name: "Kenji", city: "Osaka", x: "kenji_demo", wish: "a quiet morning with good coffee and zero notifications", demo: true),
        Sender(name: "Maya", city: "Bengaluru", x: "maya_demo", instagram: "maya.demo", wish: "to land the design job I've been dreaming about",
               note: "Rooting for you, stranger.", demo: true),
        Sender(name: "Sofia", city: "Lisbon", instagram: "sofia.demo", wish: "for my little brother's surgery to go well",
               note: "Sending you a little luck too.", demo: true),
        Sender(name: "Omar", city: "Cairo", x: "omar_demo", wish: "to see real snow for the first time", demo: true),
        Sender(name: "Priya", city: "Toronto", instagram: "priya.demo", wish: "one long weekend with all my college friends again",
               note: "Call someone you miss today.", demo: true),
        Sender(name: "Lucas", city: "São Paulo", x: "lucas_demo", wish: "to learn the piano before I turn 30", demo: true),
        Sender(name: "Hana", city: "Seoul", instagram: "hana.demo", wish: "that everyone lonely this December finds someone to talk to",
               note: "You're not alone by the fire.", demo: true),
        Sender(name: "Ethan", city: "Dublin", x: "ethan_demo", instagram: "ethan.demo", wish: "to ship my first app before New Year", demo: true),
    ]

    static func people() -> [Sender] {
        if let data = try? Data(contentsOf: poolFile),
           let real = try? JSONDecoder().decode([Sender].self, from: data), !real.isEmpty {
            return real
        }
        return demo
    }

    /// Next person, without repeats until everyone has been seen once.
    static func next() -> Sender {
        let all = people()
        let d = UserDefaults.standard
        var bag = d.array(forKey: "senderBag") as? [Int] ?? []
        if bag.isEmpty || bag.contains(where: { $0 >= all.count }) { bag = Array(0..<all.count).shuffled() }
        let i = bag.removeLast()
        d.set(bag, forKey: "senderBag")
        return all[i]
    }
}
