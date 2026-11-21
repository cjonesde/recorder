import Foundation

struct TrainingDirector {
    static let defaultRate = 4.8
    static let streakTicks = 3
    static let minimumShow = 4.0
    static let maximumShow = 10.0
    static let quiet = 3.0
    static let ribbonStride = 5
    static let ribbonPoints = 160
    static let ribbonSpanDB = 40.0
    static let recentSlips = 12
    static let goodScore = 0.8
    static let minimumTicks = 5

    private struct Tally {
        var ticks = 0
        var inBand = 0
        var values: [Double] = []
    }

    let plan: TrainingPlan
    private let matcher: DrillMatcher?
    private var tallies: [TrainingMeasure: Tally] = [:]
    private var latest: [TrainingMeasure: Double] = [:]
    private var streaks: [TrainingMeasure: Int] = [:]
    private var cue: TrainingCue?
    private var cueMeasure: TrainingMeasure?
    private var cueShownAt = 0.0
    private var quietUntil = 0.0
    private var cueCounts: [String: Int] = [:]
    private var ribbon: [RibbonPoint] = []
    private var ribbonPitch: Double?
    private var ribbonLevel = 0.0
    private var slips: [AccentSlip] = []
    private var progress: DrillProgress?
    private var finalText = ""
    private var speaking = false
    private(set) var usesDefaultPace = false

    init(plan: TrainingPlan) {
        self.plan = plan
        matcher = plan.drill.map { DrillMatcher(items: $0.items) }
        progress = matcher?.progress(final: "", hypothesis: "")
    }

    private var cueMeasures: [TrainingMeasure] {
        plan.focus.isEmpty ? TrainingMeasure.allCases.filter { plan.targets[$0] != nil } : plan.focus
    }

    mutating func observe(_ frame: FrameAnalysis) {
        if frame.isOwn, frame.f0 > 0 { ribbonPitch = MelodyMeter.semitone(frame.f0) }
        if frame.gate == .own || frame.gate == .silence {
            ribbonLevel = max(ribbonLevel, unit((frame.micDB - frame.floorDB - 5) / Self.ribbonSpanDB))
        }
        guard (frame.index + 1).isMultiple(of: Self.ribbonStride) else { return }
        ribbon.append(RibbonPoint(t: frame.t, semitone: ribbonPitch, level: ribbonLevel))
        if ribbon.count > Self.ribbonPoints + Self.ribbonPoints / 4 { ribbon.removeFirst(ribbon.count - Self.ribbonPoints) }
        ribbonPitch = nil
        ribbonLevel = 0
    }

    mutating func add(_ found: [AccentSlip]) {
        slips.append(contentsOf: found)
    }

    mutating func heard(final: String, hypothesis: String) {
        finalText = final
        progress = matcher?.progress(final: final, hypothesis: hypothesis)
    }

    static func violation(_ measure: TrainingMeasure, value: Double, band: TargetBand) -> (severity: Double, above: Bool)? {
        if let high = band.high, value > high { return ((value - high) / measure.scale, true) }
        if let low = band.low, value < low { return ((low - value) / measure.scale, false) }
        return nil
    }

    mutating func tick(at t: Double, speaking: Bool, values: [TrainingMeasure: Double], usesDefaultPace: Bool) {
        self.speaking = speaking
        self.usesDefaultPace = usesDefaultPace
        latest = values
        var violations: [TrainingMeasure: (severity: Double, above: Bool)] = [:]
        for (measure, value) in values {
            guard let band = plan.targets[measure] else { continue }
            let violation = Self.violation(measure, value: value, band: band)
            if speaking {
                var tally = tallies[measure] ?? Tally()
                tally.ticks += 1
                if violation == nil { tally.inBand += 1 }
                tally.values.append(value)
                tallies[measure] = tally
            }
            if let violation, speaking {
                violations[measure] = violation
                streaks[measure, default: 0] += 1
            } else {
                streaks[measure] = 0
            }
        }
        for measure in TrainingMeasure.allCases where values[measure] == nil { streaks[measure] = 0 }
        chooseCue(at: t, violations: violations)
    }

