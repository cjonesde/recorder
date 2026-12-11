import XCTest
@testable import VoiceCoach

final class AccentTests: XCTestCase {
    private let step = 0.01

    private func frame(_ index: Int, gate: GateState = .own, micDB: Double = -22, highDB: Double = -60, f0: Double = 130) -> FrameAnalysis {
        FrameAnalysis(index: index, t: Double(index + 1) * step, micDB: micDB, gate: gate, f0: f0, floorDB: -65, highDB: highDB)
    }

    private func primed(hissAt onsets: [Int] = [], gates: [Int: GateState] = [:], frames: Int = 1200) -> (AccentMonitor, FrameHistory) {
        var monitor = AccentMonitor()
        var history = FrameHistory()
        for index in 0..<frames {
            let reference = index < 600 && index % 10 < 2
            let hiss = onsets.contains { index >= $0 && index < $0 + 7 }
            let analysis = frame(index, gate: gates[index] ?? .own, highDB: reference || hiss ? -34 : -60, f0: reference || hiss ? 0 : 130)
            monitor.observe(analysis)
            history.append(analysis)
        }
        return (monitor, history)
    }

    private func line(_ words: [(String, Int)]) -> CoachLine {
        let spoken = words.map { CoachWord(text: $0.0, start: Double($0.1 + 1) * 0.01, end: Double($0.1 + 26) * 0.01) }
        return CoachLine(time: spoken.first?.start ?? 0, text: words.map(\.0).joined(separator: " "), isOwn: true, end: spoken.last?.end, words: spoken)
    }

    func testHissAtAThOnsetIsASlip() {
        var (monitor, history) = primed(hissAt: [700])
        let slips = monitor.check(line([("think", 700)]), history: history, frameSeconds: step)
        XCTAssertEqual(slips, [AccentSlip(word: "think", heardAs: nil, category: .th, t: Double(701) * 0.01)])
        XCTAssertEqual(monitor.scored, 1)
        XCTAssertEqual(monitor.slips, 1)
    }

