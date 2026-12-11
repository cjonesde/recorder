import Foundation

public struct ClarityLevels: Codable, Equatable, Sendable {
    public var contrastDB: Double
    public var crispDB: Double

    public init(contrastDB: Double, crispDB: Double) {
        self.contrastDB = contrastDB
        self.crispDB = crispDB
    }
}

public struct ClarityCalibration: Codable, Equatable, Sendable {
    public static let minimumSeparationDB = 2.0

    public var mumbled: ClarityLevels
    public var crisp: ClarityLevels

    public init(mumbled: ClarityLevels, crisp: ClarityLevels) {
        self.mumbled = mumbled
        self.crisp = crisp
    }

    public var contrastSeparates: Bool { crisp.contrastDB - mumbled.contrastDB >= Self.minimumSeparationDB }
    public var crispSeparates: Bool { crisp.crispDB - mumbled.crispDB >= Self.minimumSeparationDB }
    public var isUsable: Bool { contrastSeparates || crispSeparates }
}

struct ArticulationMeter {
    static let syllableWindow = 24
    static let minimumSyllables = 8
    static let frameWindow = 500
    static let minimumFrames = 200
    static let minimumVoicedFrames = 50
    static let sessionBaselineFrames = 3000
    static let riseLimitDB = 30.0
    static let lowFrames = 150
    static let phraseGap = 0.6
    static let contrastSpanDB = 8.0
    static let crispSpanDB = 10.0
    static let calibratedLow = 0.15
    static let calibratedSpan = 0.7
    static let lowClarity = 0.2
    static let consecutiveTicks = 5
    static let refractory = 45.0
    static let holdSeconds = 20.0
    static let historyLimit = 3600

    let baseline: ClarityLevels?
    let calibration: ClarityCalibration?
    private var rises = RollingWindow(capacity: ArticulationMeter.syllableWindow)
    private var highs = RollingWindow(capacity: ArticulationMeter.frameWindow)
    private var voicedLevels = RollingWindow(capacity: ArticulationMeter.frameWindow)
    private var lows: [(t: Double, db: Double)] = []
    private var previousPeakT: Double?
    private var ownFrames = 0
    private var lastOwnT = -Double.infinity
    private var contrastHistory: [Double] = []
    private var crispHistory: [Double] = []
    private var lowCount = 0
    private var lastTrigger = -Double.infinity
    private(set) var contrastDB: Double?
    private(set) var crispDB: Double?

    init(baseline: ClarityLevels?, calibration: ClarityCalibration?) {
        self.baseline = baseline
        self.calibration = calibration
    }

    static func lowBandDB(_ frame: FrameAnalysis) -> Double {
        let low = pow(10, frame.micDB / 10) - pow(10, frame.highDB / 10)
        return low > 1e-12 ? 10 * log10(low) : FrameAnalyzer.floorDB
    }

    mutating func observe(_ frame: FrameAnalysis, newPeak: SyllablePeak?) {
        guard frame.gate == .own || frame.gate == .silence else {
            lows.removeAll(keepingCapacity: true)
            previousPeakT = nil
            return
        }
        lows.append((frame.t, Self.lowBandDB(frame)))
        if lows.count > 2 * Self.lowFrames { lows.removeFirst(lows.count - Self.lowFrames) }
        if let newPeak { measureRise(to: newPeak.t) }
        guard frame.isOwn else { return }
        ownFrames += 1
        lastOwnT = frame.t
        highs.append(frame.highDB)
        if frame.f0 > 0 { voicedLevels.append(frame.micDB) }
    }

    private mutating func measureRise(to peakT: Double) {
        defer { previousPeakT = peakT }
        guard let previous = previousPeakT, peakT - previous <= Self.phraseGap else { return }
        let span = lows.filter { $0.t >= previous - 1e-9 && $0.t <= peakT + 1e-9 }
        guard let top = span.last?.db, let dip = span.map(\.db).min() else { return }
        rises.append(min(max(0, top - dip), Self.riseLimitDB))
    }

    var sessionLevels: ClarityLevels? {
        guard let contrast = median(contrastHistory), let crisp = median(crispHistory) else { return nil }
        return ClarityLevels(contrastDB: contrast, crispDB: crisp)
    }

    var effectiveBaseline: ClarityLevels? {
        if let baseline { return baseline }
        return ownFrames >= Self.sessionBaselineFrames ? sessionLevels : nil
    }

    func value(at t: Double) -> Double? {
        guard t - lastOwnT <= Self.holdSeconds, let contrastDB, let crispDB else { return nil }
        if let calibration, calibration.isUsable {
            var parts: [Double] = []
            if calibration.contrastSeparates {
                parts.append(Self.calibrated(contrastDB, low: calibration.mumbled.contrastDB, high: calibration.crisp.contrastDB))
            }
            if calibration.crispSeparates {
                parts.append(Self.calibrated(crispDB, low: calibration.mumbled.crispDB, high: calibration.crisp.crispDB))
            }
            return parts.reduce(0, +) / Double(parts.count)
        }
        guard let base = effectiveBaseline else { return nil }
        let contrast = unit(0.5 + (contrastDB - base.contrastDB) / Self.contrastSpanDB)
        let crisp = unit(0.5 + (crispDB - base.crispDB) / Self.crispSpanDB)
        return (contrast + crisp) / 2
    }

