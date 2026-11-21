import Foundation

enum SpeechText {
    static let numbers: [String: String] = [
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five", "6": "six",
        "7": "seven", "8": "eight", "9": "nine", "10": "ten", "11": "eleven", "12": "twelve",
    ]

    static let homophones: [String: String] = [
        "sum": "some", "piece": "peace", "whine": "wine", "whale": "wail", "vale": "veil",
        "write": "right", "rite": "right", "beet": "beat", "doe": "dough", "board": "bored",
        "sync": "sink", "sewn": "sown", "doc": "dock", "batt": "bat", "wright": "right",
        "sox": "socks", "tee": "tea", "peak": "peek", "weak": "week", "meat": "meet",
        "hoard": "horde", "herd": "heard", "warn": "worn", "there": "their", "theyre": "their",
        "to": "two", "too": "two", "for": "four", "ate": "eight", "won": "one", "no": "know",
        "hear": "here", "hole": "whole", "witch": "which", "whether": "weather", "wear": "where",
        "seas": "sees", "seize": "sees", "feat": "feet", "heal": "heel", "sea": "see", "zee": "z",
    ]

    struct Word: Equatable {
        let display: String
        let key: String
    }

    static func words(_ text: String) -> [Word] {
        var out: [Word] = []
        var display = ""
        func flush() {
            let letters = display.lowercased().filter { $0.isLetter || $0.isNumber }
            if !letters.isEmpty { out.append(Word(display: display, key: canonical(numbers[letters] ?? letters))) }
            display = ""
        }
        for character in text {
            if character.isLetter || character.isNumber || character == "'" || character == "’" {
                display.append(character)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    static func tokens(_ text: String) -> [String] { words(text).map(\.key) }

    static func canonical(_ token: String) -> String { homophones[token] ?? token }
}

public struct DrillTarget: Codable, Equatable, Sendable {
    public let word: String
    public let rivals: [String]
    public let category: SoundCategory

    public init(word: String, rivals: [String] = [], category: SoundCategory) {
        self.word = word
        self.rivals = rivals
        self.category = category
    }
}

public struct DrillItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let text: String
    public let targets: [DrillTarget]
    public let note: String?

    public init(id: String, text: String, targets: [DrillTarget] = [], note: String? = nil) {
        self.id = id
        self.text = text
        self.targets = targets
        self.note = note
    }
}

public struct DrillSession: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: SoundCategory?
    public let language: String
    public let items: [DrillItem]

    public init(id: String, title: String, category: SoundCategory?, language: String, items: [DrillItem]) {
        self.id = id
        self.title = title
        self.category = category
        self.language = language
        self.items = items
    }
}

public enum TokenState: Equatable, Sendable {
    case pending
    case heard
    case slip(String)
    case other(String)
    case missed
}

public struct DrillToken: Equatable, Sendable {
    public let text: String
    public let item: Int
    public let state: TokenState
    public let tentative: Bool
    public let category: SoundCategory?

    public var isTarget: Bool { category != nil }
}

public struct DrillProgress: Equatable, Sendable {
    public let tokens: [DrillToken]
    public let currentItem: Int?
    public let itemsRead: Int
    public let items: Int

    public var targetsScored: Int {
        tokens.filter { $0.isTarget && !$0.tentative && $0.state != .pending && $0.state != .missed }.count
    }

    public var targetsHeard: Int {
        tokens.filter { $0.isTarget && !$0.tentative && $0.state == .heard }.count
    }
}

public struct CategoryScore: Codable, Equatable, Sendable {
    public var scored = 0
    public var correct = 0

    public var accuracy: Double? { scored > 0 ? Double(correct) / Double(scored) : nil }
}

public struct DrillMiss: Codable, Equatable, Sendable {
    public let word: String
    public let heardAs: String?
    public let category: SoundCategory
    public let isSlip: Bool
}

public struct DrillOutcome: Codable, Equatable, Sendable {
    public var items = 0
    public var itemsRead = 0
    public var words = 0
    public var wordsHeard = 0
    public var targets = 0
    public var targetsHeard = 0
    public var byCategory: [SoundCategory: CategoryScore] = [:]
    public var misses: [DrillMiss] = []
    public var correctWords: [String] = []

    public var wordAccuracy: Double? { words > 0 ? Double(wordsHeard) / Double(words) : nil }
    public var targetAccuracy: Double? { targets > 0 ? Double(targetsHeard) / Double(targets) : nil }
}

struct DrillMatcher {
    static let skipCost = 1.0
    static let extraCost = 1.0
    static let rivalCost = 0.25
    static let otherCost = 1.0
    static let affinityDiscount = 0.3

    struct Expected {
        let display: String
        let key: String
        let item: Int
        let category: SoundCategory?
        let rivals: Set<String>
    }

    let expected: [Expected]
    let itemCount: Int

    init(items: [DrillItem]) {
        var all: [Expected] = []
        for (index, item) in items.enumerated() {
            var open = item.targets
            for word in SpeechText.words(item.text) {
                let match = open.firstIndex { SpeechText.canonical(SpeechText.tokens($0.word).first ?? "") == word.key }
                let target = match.map { open.remove(at: $0) }
                let rivals = Set((target?.rivals ?? []).flatMap(SpeechText.tokens))
                all.append(Expected(display: word.display, key: word.key, item: index, category: target?.category, rivals: rivals))
            }
        }
        expected = all
        itemCount = items.count
    }