    func testAQuietThOnsetIsNotASlip() {
        var (monitor, history) = primed()
        XCTAssertTrue(monitor.check(line([("think", 700), ("about", 730), ("three", 760)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.scored, 2)
        XCTAssertEqual(monitor.slips, 0)
    }

    func testAShortBurstLikeATIsNotASlip() {
        var monitor = AccentMonitor()
        var history = FrameHistory()
        for index in 0..<1200 {
            let reference = index < 600 && index % 10 < 2
            let burst = index >= 700 && index < 702
            let analysis = frame(index, highDB: reference || burst ? -34 : -60)
            monitor.observe(analysis)
            history.append(analysis)
        }
        XCTAssertTrue(monitor.check(line([("think", 700)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.scored, 1)
    }

    func testAThWordAfterAHissingWordIsNotScored() {
        var (monitor, history) = primed(hissAt: [700])
        XCTAssertTrue(monitor.check(line([("is", 670), ("this", 700)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.scored, 0)
        XCTAssertEqual(monitor.unscored, 1)
    }

    func testWordsWhileTheOtherSideIsAudibleAreNotScored() {
        var (monitor, history) = primed(hissAt: [700], gates: [698: .them, 699: .them])
        XCTAssertTrue(monitor.check(line([("think", 700)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.unscored, 1)
    }

    func testNothingIsScoredBeforeTheSpeakersOwnHissLevelIsKnown() {
        var monitor = AccentMonitor()
        var history = FrameHistory()
        for index in 0..<200 {
            let analysis = frame(index, highDB: index >= 100 && index < 107 ? -34 : -60)
            monitor.observe(analysis)
            history.append(analysis)
        }
        XCTAssertNil(monitor.sibilantDB)
        XCTAssertTrue(monitor.check(line([("think", 100)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.unscored, 1)
    }

    func testNamesSpelledWithThButSaidWithTAreSkipped() {
        var (monitor, history) = primed(hissAt: [700])
        XCTAssertTrue(monitor.check(line([("Thomas", 700)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.scored + monitor.unscored, 0)
    }

    func testWordsOlderThanTheHeldAudioAreNotScored() {
        var (monitor, history) = primed(frames: 6000)
        XCTAssertTrue(monitor.check(line([("think", 700)]), history: history, frameSeconds: step).isEmpty)
        XCTAssertEqual(monitor.unscored, 1)
    }

    func testTriggerNeedsFiveScoredWordsAndThreeInTenSlipping() {
        let onsets = [640, 700, 760]
        var (monitor, history) = primed(hissAt: onsets)
        _ = monitor.check(line([("think", 640)]), history: history, frameSeconds: step)
        _ = monitor.check(line([("three", 700)]), history: history, frameSeconds: step)
        _ = monitor.check(line([("thing", 760)]), history: history, frameSeconds: step)
        XCTAssertFalse(monitor.shouldTrigger(at: 12))
        _ = monitor.check(line([("thanks", 820)]), history: history, frameSeconds: step)
        _ = monitor.check(line([("thought", 880)]), history: history, frameSeconds: step)
        XCTAssertEqual(monitor.rate ?? 0, 0.6, accuracy: 0.001)
        XCTAssertTrue(monitor.shouldTrigger(at: 12))
        XCTAssertFalse(monitor.shouldTrigger(at: 13))
    }

    private func thLines(at onsets: [Double]) -> [CoachLine] {
        onsets.map { start in
            CoachLine(time: start, text: "think", isOwn: true, end: start + 0.2, words: [CoachWord(text: "think", start: start, end: start + 0.2)])
        }
    }

    private func callAudio() -> [Float] {
        Synth.noise(seconds: 1, db: -65, seed: 5)
            + Synth.articulated(seconds: 12, consonantDB: -26, humDB: nil)
            + Synth.articulated(seconds: 12, consonantDB: nil, humDB: nil)
    }

    func testEngineFlagsHissingThWordsInShadowWithoutLoggingText() {
        let onsets = (0..<6).map { 1 + Synth.hissOnset(syllable: 8 + 4 * $0) }
        let run = feed(makeCoach { $0.transcriptCues = true }, mic: callAudio(), desktop: quietDesktop(seconds: 25), lines: thLines(at: onsets), lineLag: 2)
        XCTAssertGreaterThanOrEqual(run.samples(.accent).last?.values["thSlips"] ?? 0, 5)
        XCTAssertEqual(run.triggers(.accent).count, 1)
        XCTAssertEqual(run.triggers(.accent).first?.note, "shadow")
        XCTAssertTrue(run.events.allSatisfy { !($0.note ?? "").contains("think") })
    }

    func testEngineLeavesCleanThWordsAlone() {
        let onsets = (0..<6).map { 13 + Double(8 + 4 * $0) / 4 }
        let run = feed(makeCoach { $0.transcriptCues = true }, mic: callAudio(), desktop: quietDesktop(seconds: 25), lines: thLines(at: onsets), lineLag: 2)
        XCTAssertGreaterThanOrEqual(run.samples(.accent).last?.values["thWords"] ?? 0, 5)
        XCTAssertEqual(run.samples(.accent).last?.values["thSlips"], 0)
        XCTAssertTrue(run.triggers(.accent).isEmpty)
    }

    func testAccentCheckIsOffForGermanAndForLaggingEngines() {
        let onsets = (0..<6).map { 1 + Synth.hissOnset(syllable: 8 + 4 * $0) }
        let german = feed(makeCoach({ $0.transcriptCues = true; $0.language = "de" }), mic: callAudio(), desktop: quietDesktop(seconds: 25), lines: thLines(at: onsets), lineLag: 2)
        XCTAssertEqual(german.samples(.accent).last?.values["thWords"], 0)
        XCTAssertEqual(german.samples(.accent).last?.note, "inactive")
        let lagging = feed(makeCoach(), mic: callAudio(), desktop: quietDesktop(seconds: 25), lines: thLines(at: onsets), lineLag: 2)
        XCTAssertEqual(lagging.samples(.accent).last?.values["thWords"], 0)
    }
}
