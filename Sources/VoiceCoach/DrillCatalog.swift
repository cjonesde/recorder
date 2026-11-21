import Foundation

public struct SoundPair: Equatable, Sendable {
    public let target: String
    public let rival: String

    public init(_ target: String, _ rival: String) {
        self.target = target
        self.rival = rival
    }
}

public enum DrillCatalog {
    public static let accentCategories: [SoundCategory] = [.th, .wv, .finalVoicing, .shortA, .longShortI, .workWalk, .cutCat, .jch, .sz]

    public static let pairs: [SoundCategory: [SoundPair]] = [
        .th: [
            SoundPair("think", "sink"), SoundPair("thing", "sing"), SoundPair("thick", "sick"),
            SoundPair("three", "tree"), SoundPair("thin", "tin"), SoundPair("thank", "tank"),
            SoundPair("path", "pass"), SoundPair("mouth", "mouse"), SoundPair("math", "mass"),
            SoundPair("faith", "face"), SoundPair("worth", "worse"), SoundPair("tenth", "tense"),
            SoundPair("both", "boat"), SoundPair("then", "den"), SoundPair("they", "day"),
            SoundPair("those", "doze"), SoundPair("breathe", "breeze"),
        ],
        .wv: [
            SoundPair("wine", "vine"), SoundPair("west", "vest"), SoundPair("wet", "vet"),
            SoundPair("wail", "veil"), SoundPair("worse", "verse"), SoundPair("wow", "vow"),
            SoundPair("went", "vent"), SoundPair("while", "vile"), SoundPair("wheel", "veal"),
            SoundPair("wiper", "viper"),
        ],
        .finalVoicing: [
            SoundPair("bad", "bat"), SoundPair("bed", "bet"), SoundPair("bag", "back"),
            SoundPair("dog", "dock"), SoundPair("cab", "cap"), SoundPair("robe", "rope"),
            SoundPair("ride", "right"), SoundPair("eyes", "ice"), SoundPair("peas", "peace"),
            SoundPair("prize", "price"), SoundPair("leave", "leaf"), SoundPair("save", "safe"),
            SoundPair("have", "half"), SoundPair("knees", "niece"), SoundPair("raise", "race"),
            SoundPair("plays", "place"), SoundPair("feed", "feet"), SoundPair("code", "coat"),
            SoundPair("pig", "pick"),
        ],
        .shortA: [
            SoundPair("bad", "bed"), SoundPair("man", "men"), SoundPair("pan", "pen"),
            SoundPair("sad", "said"), SoundPair("had", "head"), SoundPair("bag", "beg"),
            SoundPair("land", "lend"), SoundPair("sat", "set"), SoundPair("mat", "met"),
            SoundPair("gas", "guess"),
        ],
        .longShortI: [
            SoundPair("sheep", "ship"), SoundPair("leave", "live"), SoundPair("feet", "fit"),
            SoundPair("seat", "sit"), SoundPair("heat", "hit"), SoundPair("sleep", "slip"),
            SoundPair("cheap", "chip"), SoundPair("beat", "bit"),
        ],
        .workWalk: [
            SoundPair("work", "walk"), SoundPair("word", "ward"), SoundPair("bird", "bored"),
            SoundPair("shirt", "short"), SoundPair("turn", "torn"), SoundPair("heard", "horde"),
            SoundPair("firm", "form"), SoundPair("curse", "course"),
        ],
        .cutCat: [
            SoundPair("cut", "cat"), SoundPair("luck", "lack"), SoundPair("but", "bat"),
            SoundPair("cup", "cap"), SoundPair("run", "ran"), SoundPair("much", "match"),
            SoundPair("fun", "fan"), SoundPair("truck", "track"),
        ],
        .jch: [
            SoundPair("job", "chop"), SoundPair("jeep", "cheap"), SoundPair("gin", "chin"),
            SoundPair("joke", "choke"), SoundPair("badge", "batch"), SoundPair("ridge", "rich"),
            SoundPair("jest", "chest"), SoundPair("jane", "chain"),
        ],
        .sz: [
            SoundPair("sip", "zip"), SoundPair("sue", "zoo"), SoundPair("seal", "zeal"),
            SoundPair("sink", "zinc"), SoundPair("sown", "zone"), SoundPair("said", "zed"),
        ],
    ]

    public static let sentences: [SoundCategory: [String]] = [
        .th: [
            "I think the third theory is worth a thorough thought.",
            "Three thousand things happened on Thursday.",
            "Thanks for the method, both of them work.",
        ],
        .wv: [
            "We value what works well in a very volatile week.",
            "Why would we wait for a vague vision of the world?",
        ],
        .finalVoicing: [
            "The dogs have five big bags of food.",
            "Please save these files and leave the pages as they are.",
        ],
        .shortA: [
            "The man had a bad plan and a black bag.",
            "Ten men sent the cash back to the bank.",
        ],
        .longShortI: [
            "Please keep these six big ships in the deep sea.",
        ],
        .workWalk: [
            "Her first word at work was short and firm.",
        ],
        .cutCat: [
            "The cat sat on a rug in the sun and had some lunch.",
        ],
        .jch: [
            "Jane chose a cheap jeep for her job in Germany.",
        ],
        .sz: [
            "So, Sam said the same thing on Sunday.",
        ],
    ]

