import Foundation

public enum SoundCategory: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case th
    case wv
    case finalVoicing
    case shortA
    case longShortI
    case workWalk
    case cutCat
    case jch
    case sz
    case twister

    public var title: String {
        switch self {
        case .th: return "th"
        case .wv: return "w and v"
        case .finalVoicing: return "Voiced endings"
        case .shortA: return "bad and bed"
        case .longShortI: return "ship and sheep"
        case .workWalk: return "work and walk"
        case .cutCat: return "cut, cat, cot"
        case .jch: return "j and ch"
        case .sz: return "s and z"
        case .twister: return "Tongue twisters"
        }
    }

    public var tip: String {
        switch self {
        case .th: return "Tongue tip between the teeth, let air pass over it. No hiss: a hiss means the tongue is behind the teeth."
        case .wv: return "For w, round both lips as for \"oo\" and keep the teeth off the lip. For v, the top teeth touch the lower lip."
        case .finalVoicing: return "Keep the voice on through the last sound and stretch the vowel before it: \"baaad\", not \"bat\"."
        case .shortA: return "For the a in \"bad\", drop the jaw further than for the e in \"bed\"."
        case .longShortI: return "\"Sheep\" is long and tense with spread lips, \"ship\" is short and relaxed."
        case .workWalk: return "\"Work\" has a neutral, central vowel with relaxed lips. \"Walk\" is rounded and further back."
        case .cutCat: return "\"Cut\" is short and central, \"cat\" is front with an open jaw, \"cot\" is back and open."
        case .jch: return "j starts with voice: feel the throat buzz from the first moment. ch has none."
        case .sz: return "At the start of an English word, s has no voice: \"so\", not \"zo\". Keep z for words spelled with z."
        case .twister: return "Start slow and exaggerate every consonant. Speed comes last."
        }
    }

    public var isAccent: Bool { self != .twister }
}

public struct AccentSlip: Codable, Equatable, Sendable {
    public let word: String
    public let heardAs: String?
    public let category: SoundCategory
    public let t: Double

    public init(word: String, heardAs: String?, category: SoundCategory, t: Double) {
        self.word = word
        self.heardAs = heardAs
        self.category = category
        self.t = t
    }
}

enum AccentLexicon {
    static let thPronouncedAsT: Set<String> = ["thomas", "thai", "thailand", "thames", "thyme", "theresa", "thompson"]
    static let sibilantEndings = ["s", "z", "x", "ce", "se", "ze", "sh", "ch", "ge"]

    static func startsWithTh(_ word: String) -> Bool {
        word.count >= 3 && word.hasPrefix("th") && !thPronouncedAsT.contains(word)
    }

    static func endsInSibilant(_ word: String) -> Bool {
        sibilantEndings.contains { word.hasSuffix($0) }
    }
}

struct FrameHistory {
    static let retained = 4500

    private var frames: [FrameAnalysis] = []
    private var head = 0

    mutating func append(_ frame: FrameAnalysis) {
        frames.append(frame)
        if frames.count - head > Self.retained { head = frames.count - Self.retained }
        if head > 4096 {
            frames.removeFirst(head)
            head = 0
        }
    }

    func slice(from start: Double, to end: Double, frameSeconds: Double) -> ArraySlice<FrameAnalysis>? {
        guard head < frames.count, end >= start else { return nil }
        let first = frames[head]
        let last = frames[frames.count - 1]
        guard start >= first.t - frameSeconds, end <= last.t + 1e-9 else { return nil }
        let lower = head + max(0, Int(((start - first.t) / frameSeconds).rounded(.up)))
        let upper = head + min(frames.count - head - 1, Int(((end - first.t) / frameSeconds).rounded(.down)))
        guard lower <= upper else { return nil }
        return frames[lower...upper]
    }
}

struct AccentMonitor {
    static let windowBefore = 0.06
    static let windowAfter = 0.12
    static let sustainFrames = 4
    static let belowOwnSibilantDB = 8.0
    static let belowWordPeakDB = 26.0
    static let minimumOwnFrames = 300
    static let minimumSibilantSpreadDB = 8.0
    static let minimumOwnFramesInWord = 3
    static let window = 10
    static let minimumScored = 5
    static let threshold = 0.3
    static let refractory = 60.0

    private var highLevels = LevelHistogram()
    private var recent: [Bool] = []
    private var lastTrigger = -Double.infinity
    private var scoredAtTrigger = 0
    private(set) var scored = 0
    private(set) var slips = 0
    private(set) var unscored = 0

    mutating func observe(_ frame: FrameAnalysis) {
        guard frame.isOwn else { return }
        highLevels.add(frame.highDB)
    }

    var sibilantDB: Double? {
        guard highLevels.count >= Self.minimumOwnFrames,
              let strong = highLevels.percentile(0.95), let typical = highLevels.percentile(0.5),
              strong - typical >= Self.minimumSibilantSpreadDB else { return nil }
        return strong
    }

    var rate: Double? {
        guard !recent.isEmpty else { return nil }
        return Double(recent.filter { $0 }.count) / Double(recent.count)
    }

    mutating func check(_ line: CoachLine, history: FrameHistory, frameSeconds: Double) -> [AccentSlip] {
        guard line.isOwn, !line.words.isEmpty else { return [] }
        let sibilant = sibilantDB
        var found: [AccentSlip] = []
        var previous: String?
        for word in line.words {
            guard let key = SpeechText.tokens(word.text).first else { continue }
            let before = previous
            previous = key
            guard AccentLexicon.startsWithTh(key) else { continue }
            guard let sibilant, !(before.map(AccentLexicon.endsInSibilant) ?? false),
                  let onset = history.slice(from: word.start - Self.windowBefore, to: word.start + Self.windowAfter, frameSeconds: frameSeconds),
                  let body = history.slice(from: word.start, to: max(word.end, word.start + Self.windowAfter), frameSeconds: frameSeconds),
                  !onset.contains(where: { $0.gate == .them || $0.gate == .overlap || $0.gate == .unknown }),
                  body.filter(\.isOwn).count >= Self.minimumOwnFramesInWord,
                  let peak = body.map(\.micDB).max() else {
                unscored += 1
                continue
            }
            let floor = max(sibilant - Self.belowOwnSibilantDB, peak - Self.belowWordPeakDB)
            var run = 0
            var longest = 0
            for frame in onset {
                run = frame.highDB >= floor ? run + 1 : 0
                longest = max(longest, run)
            }
            let slipped = longest >= Self.sustainFrames
            scored += 1
            recent.append(slipped)
            if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
            if slipped {
                slips += 1
                found.append(AccentSlip(word: key, heardAs: nil, category: .th, t: word.start))
            }
        }
        return found
    }

    mutating func shouldTrigger(at t: Double) -> Bool {
        guard scored > scoredAtTrigger, recent.count >= Self.minimumScored, let rate, rate >= Self.threshold,
              t - lastTrigger >= Self.refractory else { return false }
        lastTrigger = t
        scoredAtTrigger = scored
        return true
    }

    func sample() -> [String: Double] {
        var values: [String: Double] = ["thWords": Double(scored), "thSlips": Double(slips), "unscored": Double(unscored)]
        if let rate { values["rate"] = rate }
        if let sibilantDB { values["sibilantDB"] = sibilantDB }
        return values
    }
}
