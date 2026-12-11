import XCTest
import VoiceCoach
@testable import Recorder

@MainActor
final class TrainingStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("training-store-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func result(_ plan: TrainingPlan, lines: [String] = [], seconds: Double = 14) throws -> TrainingResult {
        var config = CoachConfig(language: "en")
        config.training = plan
        let coach = VoiceCoach(config: config)
        let rate = 16_000.0
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        for index in samples.indices {
            let t = Double(index) / rate
            let syllable = t.truncatingRemainder(dividingBy: 0.25) / 0.25
            let envelope = syllable < 0.6 ? 0.5 * (1 - cos(2 * .pi * syllable / 0.6)) : 0
            samples[index] = Float(0.2 * (0.1 + 0.9 * envelope) * sin(2 * .pi * 130 * t))
        }
        let quiet = [Float](repeating: 0, count: samples.count)
        var offset = 0
        while offset < samples.count {
            let end = min(offset + 1600, samples.count)
            samples[offset..<end].withUnsafeBufferPointer { coach.ingest(.mic, $0, sampleRate: rate) }
            quiet[offset..<end].withUnsafeBufferPointer { coach.ingest(.desktop, $0, sampleRate: rate) }
            _ = coach.advance()
            offset = end
        }
        for (index, text) in lines.enumerated() {
            coach.ingest(CoachLine(time: Double(index), text: text, isOwn: true, end: Double(index) + 1))
        }
        return try XCTUnwrap(coach.trainingResult())
    }

    func testTakesLandInHistoryAndSurviveAReload() throws {
        let store = TrainingStore(directory: directory)
        store.finish(try result(TrainingScenario.stage.plan(language: "en")), mic: "Desk mic")
        XCTAssertEqual(store.history.records(for: "stage").count, 1)
        XCTAssertEqual(TrainingStore(directory: directory).history.records(for: "stage").count, 1)
    }

    func testDrillSlipsFeedTheDeck() throws {
        let pair = [DrillTarget(word: "think", rivals: ["sink"], category: .th), DrillTarget(word: "sink", rivals: ["think"], category: .th)]
        let session = DrillSession(id: "pairs-th", title: "th", category: .th, language: "en", items: [DrillItem(id: "words", text: "Think. Sink.", targets: pair)])
        let store = TrainingStore(directory: directory)
        store.finish(try result(.drill(session), lines: ["Sink. Sink."]), mic: "Desk mic")
        XCTAssertEqual(store.deck.due(.th), ["think"])
        XCTAssertEqual(TrainingStore(directory: directory).deck.due(), ["think"])
    }

    func testVoiceCheckBuildsAProfilePerMicrophoneAndStaysOutOfHistory() throws {
        let store = TrainingStore(directory: directory)
        store.finish(try result(.voiceCheck(.normal, language: "en"), seconds: 30), mic: "Desk mic")
        XCTAssertNotNil(store.profile(mic: "Desk mic")?.rate)
        XCTAssertNil(store.profile(mic: "Headset"))
        XCTAssertTrue(store.history.records.isEmpty)
        XCTAssertNotNil(TrainingStore(directory: directory).profile(mic: "Desk mic")?.levelDB)
        store.forgetProfile(mic: "Desk mic")
        XCTAssertNil(TrainingStore(directory: directory).profile(mic: "Desk mic"))
    }
}
