import Foundation

struct Note {
    var title: String
    var text: String
    var signature: String?
    var sender: Sender? = nil
}

/// Short, original, cozy notes. A shuffle-bag guarantees no repeats until every
/// note has been seen once.
@MainActor
enum Quotes {
    static let common: [String] = [
        "Rest is not a reward. It's part of the work.",
        "You don't have to finish everything today. Just the next small thing.",
        "Some days the bravest thing is a nap.",
        "The fire doesn't rush, and it still warms the whole room.",
        "Be the kind of warm people come back to.",
        "You can be a work in progress and a gift at the same time.",
        "Small lights still count.",
        "Today: drink water, be kind, close one tab.",
        "Your future self says thanks for the sleep.",
        "Not every season is for blooming. Some are for resting.",
        "The cat has no plans today. Consider it a role model.",
        "Good things are on their way. Some of them are already here.",
        "Slow progress is still progress. Ask any snowfall.",
        "Somebody is glad you exist. Probably several somebodies.",
        "Be gentle with yourself. You're doing better than you think.",
        "Wonder is free. Collect as much as you can.",
        "The best gifts don't fit in boxes: time, attention, a warm hello.",
        "Make one thing today that didn't exist yesterday.",
        "Call someone you miss. They probably miss you too.",
        "Cozy is a skill. Practice it.",
        "If it still bugs you in a week, fix it. If not, let it go.",
        "Every expert was once a beginner with a messy desk.",
        "A good day can start at any hour.",
        "Leave things a little better than you found them, people included.",
        "Plot twist: you were the magic all along.",
        "Shipped beats perfect. Santa ships every year.",
        "You can't pour from an empty mug. Refill it.",
        "Your pace is the right pace.",
        "Tiny habits, big snowballs.",
        "The world needs more of whatever makes you lose track of time.",
        "Kindness costs nothing and pays back absurdly well.",
        "Let today be a little lighter than yesterday.",
        "Done is a beautiful word. Say it often.",
        "There's always room by the fire for you.",
        "Look up from the screen for a minute. The sky is doing something.",
        "Be curious, not anxious.",
        "Someone out there is learning from the thing you think is ordinary.",
        "Courage is just fear that remembered its scarf.",
        "Even the moon takes nights off.",
        "Hard things get softer when you share them.",
        "Rest, then rise.",
        "This moment is a present. Literally, you just opened it.",
        "Notice three good things before lunch.",
        "Your best work comes after your best sleep.",
        "Say yes to the walk, the cocoa, the long phone call.",
        "Joy is an inside job, but snacks help.",
        "Big dreams start as small notes.",
        "It's okay to log off.",
        "You are someone's favourite notification.",
        "Warm hands, warm heart, warm code.",
        "Every bug you fix makes you a little wiser.",
        "Celebrate tiny wins loudly.",
        "Good morning. The cat kept the fire going all night.",
        "There is no wrong time to start over.",
        "Enough is a lovely place to live.",
        "Be the reason someone smiles at their screen today.",
        "Snow never apologises for slowing everything down.",
        "Quiet is a kind of music too.",
        "Bring your own sunshine. Share the extra.",
        "Make it simple. Then make it lovely.",
        "One cup of cocoa fixes a surprising number of things.",
        "You've made it through every hard day so far. That's a perfect record.",
        "Unclench your jaw. Drop your shoulders. There.",
        "Being kind to yourself is not being lazy.",
        "The world is softer when you are.",
    ]

    static let rare: [String] = [
        "Whatever you're carrying, you don't have to carry it alone. Even Santa has reindeer.",
        "This year you grew in ways nobody saw. I saw.",
        "Your name is on the nice list. In pen.",
        "A secret: the cat chose you. Cats don't do that lightly.",
        "You were the warmest thing in someone's year.",
        "The best isn't behind you. It's wrapped and waiting.",
        "Make a wish. This one's on the house.",
        "You are proof that gentle people can be strong.",
        "Somewhere, someone tells a story about you and smiles.",
        "The thing you're nervous about? You're more ready than you think.",
    ]

    static func letter(slept: Double) -> String {
        let t = Holiday.sleepText(slept)
        let letters = [
            "You slept \(t). I tiptoed past the cat (asleep, obviously) to leave this. Keep being kind. It shows from up here.",
            "While you were away for \(t), the fire stayed lit and the cat guarded your desk. You've had a big year. Rest counts.",
            "I checked the list twice. You're on it. Sleeping \(t) is very nice-list behaviour.",
            "The reindeer asked me to stop at your Mac specifically. They don't do that for everyone. Have a soft, bright day.",
        ]
        return letters[Int.random(in: 0..<letters.count)]
    }

    private static func draw(_ count: Int, bag: inout [Int]) -> Int {
        if bag.isEmpty { bag = Array(0..<count).shuffled() }
        return bag.removeLast()
    }

    static func note(for gift: Gift) -> Note {
        if let p = gift.sender {
            if let circle = p.circle {
                return Note(title: "FROM \(circle.uppercased())", text: p.wish, sender: p)
            }
            return Note(title: gift.rarity == .rare ? "✦ A GOLDEN GIFT FROM A STRANGER" : "A GIFT FROM A STRANGER", text: p.wish, sender: p)
        }
        let s = Store.shared
        switch gift.rarity {
        case .common:
            var bag = s.quoteBag
            let i = draw(common.count, bag: &bag)
            s.quoteBag = bag
            return Note(title: "A GIFT FROM SANTA", text: common[i])
        case .rare:
            var bag = s.rareBag
            let i = draw(rare.count, bag: &bag)
            s.rareBag = bag
            return Note(title: "✦ A RARE GOLDEN GIFT", text: rare[i])
        case .legendary:
            return Note(title: "A LETTER FROM SANTA", text: letter(slept: gift.sleptSeconds), signature: "— S.")
        }
    }
}