    private mutating func chooseCue(at t: Double, violations: [TrainingMeasure: (severity: Double, above: Bool)]) {
        if cue != nil, let measure = cueMeasure {
            let shown = t - cueShownAt
            let persists = violations[measure] != nil && shown < Self.maximumShow
            if shown < Self.minimumShow || persists { return }
            cue = nil
            cueMeasure = nil
            quietUntil = t + Self.quiet
        }
        guard t >= quietUntil else { return }
        var best: (measure: TrainingMeasure, cue: TrainingCue, severity: Double)?
        for measure in cueMeasures {
            guard let violation = violations[measure],
                  streaks[measure, default: 0] >= (measure == .pauses ? 1 : Self.streakTicks),
                  let candidate = TrainingCue.cue(for: measure, above: violation.above) else { continue }
            if best == nil || violation.severity > best!.severity { best = (measure, candidate, violation.severity) }
        }
        guard let best else { return }
        cue = best.cue
        cueMeasure = best.measure
        cueShownAt = t
        cueCounts[best.cue.rawValue, default: 0] += 1
    }

    func snapshot(at t: Double, gate: GateState, ownSeconds: Double, endings: [EndingMark], centerSemitone: Double?) -> TrainingSnapshot {
        var snapshot = TrainingSnapshot()
        snapshot.elapsed = t
        snapshot.ownSeconds = ownSeconds
        snapshot.speaking = speaking
        snapshot.gate = gate
        for measure in TrainingMeasure.allCases {
            let band = plan.targets[measure]
            let value = latest[measure]
            guard band != nil || value != nil else { continue }
            let tally = tallies[measure]
            snapshot.readings[measure] = MeasureReading(
                value: value,
                band: band,
                inBand: value.flatMap { value in band.map { $0.contains(value) } },
                score: tally.flatMap { $0.ticks > 0 ? Double($0.inBand) / Double($0.ticks) : nil }
            )
        }
        snapshot.cue = cue
        snapshot.endings = endings
        snapshot.ribbon = Array(ribbon.suffix(Self.ribbonPoints))
        snapshot.centerSemitone = centerSemitone
        snapshot.drill = progress
        snapshot.slips = Array(slips.suffix(Self.recentSlips))
        snapshot.usesDefaultPace = usesDefaultPace
        return snapshot
    }

    func result(seconds: Double, summary: CoachSessionSummary) -> TrainingResult {
        var measures: [TrainingMeasure: MeasureScore] = [:]
        for (measure, tally) in tallies {
            measures[measure] = MeasureScore(
                median: median(tally.values),
                score: tally.ticks > 0 ? Double(tally.inBand) / Double(tally.ticks) : nil,
                band: plan.targets[measure],
                seconds: tally.ticks
            )
        }
        let scored = { (candidates: [TrainingMeasure]) -> [(TrainingMeasure, Double)] in
            candidates.compactMap { measure in
                guard let entry = measures[measure], entry.seconds >= Self.minimumTicks, let score = entry.score else { return nil }
                return (measure, score)
            }
        }
        let focusScores = scored(plan.focus)
        let allScores = scored(TrainingMeasure.allCases)
        let basis = focusScores.isEmpty ? allScores : focusScores
        let overall = basis.isEmpty ? nil : basis.map(\.1).reduce(0, +) / Double(basis.count)
        let weakest = allScores.min { $0.1 < $1.1 }
        let outcome = matcher?.outcome(final: finalText)
        var allSlips = slips
        if let outcome {
            for miss in outcome.misses where miss.isSlip {
                allSlips.append(AccentSlip(word: miss.word, heardAs: miss.heardAs, category: miss.category, t: seconds))
            }
        }
        return TrainingResult(
            plan: plan,
            language: summary.language,
            seconds: seconds,
            ownSeconds: summary.ownSpeechSeconds,
            measures: measures,
            score: overall,
            nextFocus: weakest.flatMap { $0.1 < Self.goodScore ? $0.0 : nil },
            cues: cueCounts,
            slips: allSlips,
            drill: outcome,
            articulationRate: summary.articulationRate,
            levelDB: summary.levelDB,
            clarity: summary.clarity,
            pitchSpanST: summary.pitchSpanST
        )
    }
}
