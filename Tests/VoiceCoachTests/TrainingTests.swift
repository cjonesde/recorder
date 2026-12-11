import XCTest
@testable import VoiceCoach

final class TrainingTests: XCTestCase {
    private func plan(_ targets: [TrainingMeasure: TargetBand], focus: [TrainingMeasure] = []) -> TrainingPlan {
        TrainingPlan(kind: .scenario, id: "test", title: "Test", targets: targets, focus: focus)
    }

    private func talk(_ seconds: Double, syllables: Double) -> [Float] {
        Synth.noise(seconds: 1, db: -65, seed: 5) + speech(seconds: seconds, syllables: syllables)
    }

    func testViolationMeasuresDistanceOutsideTheBand() {
        let band = TargetBand(low: 0.85, high: 1.05)
        XCTAssertNil(TrainingDirector.violation(.pace, value: 1.0, band: band))
        let fast = TrainingDirector.violation(.pace, value: 1.2, band: band)
        XCTAssertEqual(fast?.severity ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(fast?.above, true)
        XCTAssertEqual(TrainingDirector.violation(.pace, value: 0.7, band: band)?.above, false)
    }

    func testCueNeedsThreeSecondsOutsideTheBandAndHoldsFourSeconds() {
        var director = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05)]))
        for second in 1...2 {
            director.tick(at: Double(second), speaking: true, values: [.pace: 1.3], usesDefaultPace: false)
            XCTAssertNil(director.snapshot(at: Double(second), gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue)
        }
        director.tick(at: 3, speaking: true, values: [.pace: 1.3], usesDefaultPace: false)
        XCTAssertEqual(director.snapshot(at: 3, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue, .slower)
        for second in 4...6 {
            director.tick(at: Double(second), speaking: true, values: [.pace: 1.0], usesDefaultPace: false)
            XCTAssertEqual(director.snapshot(at: Double(second), gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue, .slower)
        }
        director.tick(at: 7, speaking: true, values: [.pace: 1.0], usesDefaultPace: false)
        XCTAssertNil(director.snapshot(at: 7, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue)
        let summary = CoachSessionSummary(language: "en", ownSpeechSeconds: 7, articulationRate: nil, levelDB: nil)
        XCTAssertEqual(director.result(seconds: 7, summary: summary).cues, ["slower": 1])
    }

    func testOnlyOneCueAtATimeAndTheWorseMeasureWins() {
        var director = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05), .energy: TargetBand(low: 0.6)]))
        for second in 1...3 {
            director.tick(at: Double(second), speaking: true, values: [.pace: 1.1, .energy: 0.1], usesDefaultPace: false)
        }
        XCTAssertEqual(director.snapshot(at: 3, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue, .moreEnergy)
    }

    func testCueOnlyComesFromFocusMeasuresAndStaysQuietAfterwards() {
        var director = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05), .energy: TargetBand(low: 0.6)], focus: [.pace]))
        for second in 1...4 {
            director.tick(at: Double(second), speaking: true, values: [.pace: 1.0, .energy: 0.1], usesDefaultPace: false)
        }
        XCTAssertNil(director.snapshot(at: 4, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue)
        var second = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05), .pauses: TargetBand(high: 12)]))
        for tick in 1...3 { second.tick(at: Double(tick), speaking: true, values: [.pace: 1.3, .pauses: 3], usesDefaultPace: false) }
        for tick in 4...7 { second.tick(at: Double(tick), speaking: true, values: [.pace: 1.0, .pauses: 13], usesDefaultPace: false) }
        XCTAssertNil(second.snapshot(at: 7, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue)
        for tick in 8...10 { second.tick(at: Double(tick), speaking: true, values: [.pace: 1.0, .pauses: 14], usesDefaultPace: false) }
        XCTAssertEqual(second.snapshot(at: 10, gate: .own, ownSeconds: 0, endings: [], centerSemitone: nil).cue, .pause)
    }

    func testNothingIsScoredOrCuedWhileSilent() {
        var director = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05)]))
        for second in 1...6 { director.tick(at: Double(second), speaking: false, values: [.pace: 1.4], usesDefaultPace: false) }
        let snapshot = director.snapshot(at: 6, gate: .silence, ownSeconds: 0, endings: [], centerSemitone: nil)
        XCTAssertNil(snapshot.cue)
        XCTAssertNil(snapshot.readings[.pace]?.score)
        XCTAssertEqual(snapshot.readings[.pace]?.inBand, false)
    }

    func testResultScoresShareOfSpeakingTimeInBandAndPicksTheWeakestMeasure() {
        var director = TrainingDirector(plan: plan([.pace: TargetBand(high: 1.05), .energy: TargetBand(low: 0.6)], focus: [.energy]))
        for second in 1...10 {
            director.tick(at: Double(second), speaking: true, values: [.pace: second <= 4 ? 1.0 : 1.3, .energy: 0.8], usesDefaultPace: false)
        }
        let summary = CoachSessionSummary(language: "en", ownSpeechSeconds: 10, articulationRate: 5, levelDB: -22)
        let result = director.result(seconds: 12, summary: summary)
        XCTAssertEqual(result.measures[.pace]?.score ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(result.measures[.energy]?.score, 1)
        XCTAssertEqual(result.score, 1)
        XCTAssertEqual(result.nextFocus, .pace)
        XCTAssertTrue(result.cues.isEmpty)
        XCTAssertEqual(result.cue(for: .pace), .slower)
        XCTAssertEqual(result.cue(for: .energy), .moreEnergy)
        XCTAssertNil(result.cue(for: .melody))
    }

    func testResultRoundTripsThroughJSONWithMeasureNamesAsKeys() throws {
        var director = TrainingDirector(plan: TrainingScenario.stage.plan(language: "en"))
        for second in 1...6 { director.tick(at: Double(second), speaking: true, values: [.pace: 0.9, .energy: 0.5], usesDefaultPace: true) }
        let result = director.result(seconds: 6, summary: CoachSessionSummary(language: "en", ownSpeechSeconds: 6, articulationRate: nil, levelDB: nil))
        let data = try JSONEncoder().encode(result)
        XCTAssertEqual(try JSONDecoder().decode(TrainingResult.self, from: data), result)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"energy\":{"))
    }

    func testScenariosAreCompleteAndEnglishAddsTheThTarget() {
        XCTAssertEqual(Set(TrainingScenario.all.map(\.id)).count, TrainingScenario.all.count)
        for scenario in TrainingScenario.all {
            XCTAssertFalse(scenario.focus.isEmpty, scenario.id)
            XCTAssertTrue(scenario.focus.allSatisfy { scenario.targets[$0] != nil }, scenario.id)
            XCTAssertGreaterThanOrEqual(scenario.prompts(language: "en-US").count, 4, scenario.id)
            XCTAssertEqual(scenario.prompts(language: "de").count, scenario.prompts(language: "en").count, scenario.id)
            XCTAssertEqual(scenario.prompts(language: "fr"), scenario.prompts(language: "en"), scenario.id)
            XCTAssertNotNil(scenario.plan(language: "en").targets[.accent], scenario.id)
            XCTAssertNil(scenario.plan(language: "de").targets[.accent], scenario.id)
            XCTAssertEqual(TrainingScenario.find(scenario.id), scenario)
        }
        XCTAssertEqual(TrainingScenario.presentation.plan(language: "en", focus: .melody).focus, [.melody])
        XCTAssertEqual(TrainingScenario.presentation.plan(language: "en", script: "One. Two.").drill?.items.count, 2)
        XCTAssertNil(TrainingScenario.presentation.plan(language: "en", script: "  ").drill)
    }

    func testTrainingShowsCuesWithoutTheCoinFlip() {
        let coach = makeCoach {
            $0.training = TrainingScenario.presentation.plan(language: "en")
            $0.baselineRate = 4.0
            $0.cueOffSession = true
        }
        let run = feed(coach, mic: talk(20, syllables: 6), desktop: quietDesktop(seconds: 21))
        let trigger = run.triggers(.pace).first
        XCTAssertEqual(trigger?.shown, true)
        XCTAssertEqual(trigger?.note, "training")
        XCTAssertEqual(run.triggers(.raisedVoice).first?.shown, nil)
        XCTAssertTrue(run.events.first?.note?.contains("training=presentation") ?? false)
    }

    func testFastSpeechGetsTheSlowerCueAndALowPaceScore() throws {
        let coach = makeCoach {
            $0.training = TrainingScenario.presentation.plan(language: "en", focus: .pace)
            $0.baselineRate = 4.0
        }
        let run = feed(coach, mic: talk(20, syllables: 6), desktop: quietDesktop(seconds: 21))
        XCTAssertTrue(run.trainings.contains { $0.cue == .slower })
        let last = try XCTUnwrap(run.trainings.last)
        XCTAssertEqual(last.readings[.pace]?.inBand, false)
        XCTAssertEqual(last.readings[.pace]?.value ?? 0, 1.5, accuracy: 0.2)
        XCTAssertFalse(last.usesDefaultPace)
        XCTAssertLessThanOrEqual(last.ribbon.count, TrainingDirector.ribbonPoints)
        XCTAssertGreaterThan(last.ribbon.count, 100)
        XCTAssertTrue(last.ribbon.contains { $0.semitone != nil })
        XCTAssertEqual(last.elapsed, 21, accuracy: 0.5)
        let result = try XCTUnwrap(coach.trainingResult())
        XCTAssertLessThan(result.measures[.pace]?.score ?? 1, 0.2)
        XCTAssertEqual(result.nextFocus, .pace)
        XCTAssertNotNil(result.articulationRate)
    }

    func testSpeechInsideTheBandScoresHighAndGetsNoPaceCue() throws {
        let coach = makeCoach {
            $0.training = TrainingScenario.presentation.plan(language: "en", focus: .pace)
            $0.baselineRate = 4.2
        }
        let run = feed(coach, mic: talk(20, syllables: 4), desktop: quietDesktop(seconds: 21))
        XCTAssertFalse(run.trainings.contains { $0.cue == .slower || $0.cue == .faster })
        XCTAssertGreaterThan(try XCTUnwrap(coach.trainingResult()).measures[.pace]?.score ?? 0, 0.8)
    }

    func testPaceFallsBackToADefaultReferenceWithoutABaseline() throws {
        let coach = makeCoach { $0.training = TrainingScenario.presentation.plan(language: "en") }
        let run = feed(coach, mic: talk(12, syllables: 4.8), desktop: quietDesktop(seconds: 13))
        let last = try XCTUnwrap(run.trainings.last)
        XCTAssertTrue(last.usesDefaultPace)
        XCTAssertEqual(last.readings[.pace]?.value ?? 0, 1.0, accuracy: 0.12)
    }

    func testCallsCarryNoTrainingSnapshot() {
        let coach = makeCoach()
        let run = feed(coach, mic: talk(3, syllables: 4), desktop: quietDesktop(seconds: 4))
        XCTAssertTrue(run.trainings.isEmpty)
        XCTAssertNil(coach.trainingResult())
    }

    func testDrillFollowsFinalLinesAndTheHypothesis() throws {
        let pair = [DrillTarget(word: "think", rivals: ["sink"], category: .th), DrillTarget(word: "sink", rivals: ["think"], category: .th)]
        let session = DrillSession(id: "pairs-th", title: "th", category: .th, language: "en", items: [
            DrillItem(id: "words", text: "Think. Sink.", targets: pair),
            DrillItem(id: "contrast", text: "I said sink, not think.", targets: pair),
        ])
        let coach = makeCoach { $0.training = .drill(session) }
        let audio = talk(10, syllables: 4)
        let lines = [
            CoachLine(time: 2, text: "Sink. Sink.", isOwn: true, end: 3.5),
            CoachLine(time: 4, text: "Hello there", isOwn: false, end: 4.5),
        ]
        var run = feed(coach, mic: Array(audio[..<(6 * 48_000)]), desktop: quietDesktop(seconds: 6), lines: lines)
        var progress = try XCTUnwrap(run.trainings.last?.drill)
        XCTAssertEqual(progress.tokens.prefix(2).map(\.state), [.slip("sink"), .heard])
        XCTAssertEqual(progress.currentItem, 1)
        coach.setHypothesis("I said sink")
        run.trainings.append(try XCTUnwrap(coach.advance().training))
        progress = try XCTUnwrap(run.trainings.last?.drill)
        XCTAssertEqual(progress.tokens[2...4].map(\.state), [.heard, .heard, .heard])
        XCTAssertTrue(progress.tokens[2...4].allSatisfy(\.tentative))
        coach.setHypothesis("")
        coach.ingest(CoachLine(time: 6, text: "I said sink, not think.", isOwn: true, end: 8))
        let result = try XCTUnwrap(coach.trainingResult())
        XCTAssertEqual(result.drill?.targets, 4)
        XCTAssertEqual(result.drill?.targetsHeard, 3)
        XCTAssertEqual(result.slips.map(\.word), ["think"])
        XCTAssertEqual(result.slips.first?.heardAs, "sink")
        XCTAssertEqual(result.plan.focus, [.accent])
    }

    func testWordsStillProvisionalAtTheEndCountInTheResult() throws {
        let session = DrillCatalog.scriptSession(text: "Good morning. Today I show three things.", language: "en")
        let coach = makeCoach { $0.training = .drill(session) }
        _ = feed(coach, mic: talk(4, syllables: 4), desktop: quietDesktop(seconds: 5), lines: [CoachLine(time: 1, text: "Good morning.", isOwn: true, end: 2)])
        coach.setHypothesis("today I show three things")
        let outcome = try XCTUnwrap(coach.trainingResult()?.drill)
        XCTAssertEqual(outcome.itemsRead, 2)
        XCTAssertEqual(outcome.words, 7)
        XCTAssertEqual(outcome.wordsHeard, 7)
    }

    func testVoiceCheckFillsTheProfileAndJudgesWhetherClarityIsMeasurable() throws {
        func take(_ step: VoiceCheckStep, _ audio: [Float]) throws -> TrainingResult {
            let coach = makeCoach { $0.training = .voiceCheck(step, language: "en") }
            _ = feed(coach, mic: Synth.noise(seconds: 1, db: -65, seed: 5) + audio, desktop: quietDesktop(seconds: 16))
            return try XCTUnwrap(coach.trainingResult())
        }
        var profile = TrainingProfile()
        XCTAssertNil(profile.clarityIsMeasurable)
        XCTAssertTrue(profile.apply(try take(.normal, Synth.articulated(seconds: 15, consonantDB: -34, humDB: -34))))
        XCTAssertTrue(profile.apply(try take(.mumbled, Synth.articulated(seconds: 15, consonantDB: nil, humDB: -27))))
        XCTAssertFalse(profile.isComplete)
        XCTAssertTrue(profile.apply(try take(.crisp, Synth.articulated(seconds: 15, consonantDB: -28, humDB: nil))))
        XCTAssertTrue(profile.isComplete)
        XCTAssertEqual(profile.rate ?? 0, 4, accuracy: 0.5)
        XCTAssertEqual(profile.clarityIsMeasurable, true)
        let short = try take(.crisp, Synth.articulated(seconds: 4, consonantDB: -28, humDB: nil))
        var untouched = profile
        XCTAssertFalse(untouched.apply(short))
        XCTAssertEqual(untouched, profile)
        let data = try JSONEncoder().encode(profile)
        XCTAssertEqual(try JSONDecoder().decode(TrainingProfile.self, from: data), profile)
    }

    func testHistoryTracksTrendBestAndWhenABlindTakeIsDue() {
        var history = TrainingHistory()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ score: Double, blind: Bool = false, at offset: Double) -> TrainingRecord {
            var director = TrainingDirector(plan: TrainingScenario.stage.plan(language: "de", blind: blind))
            for second in 1...10 {
                director.tick(at: Double(second), speaking: true, values: [.energy: Double(second) <= score * 10 ? 0.9 : 0.1], usesDefaultPace: false)
            }
            let summary = CoachSessionSummary(language: "de", ownSpeechSeconds: 10, articulationRate: nil, levelDB: nil)
            return TrainingRecord(director.result(seconds: 90, summary: summary), date: start.addingTimeInterval(offset))
        }
        history.add(record(0.3, at: 0))
        XCTAssertFalse(history.suggestsBlindTake(for: "stage"))
        history.add(record(0.6, at: 86_400))
        XCTAssertTrue(history.suggestsBlindTake(for: "stage"))
        history.add(record(0.5, blind: true, at: 90_000))
        XCTAssertFalse(history.suggestsBlindTake(for: "stage"))
        XCTAssertEqual(history.trend(.energy, planID: "stage"), [0.3, 0.6, 0.5])
        XCTAssertEqual(history.best(for: "stage"), 0.6)
        XCTAssertEqual(history.last(for: "stage")?.blind, true)
        XCTAssertEqual(history.practiceSeconds(since: start.addingTimeInterval(80_000)), 180)
        XCTAssertTrue(history.records(for: "presentation").isEmpty)
    }
}