    static func calibrated(_ value: Double, low: Double, high: Double) -> Double {
        unit(calibratedLow + calibratedSpan * (value - low) / (high - low))
    }

    mutating func tick(at t: Double, speaking: Bool) -> (trigger: Bool, values: [String: Double]) {
        contrastDB = rises.count >= Self.minimumSyllables ? rises.median : nil
        crispDB = nil
        if highs.count >= Self.minimumFrames, voicedLevels.count >= Self.minimumVoicedFrames,
           let strong = percentile(highs.values, 0.9), let vowel = voicedLevels.median {
            crispDB = strong - vowel
        }
        var values: [String: Double] = [:]
        if let contrastDB { values["contrastDB"] = contrastDB }
        if let crispDB { values["crispDB"] = crispDB }
        guard speaking else {
            lowCount = 0
            return (false, values)
        }
        if let contrastDB { Self.append(contrastDB, to: &contrastHistory) }
        if let crispDB { Self.append(crispDB, to: &crispHistory) }
        guard let clarity = value(at: t) else {
            lowCount = 0
            return (false, values)
        }
        values["clarity"] = clarity
        lowCount = clarity <= Self.lowClarity ? lowCount + 1 : 0
        guard lowCount >= Self.consecutiveTicks, t - lastTrigger >= Self.refractory else { return (false, values) }
        lastTrigger = t
        lowCount = 0
        return (true, values)
    }

    private static func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyLimit { history.removeFirst(history.count - historyLimit) }
    }
}

struct MelodyMeter {
    static let windowFrames = 800
    static let minimumFrames = 150
    static let monotoneST = 3.0
    static let consecutiveTicks = 8
    static let refractory = 60.0
    static let historyLimit = 3600

    private var semitones = RollingWindow(capacity: MelodyMeter.windowFrames)
    private var history: [Double] = []
    private var lowCount = 0
    private var lastTrigger = -Double.infinity
    private(set) var spanST: Double?

    static func semitone(_ hz: Double) -> Double { 12 * log2(hz / 100) }

    mutating func observe(_ frame: FrameAnalysis) {
        guard frame.isOwn, frame.f0 > 0 else { return }
        semitones.append(Self.semitone(frame.f0))
    }

    var sessionSpanST: Double? { median(history) }

    mutating func tick(at t: Double, speaking: Bool) -> (trigger: Bool, values: [String: Double]) {
        spanST = nil
        if semitones.count >= Self.minimumFrames {
            let values = semitones.values
            if let high = percentile(values, 0.9), let low = percentile(values, 0.1) { spanST = high - low }
        }
        guard let spanST else {
            lowCount = 0
            return (false, [:])
        }
        let values = ["spanST": spanST]
        guard speaking else {
            lowCount = 0
            return (false, values)
        }
        history.append(spanST)
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        lowCount = spanST < Self.monotoneST ? lowCount + 1 : 0
        guard lowCount >= Self.consecutiveTicks, t - lastTrigger >= Self.refractory else { return (false, values) }
        lastTrigger = t
        lowCount = 0
        return (true, values)
    }
}

struct PauseTracker {
    static let pause = 0.5
    static let longestPause = 5.0
    static let minimumOwnSeconds = 20.0

    private var runStart: Double?
    private var lastOwn: Double?
    private var gapClean = true
    private var firedForRun = false
    private var pauses: [Double] = []
    private(set) var ownSeconds = 0.0

    mutating func observe(_ frame: FrameAnalysis, frameSeconds: Double) {
        switch frame.gate {
        case .own:
            if let last = lastOwn, runStart != nil {
                let gap = frame.t - last
                if gap >= Self.pause {
                    if gapClean, gap <= Self.longestPause { pauses.append(gap) }
                    if pauses.count > 600 { pauses.removeFirst(300) }
                    runStart = frame.t
                    firedForRun = false
                }
            } else {
                runStart = frame.t
                firedForRun = false
            }
            lastOwn = frame.t
            gapClean = true
            ownSeconds += frameSeconds
        case .silence:
            break
        case .them, .overlap, .unknown:
            gapClean = false
        }
    }

    func runSeconds(at t: Double) -> Double {
        guard let runStart, let lastOwn, t - lastOwn < Self.pause else { return 0 }
        return lastOwn - runStart
    }

    var pausesPerMinute: Double? {
        ownSeconds >= Self.minimumOwnSeconds ? Double(pauses.count) / (ownSeconds / 60) : nil
    }

    mutating func tick(at t: Double, limit: Double?) -> (trigger: Bool, values: [String: Double]) {
        let run = runSeconds(at: t)
        var values = ["runSeconds": run]
        if let pausesPerMinute { values["pausesPerMinute"] = pausesPerMinute }
        if let pause = median(pauses) { values["medianPause"] = pause }
        guard let limit, run >= limit, !firedForRun else { return (false, values) }
        firedForRun = true
        return (true, values)
    }
}