    public static let twisters: [String: [String]] = [
        "en": [
            "Red lorry, yellow lorry.",
            "She sells seashells by the seashore.",
            "A proper copper coffee pot.",
            "Six thick thistle sticks.",
            "Eleven benevolent elephants.",
            "Peter Piper picked a peck of pickled peppers.",
            "Three free throws.",
            "Which wristwatches are Swiss wristwatches?",
        ],
        "de": [
            "Fischers Fritz fischt frische Fische.",
            "Blaukraut bleibt Blaukraut und Brautkleid bleibt Brautkleid.",
            "Zwischen zwei Zwetschgenzweigen zwitschern zwei Schwalben.",
            "Zehn zahme Ziegen zogen zehn Zentner Zucker zum Zoo.",
            "Der Whiskymixer mixt den Whisky mit dem Whiskymixer.",
            "Es klapperten die Klapperschlangen, bis ihre Klappern schlapper klangen.",
        ],
    ]

    public static let voiceCheckPassage: [String: String] = [
        "en": "Every morning I walk past the same small bakery on my way to the station. The smell of fresh bread fills the street, and six or seven people are usually waiting outside. I always say I should stop and buy something, but the train never waits, so I keep walking and promise myself: tomorrow.",
        "de": "Jeden Morgen gehe ich auf dem Weg zum Bahnhof an derselben kleinen Bäckerei vorbei. Der Duft von frischem Brot liegt in der Straße, und meistens warten schon sechs oder sieben Leute davor. Ich nehme mir jedes Mal vor, etwas zu kaufen, aber der Zug wartet nicht, also gehe ich weiter und verspreche mir: morgen.",
    ]

    static func languageKey(_ language: String) -> String {
        let key = String(language.prefix(2)).lowercased()
        return twisters[key] == nil ? "en" : key
    }

    public static func pairSession(_ category: SoundCategory, due: [String] = [], count: Int = 6, random: inout some RandomNumberGenerator) -> DrillSession? {
        guard let all = pairs[category], !all.isEmpty else { return nil }
        let dueKeys = Set(due.map(SpeechText.canonical))
        var first = all.filter { dueKeys.contains(SpeechText.canonical($0.target)) || dueKeys.contains(SpeechText.canonical($0.rival)) }
        var rest = all.filter { !first.contains($0) }
        first.shuffle(using: &random)
        rest.shuffle(using: &random)
        var items: [DrillItem] = []
        for (index, pair) in (first + rest).prefix(count).enumerated() {
            let targets = [
                DrillTarget(word: pair.target, rivals: [pair.rival], category: category),
                DrillTarget(word: pair.rival, rivals: [pair.target], category: category),
            ]
            let flipped = Bool.random(using: &random)
            let lead = flipped ? pair.rival : pair.target
            let follow = flipped ? pair.target : pair.rival
            items.append(DrillItem(id: "\(category.rawValue)-\(index)-words", text: "\(lead.capitalized). \(follow.capitalized).", targets: targets))
            items.append(DrillItem(id: "\(category.rawValue)-\(index)-contrast", text: "I said \(follow), not \(lead).", targets: targets))
        }
        let vocabulary = Set(all.flatMap { [SpeechText.canonical($0.target), SpeechText.canonical($0.rival)] })
        for (index, sentence) in (sentences[category] ?? []).enumerated() {
            var seen = Set<String>()
            let targets = SpeechText.words(sentence).compactMap { word -> DrillTarget? in
                let relevant = vocabulary.contains(word.key) || (category == .th && AccentLexicon.startsWithTh(word.key))
                guard relevant, seen.insert(word.key).inserted else { return nil }
                return DrillTarget(word: word.key, category: category)
            }
            items.append(DrillItem(id: "\(category.rawValue)-sentence-\(index)", text: sentence, targets: targets))
        }
        return DrillSession(id: "pairs-\(category.rawValue)", title: category.title, category: category, language: "en", items: items)
    }

    public static func twisterSession(language: String) -> DrillSession {
        let key = languageKey(language)
        var items: [DrillItem] = []
        for (index, line) in (twisters[key] ?? []).enumerated() {
            items.append(DrillItem(id: "twister-\(index)-slow", text: line, note: "Slow, every consonant exaggerated"))
            items.append(DrillItem(id: "twister-\(index)-pace", text: line, note: "At speaking pace, just as clear"))
        }
        return DrillSession(id: "twisters-\(key)", title: SoundCategory.twister.title, category: .twister, language: key, items: items)
    }

    public static func scriptSession(text: String, language: String, id: String = "script", title: String = "Your script") -> DrillSession {
        let sentences = text
            .split(whereSeparator: { ".!?…\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains(where: \.isLetter) }
        let items = sentences.enumerated().map { DrillItem(id: "\(id)-\($0.offset)", text: $0.element) }
        return DrillSession(id: id, title: title, category: nil, language: String(language.prefix(2)).lowercased(), items: items)
    }

    public static func voiceCheckSession(language: String) -> DrillSession {
        let key = languageKey(language)
        return scriptSession(text: voiceCheckPassage[key] ?? "", language: key, id: "voice-check", title: "Voice check")
    }
}
