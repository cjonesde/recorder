import XCTest
@testable import VoiceCoach

final class ArticulationTests: XCTestCase {
    private func crisp(_ seconds: Double) -> [Float] {
        Synth.noise(seconds: 1, db: -65, seed: 5) + Synth.articulated(seconds: seconds, consonantDB: -28, humDB: nil)
    }

    private func mumbled(_ seconds: Double) -> [Float] {
        Synth.noise(seconds: 1, db: -65, seed: 5) + Synth.articulated(seconds: seconds, consonantDB: nil, humDB: -27)
    }

    private func levels(_ audio: [Float]) -> ClarityLevels? {
        let coach = makeCoach()
        _ = feed(coach, mic: audio, desktop: quietDesktop(seconds: Double(audio.count) / 48_000))
        return coach.finish().clarity
    }

    func testCrispSpeechMeasuresMoreContrastAndStrongerConsonants() throws {
        let clear = try XCTUnwrap(levels(crisp(15)))
        let slurred = try XCTUnwrap(levels(mumbled(15)))
        XCTAssertGreaterThan(clear.contrastDB, slurred.contrastDB + 4)
        XCTAssertGreaterThan(clear.crispDB, slurred.crispDB + 8)
    }

    func testCalibrationMapsMumbledLowAndCrispHigh() throws {
        let clear = try XCTUnwrap(levels(crisp(15)))
        let slurred = try XCTUnwrap(levels(mumbled(15)))
        let calibration = ClarityCalibration(mumbled: slurred, crisp: clear)
        XCTAssertTrue(calibration.isUsable)
        let high = feed(makeCoach { $0.clarityCalibration = calibration }, mic: crisp(12), desktop: quietDesktop(seconds: 13))
        let low = feed(makeCoach { $0.clarityCalibration = calibration }, mic: mumbled(12), desktop: quietDesktop(seconds: 13))
        XCTAssertGreaterThan(high.samples(.clarity).last?.values["clarity"] ?? 0, 0.7)
        XCTAssertLessThan(low.samples(.clarity).last?.values["clarity"] ?? 1, 0.3)
    }

    func testCalibrationThatDoesNotSeparateIsUnusable() {
        let same = ClarityLevels(contrastDB: 10, crispDB: -30)
        let close = ClarityLevels(contrastDB: 11, crispDB: -29)
        XCTAssertFalse(ClarityCalibration(mumbled: same, crisp: close).isUsable)
    }

    func testMumblingAgainstACrispBaselineTriggersInShadow() throws {
        let clear = try XCTUnwrap(levels(crisp(15)))
        let run = feed(makeCoach { $0.baselineClarity = clear }, mic: mumbled(20), desktop: quietDesktop(seconds: 21))
        let triggers = run.triggers(.clarity)
        XCTAssertEqual(triggers.count, 1)
        XCTAssertEqual(triggers.first?.shown, false)
        XCTAssertEqual(triggers.first?.note, "shadow")
    }

    func testNoClarityValueWithoutBaselineInAShortCall() {
        let run = feed(makeCoach(), mic: crisp(15), desktop: quietDesktop(seconds: 16))
        XCTAssertTrue(run.samples(.clarity).allSatisfy { $0.values["clarity"] == nil })
        XCTAssertTrue(run.triggers(.clarity).isEmpty)
    }

    func testClarityReachesTheBarOnlyWhenSwitchedOn() throws {
        let clear = try XCTUnwrap(levels(crisp(15)))
        let hidden = feed(makeCoach { $0.baselineClarity = clear }, mic: crisp(12), desktop: quietDesktop(seconds: 13))
        XCTAssertNil(hidden.last?.clarity)
        let shown = feed(makeCoach { $0.baselineClarity = clear; $0.showsClarity = true }, mic: crisp(12), desktop: quietDesktop(seconds: 13))
        XCTAssertEqual(shown.last?.clarity ?? 0, 0.5, accuracy: 0.15)
    }

