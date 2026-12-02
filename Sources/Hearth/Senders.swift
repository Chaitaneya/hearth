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
    /// The circle this gift came from. Handles are only ever shown for circle gifts;
    /// strangers in The Big Fire stay anonymous (first name, place, wish).
    var circle: String? = nil

    var showsHandles: Bool { circle != nil }

    static func clean(_ handle: String?) -> String? {
        guard let h = handle?.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")),
              !h.isEmpty else { return nil }
        let ok = h.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "." }
        return ok ? h : nil
    }

    var xURL: URL? { Sender.clean(x).flatMap { URL(string: "https://x.com/\($0)") } }
    var instagramURL: URL? { Sender.clean(instagram).flatMap { URL(string: "https://www.instagram.com/\($0)/") } }
    var bestHandle: String? {
        guard showsHandles else { return nil }
        return Sender.clean(x).map { "@\($0)" } ?? Sender.clean(instagram).map { "@\($0)" }
    }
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
        Sender(name: "Aarav", city: "Pune", wish: "that my grandmother's garden blooms again this spring",
               note: "Hope your fire stays warm tonight.", demo: true),
        Sender(name: "Lena", city: "Berlin", wish: "to finally finish the novel I started in 2019",
               note: "Whatever you're building, keep going.", demo: true),
        Sender(name: "Kenji", city: "Osaka", wish: "a quiet morning with good coffee and zero notifications", demo: true),
        Sender(name: "Maya", city: "Bengaluru", wish: "to land the design job I've been dreaming about",
               note: "Rooting for you, stranger.", demo: true),
        Sender(name: "Sofia", city: "Lisbon", wish: "for my little brother's surgery to go well",
               note: "Sending you a little luck too.", demo: true),
        Sender(name: "Omar", city: "Cairo", wish: "to see real snow for the first time", demo: true),
        Sender(name: "Priya", city: "Toronto", wish: "one long weekend with all my college friends again",
               note: "Call someone you miss today.", demo: true),
        Sender(name: "Lucas", city: "São Paulo", wish: "to learn the piano before I turn 30", demo: true),
        Sender(name: "Hana", city: "Seoul", wish: "that everyone lonely this December finds someone to talk to",
               note: "You're not alone by the fire.", demo: true),
        Sender(name: "Ethan", city: "Dublin", wish: "to ship my first app before New Year", demo: true),
    ]

    static func people() -> [Sender] {
        if let data = try? Data(contentsOf: poolFile),
           let real = try? JSONDecoder().decode([Sender].self, from: data), !real.isEmpty {
            // Defence in depth: strangers never carry handles, even if the file says otherwise.
            return real.map { var p = $0; if p.circle == nil { p.x = nil; p.instagram = nil }; return p }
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
