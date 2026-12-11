import Foundation

public enum TrainingMeasure: String, Codable, CaseIterable, Sendable, CodingKeyRepresentable {
    case pace
    case energy
    case clarity
    case melody
    case pauses
    case endings
    case trailing
    case soStarts
    case accent

    public var title: String {
        switch self {
        case .pace: return "Pace"
        case .energy: return "Energy"
        case .clarity: return "Clarity"
        case .melody: return "Melody"
        case .pauses: return "Pauses"
        case .endings: return "Endings"
        case .trailing: return "Last words"
        case .soStarts: return "Starts"
        case .accent: return "th"
        }
    }

    public var explanation: String {
        switch self {
        case .pace: return "Syllables per second against your own usual pace."
        case .energy: return "Your speaking level against your own usual level."
        case .clarity: return "How far syllables stand apart and how strong your consonants are."
        case .melody: return "How far your pitch moves, in semitones."
        case .pauses: return "Seconds you have been talking without a half-second break."
        case .endings: return "Share of recent statements that ended on a rising pitch."
        case .trailing: return "Share of recent sentences whose last words dropped away."
        case .soStarts: return "Share of recent sentences that started with \"so\"."
        case .accent: return "Share of recent th words that came out with a hiss."
        }
    }

    var scale: Double {
        switch self {
        case .pace: return 0.15
        case .energy, .clarity, .endings, .trailing, .soStarts, .accent: return 0.25
        case .melody: return 3
        case .pauses: return 5
        }
    }
}

public struct TargetBand: Codable, Equatable, Sendable {
    public var low: Double?
    public var high: Double?

    public init(low: Double? = nil, high: Double? = nil) {
        self.low = low
        self.high = high
    }

    public func contains(_ value: Double) -> Bool {
        if let low, value < low { return false }
        if let high, value > high { return false }
        return true
    }
}

public enum TrainingCue: String, Codable, CaseIterable, Sendable {
    case slower
    case faster
    case moreEnergy
    case articulate
    case varyPitch
    case pause
    case landEndings
    case finishStrong
    case dropSo
    case th

    public var headline: String {
        switch self {
        case .slower: return "Slower"
        case .faster: return "Pick up the pace"
        case .moreEnergy: return "More energy"
        case .articulate: return "Crisp consonants"
        case .varyPitch: return "Move your pitch"
        case .pause: return "Pause"
        case .landEndings: return "Land the sentence"
        case .finishStrong: return "Carry the last word"
        case .dropSo: return "Start without \"so\""
        case .th: return "th: tongue between the teeth"
        }
    }

    public var detail: String {
        switch self {
        case .slower: return "Finish the word before you start the next one."
        case .faster: return "Keep the thought moving."
        case .moreEnergy: return "Speak to the back of the room."
        case .articulate: return "Open your mouth wider and hit the consonants."
        case .varyPitch: return "Lift the word that matters, drop at the full stop."
        case .pause: return "Full stop. Breathe. Then the next thought."
        case .landEndings: return "Voice down at the end of a statement."
        case .finishStrong: return "Keep the air going to the last syllable."
        case .dropSo: return "Begin with the subject of the sentence."
        case .th: return "No hiss. Let the air pass over the tongue tip."
        }
    }

    static func cue(for measure: TrainingMeasure, above: Bool) -> TrainingCue? {
        switch (measure, above) {
        case (.pace, true): return .slower
        case (.pace, false): return .faster
        case (.energy, false): return .moreEnergy
        case (.clarity, false): return .articulate
        case (.melody, false): return .varyPitch
        case (.pauses, true): return .pause
        case (.endings, true): return .landEndings
        case (.trailing, true): return .finishStrong
        case (.soStarts, true): return .dropSo
        case (.accent, true): return .th
        default: return nil
        }
    }
}

public enum VoiceCheckStep: String, Codable, CaseIterable, Sendable {
    case normal
    case mumbled
    case crisp

    public var instruction: String {
        switch self {
        case .normal: return "Read the passage the way you normally speak in a call."
        case .mumbled: return "Read it again, mumbling on purpose: lazy lips, swallowed endings."
        case .crisp: return "Read it once more, over-articulated: every consonant sharp, as if dictating to someone hard of hearing."
        }
    }
}

public struct TrainingPlan: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case scenario
        case drill
        case voiceCheck
    }

    public var kind: Kind
    public var id: String
    public var title: String
    public var targets: [TrainingMeasure: TargetBand]
    public var focus: [TrainingMeasure]
    public var seconds: Double?
    public var drill: DrillSession?
    public var voiceCheck: VoiceCheckStep?
    public var blind: Bool

    public init(kind: Kind, id: String, title: String, targets: [TrainingMeasure: TargetBand] = [:], focus: [TrainingMeasure] = [], seconds: Double? = nil, drill: DrillSession? = nil, voiceCheck: VoiceCheckStep? = nil, blind: Bool = false) {
        self.kind = kind
        self.id = id
        self.title = title
        self.targets = targets
        self.focus = focus
        self.seconds = seconds
        self.drill = drill
        self.voiceCheck = voiceCheck
        self.blind = blind
    }

    public func focused(on measure: TrainingMeasure) -> TrainingPlan {
        var plan = self
        plan.focus = [measure]
        return plan
    }
}

public struct MeasureReading: Equatable, Sendable {
    public var value: Double?
    public var band: TargetBand?
    public var inBand: Bool?
    public var score: Double?

    public init(value: Double? = nil, band: TargetBand? = nil, inBand: Bool? = nil, score: Double? = nil) {
        self.value = value
        self.band = band
        self.inBand = inBand
        self.score = score
    }
}