    func testRemoteSpeechNeverFeedsClarity() {
        let voice = crisp(12)
        let run = feed(makeCoach(), mic: Synth.delayed(voice, seconds: 0.04, gainDB: -18), desktop: voice)
        XCTAssertTrue(run.samples(.clarity).allSatisfy { $0.values.isEmpty })
    }

    func testFlatPitchTriggersMonotoneInShadowAndLivelyPitchDoesNot() {
        let flat = Synth.noise(seconds: 1, db: -65, seed: 5) + speech(seconds: 20)
        let flatRun = feed(makeCoach(), mic: flat, desktop: quietDesktop(seconds: 21))
        XCTAssertLessThan(flatRun.samples(.melody).last?.values["spanST"] ?? 99, 3)
        XCTAssertEqual(flatRun.triggers(.melody).first?.note, "shadow")
        let lively = Synth.noise(seconds: 1, db: -65, seed: 5)
            + Synth.voice(f0: { 130 + 40 * sin(2 * .pi * 0.4 * $0) }, syllablesPerSecond: 4, seconds: 20)
        let livelyRun = feed(makeCoach(), mic: lively, desktop: quietDesktop(seconds: 21))
        XCTAssertGreaterThan(livelyRun.samples(.melody).last?.values["spanST"] ?? 0, 6)
        XCTAssertTrue(livelyRun.triggers(.melody).isEmpty)
    }

    func testTalkingWithoutABreakFiresRunOnOncePerRun() {
        let audio = Synth.noise(seconds: 1, db: -65, seed: 5) + speech(seconds: 24)
        let run = feed(makeCoach { $0.preset = .presentation }, mic: audio, desktop: quietDesktop(seconds: 25))
        XCTAssertEqual(run.triggers(.runOn).count, 1)
        XCTAssertGreaterThanOrEqual(run.triggers(.runOn).first?.values["runSeconds"] ?? 0, 15)
    }

    func testPausesKeepRunsShort() {
        var audio = Synth.noise(seconds: 1, db: -65, seed: 5)
        for block in 0..<5 {
            audio += speech(seconds: 5, seed: UInt64(block + 2))
            audio += Synth.noise(seconds: 1, db: -65, seed: UInt64(block + 40))
        }
        let run = feed(makeCoach { $0.preset = .presentation }, mic: audio, desktop: quietDesktop(seconds: 31))
        XCTAssertTrue(run.triggers(.runOn).isEmpty)
        XCTAssertGreaterThan(run.samples(.runOn).last?.values["pausesPerMinute"] ?? 0, 6)
        XCTAssertEqual(run.samples(.runOn).last?.values["medianPause"] ?? 0, 1.0, accuracy: 0.25)
    }

    func testOldBaselineFileStillDecodes() throws {
        let old = #"{"levels":{"Desk mic":[-24,-25,-23]},"rates":{"en":[4.8,5.0,4.9]}}"#
        let baseline = try JSONDecoder().decode(CoachBaseline.self, from: Data(old.utf8))
        XCTAssertEqual(baseline.rate(language: "en"), 4.9)
        XCTAssertEqual(baseline.level(mic: "Desk mic"), -24)
        XCTAssertNil(baseline.clarity(mic: "Desk mic"))
    }

    func testBaselineKeepsClarityPerMicrophone() {
        var baseline = CoachBaseline()
        for step in 0..<3 {
            let levels = ClarityLevels(contrastDB: 10 + Double(step), crispDB: -30 - Double(step))
            baseline.record(CoachSessionSummary(language: "en", ownSpeechSeconds: 200, articulationRate: 4.8, levelDB: -24, clarity: levels), mic: "Desk mic")
        }
        XCTAssertEqual(baseline.clarity(mic: "Desk mic"), ClarityLevels(contrastDB: 11, crispDB: -31))
        XCTAssertNil(baseline.clarity(mic: "Headset"))
    }
}