    static func affinity(_ a: String, _ b: String) -> Double {
        let left = Array(a)
        let right = Array(b)
        let shortest = min(left.count, right.count)
        guard shortest > 0 else { return 0 }
        var prefix = 0
        while prefix < shortest, left[prefix] == right[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix, left[left.count - 1 - suffix] == right[right.count - 1 - suffix] { suffix += 1 }
        return Double(prefix + suffix) / Double(max(left.count, right.count))
    }

    private func judge(_ expected: Expected, _ heard: String) -> (cost: Double, state: TokenState) {
        if expected.key == heard { return (0, .heard) }
        if expected.rivals.contains(heard) { return (Self.rivalCost, .slip(heard)) }
        return (Self.otherCost - Self.affinityDiscount * Self.affinity(expected.key, heard), .other(heard))
    }

    func progress(final: String, hypothesis: String) -> DrillProgress {
        let settled = SpeechText.words(final)
        let heard = settled + SpeechText.words(hypothesis)
        let states = align(heard: heard, settledCount: settled.count)
        var tokens: [DrillToken] = []
        tokens.reserveCapacity(expected.count)
        for (index, entry) in expected.enumerated() {
            let aligned = index < states.count ? states[index] : (TokenState.pending, false)
            tokens.append(DrillToken(text: entry.display, item: entry.item, state: aligned.0, tentative: aligned.1, category: entry.category))
        }
        let pendingItems = Set(tokens.filter { $0.state == .pending || $0.tentative }.map(\.item))
        let current = (0..<itemCount).first { pendingItems.contains($0) }
        let read = (0..<itemCount).filter { !pendingItems.contains($0) }.count
        return DrillProgress(tokens: tokens, currentItem: current, itemsRead: read, items: itemCount)
    }

    private func align(heard: [SpeechText.Word], settledCount: Int) -> [(TokenState, Bool)] {
        let n = expected.count
        let m = heard.count
        guard n > 0, m > 0 else { return [] }
        let width = m + 1
        var cost = [Double](repeating: 0, count: (n + 1) * width)
        for j in 0...m { cost[j] = Double(j) * Self.extraCost }
        for i in 1...n {
            cost[i * width] = Double(i) * Self.skipCost
            for j in 1...m {
                let swap = cost[(i - 1) * width + j - 1] + judge(expected[i - 1], heard[j - 1].key).cost
                let skip = cost[(i - 1) * width + j] + Self.skipCost
                let extra = cost[i * width + j - 1] + Self.extraCost
                cost[i * width + j] = min(swap, skip, extra)
            }
        }
        var reached = 0
        var best = Double.infinity
        for i in 0...n where cost[i * width + m] <= best + 1e-9 {
            best = min(best, cost[i * width + m])
            reached = i
        }
        var states = [(TokenState, Bool)](repeating: (.pending, false), count: reached)
        var i = reached
        var j = m
        while i > 0 {
            let here = cost[i * width + j]
            if j > 0 {
                let verdict = judge(expected[i - 1], heard[j - 1].key)
                if abs(here - (cost[(i - 1) * width + j - 1] + verdict.cost)) < 1e-9 {
                    states[i - 1] = (verdict.state, j - 1 >= settledCount)
                    i -= 1
                    j -= 1
                    continue
                }
            }
            if abs(here - (cost[(i - 1) * width + j] + Self.skipCost)) < 1e-9 {
                states[i - 1] = (.missed, j >= settledCount)
                i -= 1
            } else {
                j -= 1
            }
        }
        return states
    }

    func outcome(final: String) -> DrillOutcome {
        let progress = progress(final: final, hypothesis: "")
        var outcome = DrillOutcome()
        outcome.items = itemCount
        outcome.itemsRead = progress.itemsRead
        for (index, token) in progress.tokens.enumerated() {
            guard token.state != .pending, token.state != .missed else { continue }
            outcome.words += 1
            if token.state == .heard { outcome.wordsHeard += 1 }
            guard let category = token.category else { continue }
            let key = expected[index].key
            outcome.targets += 1
            outcome.byCategory[category, default: CategoryScore()].scored += 1
            switch token.state {
            case .heard:
                outcome.targetsHeard += 1
                outcome.byCategory[category, default: CategoryScore()].correct += 1
                outcome.correctWords.append(key)
            case .slip(let heard):
                outcome.misses.append(DrillMiss(word: key, heardAs: heard, category: category, isSlip: true))
            case .other(let heard):
                outcome.misses.append(DrillMiss(word: key, heardAs: heard, category: category, isSlip: false))
            case .pending, .missed:
                break
            }
        }
        return outcome
    }
}

public struct PersonalDeck: Codable, Equatable, Sendable {
    public static let retireStreak = 3

    public struct Entry: Codable, Equatable, Sendable {
        public var category: SoundCategory
        public var heardAs: String?
        public var streak: Int
        public var lapses: Int
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    public var count: Int { entries.count }

    public mutating func record(_ outcome: DrillOutcome) {
        for miss in outcome.misses where miss.isSlip {
            var entry = entries[miss.word] ?? Entry(category: miss.category, heardAs: miss.heardAs, streak: 0, lapses: 0)
            entry.streak = 0
            entry.lapses += 1
            entry.heardAs = miss.heardAs
            entries[miss.word] = entry
        }
        for word in outcome.correctWords {
            guard var entry = entries[word] else { continue }
            entry.streak += 1
            entries[word] = entry.streak >= Self.retireStreak ? nil : entry
        }
    }

    public func due(_ category: SoundCategory? = nil, limit: Int = 12) -> [String] {
        entries
            .filter { category == nil || $0.value.category == category }
            .sorted { a, b in
                if a.value.lapses != b.value.lapses { return a.value.lapses > b.value.lapses }
                if a.value.streak != b.value.streak { return a.value.streak < b.value.streak }
                return a.key < b.key
            }
            .prefix(limit)
            .map(\.key)
    }
}