public struct RibbonPoint: Equatable, Sendable {
    public let t: Double
    public let semitone: Double?
    public let level: Double
}

public struct EndingMark: Equatable, Sendable {
    public enum Shape: String, Sendable {
        case fall
        case level
        case rise
        case unclear
    }

    public let shape: Shape
    public let trailing: Bool
}

public struct TrainingSnapshot: Equatable, Sendable {
    public var elapsed = 0.0
    public var ownSeconds = 0.0
    public var speaking = false
    public var gate = GateState.silence
    public var readings: [TrainingMeasure: MeasureReading] = [:]
    public var cue: TrainingCue?
    public var endings: [EndingMark] = []
    public var ribbon: [RibbonPoint] = []
    public var centerSemitone: Double?
    public var drill: DrillProgress?
    public var slips: [AccentSlip] = []
    public var usesDefaultPace = false

    public init() {}
}

public struct MeasureScore: Codable, Equatable, Sendable {
    public var median: Double?
    public var score: Double?
    public var band: TargetBand?
    public var seconds: Int
}

public struct TrainingResult: Codable, Equatable, Sendable {
    public var plan: TrainingPlan
    public var language: String
    public var seconds: Double
    public var ownSeconds: Double
    public var measures: [TrainingMeasure: MeasureScore]
    public var score: Double?
    public var nextFocus: TrainingMeasure?
    public var cues: [String: Int]
    public var slips: [AccentSlip]
    public var drill: DrillOutcome?
    public var articulationRate: Double?
    public var levelDB: Double?
    public var clarity: ClarityLevels?
    public var pitchSpanST: Double?
}

extension TrainingResult {
    public func cue(for measure: TrainingMeasure) -> TrainingCue? {
        guard let entry = measures[measure], let band = entry.band, let median = entry.median else { return nil }
        if let high = band.high, median > high { return TrainingCue.cue(for: measure, above: true) }
        if let low = band.low, median < low { return TrainingCue.cue(for: measure, above: false) }
        guard band.low == nil || band.high == nil else { return nil }
        return TrainingCue.cue(for: measure, above: band.low == nil)
    }
}

public struct TrainingProfile: Codable, Equatable, Sendable {
    public static let minimumOwnSeconds = 8.0

    public var rate: Double?
    public var levelDB: Double?
    public var normal: ClarityLevels?
    public var mumbled: ClarityLevels?
    public var crisp: ClarityLevels?

    public init() {}

    public var calibration: ClarityCalibration? {
        guard let mumbled, let crisp else { return nil }
        return ClarityCalibration(mumbled: mumbled, crisp: crisp)
    }

    public var clarityIsMeasurable: Bool? { calibration?.isUsable }

    public var isComplete: Bool { rate != nil && levelDB != nil && mumbled != nil && crisp != nil }

    @discardableResult
    public mutating func apply(_ result: TrainingResult) -> Bool {
        guard let step = result.plan.voiceCheck, result.ownSeconds >= Self.minimumOwnSeconds else { return false }
        switch step {
        case .normal:
            rate = result.articulationRate ?? rate
            levelDB = result.levelDB ?? levelDB
            normal = result.clarity ?? normal
        case .mumbled:
            guard let clarity = result.clarity else { return false }
            mumbled = clarity
        case .crisp:
            guard let clarity = result.clarity else { return false }
            crisp = clarity
        }
        return true
    }
}

public struct TrainingRecord: Codable, Equatable, Sendable {
    public var date: Date
    public var planID: String
    public var kind: TrainingPlan.Kind
    public var title: String
    public var seconds: Double
    public var ownSeconds: Double
    public var score: Double?
    public var measures: [TrainingMeasure: Double]
    public var accuracy: Double?
    public var blind: Bool

    public init(_ result: TrainingResult, date: Date) {
        self.date = date
        planID = result.plan.id
        kind = result.plan.kind
        title = result.plan.title
        seconds = result.seconds
        ownSeconds = result.ownSeconds
        score = result.score
        measures = result.measures.compactMapValues(\.score)
        accuracy = result.drill?.targetAccuracy ?? result.drill?.wordAccuracy
        blind = result.plan.blind
    }
}

public struct TrainingHistory: Codable, Equatable, Sendable {
    public static let keep = 2000

    public private(set) var records: [TrainingRecord] = []

    public init() {}

    public mutating func add(_ record: TrainingRecord) {
        records.append(record)
        if records.count > Self.keep { records.removeFirst(records.count - Self.keep) }
    }

    public func records(for planID: String) -> [TrainingRecord] {
        records.filter { $0.planID == planID }
    }

    public func last(for planID: String) -> TrainingRecord? {
        records.last { $0.planID == planID }
    }

    public func best(for planID: String) -> Double? {
        records(for: planID).compactMap { $0.score ?? $0.accuracy }.max()
    }

    public func practiceSeconds(since date: Date) -> Double {
        records.filter { $0.date >= date }.reduce(0) { $0 + $1.seconds }
    }

    public func trend(_ measure: TrainingMeasure, planID: String? = nil, limit: Int = 20) -> [Double] {
        records
            .filter { planID == nil || $0.planID == planID }
            .compactMap { $0.measures[measure] }
            .suffix(limit)
            .map { $0 }
    }

    public func takesSinceBlind(for planID: String) -> Int {
        var count = 0
        for record in records(for: planID).reversed() {
            if record.blind { break }
            count += 1
        }
        return count
    }

    public func suggestsBlindTake(for planID: String) -> Bool {
        takesSinceBlind(for: planID) >= 2
    }
}
