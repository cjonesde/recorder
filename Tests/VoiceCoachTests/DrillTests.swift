import XCTest
@testable import VoiceCoach

final class DrillTests: XCTestCase {
    private let pair = [
        DrillTarget(word: "think", rivals: ["sink"], category: .th),
        DrillTarget(word: "sink", rivals: ["think"], category: .th),
    ]

    private var items: [DrillItem] {
        [
            DrillItem(id: "words", text: "Think. Sink.", targets: pair),
            DrillItem(id: "contrast", text: "I said sink, not think.", targets: pair),
        ]
    }

    private func states(_ progress: DrillProgress) -> [TokenState] { progress.tokens.map(\.state) }

    func testTokensDropPunctuationCaseAndSpellOutDigits() {
        XCTAssertEqual(SpeechText.tokens("I said 3, not Tree!"), ["i", "said", "three", "not", "tree"])
        XCTAssertEqual(SpeechText.tokens("Don’t stop, it's fine."), ["dont", "stop", "its", "fine"])
    }

    func testHomophonesCountAsTheSameWord() {
        XCTAssertEqual(SpeechText.tokens("piece"), SpeechText.tokens("peace"))
        XCTAssertEqual(SpeechText.tokens("write"), SpeechText.tokens("right"))
    }

    func testNothingHeardLeavesEverythingPending() {
        let progress = DrillMatcher(items: items).progress(final: "", hypothesis: "")
        XCTAssertTrue(states(progress).allSatisfy { $0 == .pending })
        XCTAssertEqual(progress.currentItem, 0)
        XCTAssertEqual(progress.itemsRead, 0)
    }

    func testCleanReadingMarksEveryWordHeard() {
        let progress = DrillMatcher(items: items).progress(final: "Think. Sink. I said sink, not think.", hypothesis: "")
        XCTAssertTrue(states(progress).allSatisfy { $0 == .heard })
        XCTAssertNil(progress.currentItem)
        XCTAssertEqual(progress.itemsRead, 2)
        XCTAssertEqual(progress.targetsScored, 4)
        XCTAssertEqual(progress.targetsHeard, 4)
    }

    func testRivalWordIsASlipOnTheTarget() {
        let progress = DrillMatcher(items: items).progress(final: "Sink. Sink.", hypothesis: "")
        XCTAssertEqual(Array(states(progress).prefix(2)), [.slip("sink"), .heard])
        XCTAssertEqual(states(progress)[2], .pending)
        XCTAssertEqual(progress.currentItem, 1)
    }

    func testUnrelatedWordIsOtherAndSkippedWordIsMissed() {
        let matcher = DrillMatcher(items: [DrillItem(id: "s", text: "Three thousand things happened on Thursday.")])
        let progress = matcher.progress(final: "Three thousand kings on Thursday", hypothesis: "")
        XCTAssertEqual(states(progress), [.heard, .heard, .other("kings"), .missed, .heard, .heard])
    }

    func testAMisheardWordLandsOnTheExpectedWordItResembles() {
        XCTAssertGreaterThan(DrillMatcher.affinity("things", "kings"), DrillMatcher.affinity("happened", "kings"))
        XCTAssertEqual(DrillMatcher.affinity("think", "think"), 1)
        XCTAssertEqual(DrillMatcher.affinity("wine", ""), 0)
    }

    func testHypothesisMarksWordsTentativelyUntilTheyAreFinal() {
        let matcher = DrillMatcher(items: items)
        let live = matcher.progress(final: "Think.", hypothesis: "sink I said")
        XCTAssertEqual(live.tokens.map(\.tentative), [false, true, true, true, false, false, false])
        XCTAssertEqual(live.currentItem, 0)
        XCTAssertEqual(live.targetsScored, 1)
        let settled = matcher.progress(final: "Think. Sink. I said", hypothesis: "")
        XCTAssertEqual(settled.tokens.map(\.tentative), [Bool](repeating: false, count: 7))
        XCTAssertEqual(settled.currentItem, 1)
        XCTAssertEqual(settled.itemsRead, 1)
    }

    func testExtraWordsBetweenItemsDoNotShiftTheAlignment() {
        let progress = DrillMatcher(items: items).progress(final: "Okay think sink um I said sink not think", hypothesis: "")
        XCTAssertTrue(states(progress).allSatisfy { $0 == .heard })
    }

    func testOutcomeCountsTargetsPerCategoryAndListsMisses() {
        let outcome = DrillMatcher(items: items).outcome(final: "Sink. Sink. I said sink, not think.")
        XCTAssertEqual(outcome.items, 2)
        XCTAssertEqual(outcome.itemsRead, 2)
        XCTAssertEqual(outcome.targets, 4)
        XCTAssertEqual(outcome.targetsHeard, 3)
        XCTAssertEqual(outcome.byCategory[.th], CategoryScore(scored: 4, correct: 3))
        XCTAssertEqual(outcome.misses, [DrillMiss(word: "think", heardAs: "sink", category: .th, isSlip: true)])
        XCTAssertEqual(outcome.targetAccuracy ?? 0, 0.75, accuracy: 0.001)
        XCTAssertEqual(outcome.wordAccuracy ?? 0, 6.0 / 7.0, accuracy: 0.001)
    }

    func testOutcomeSurvivesJSON() throws {
        let outcome = DrillMatcher(items: items).outcome(final: "Sink. Sink.")
        let data = try JSONEncoder().encode(outcome)
        XCTAssertEqual(try JSONDecoder().decode(DrillOutcome.self, from: data), outcome)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"th\":{"))
    }

    func testDeckCollectsSlipsAndRetiresAWordAfterThreeCleanReadings() {
        var deck = PersonalDeck()
        let matcher = DrillMatcher(items: items)
        deck.record(matcher.outcome(final: "Sink. Sink."))
        XCTAssertEqual(deck.due(), ["think"])
        XCTAssertEqual(deck.entries["think"]?.heardAs, "sink")
        deck.record(matcher.outcome(final: "Think. Sink."))
        deck.record(matcher.outcome(final: "Sink. Sink."))
        XCTAssertEqual(deck.entries["think"]?.lapses, 2)
        XCTAssertEqual(deck.entries["think"]?.streak, 0)
        for _ in 0..<3 { deck.record(matcher.outcome(final: "Think. Sink.")) }
        XCTAssertEqual(deck.count, 0)
    }

    func testDeckOrdersByLapsesAndFiltersByCategory() {
        var deck = PersonalDeck()
        let wv = [DrillTarget(word: "wine", rivals: ["vine"], category: .wv), DrillTarget(word: "vine", rivals: ["wine"], category: .wv)]
        let wine = DrillMatcher(items: [DrillItem(id: "w", text: "Wine. Vine.", targets: wv)])
        let think = DrillMatcher(items: items)
        deck.record(wine.outcome(final: "Vine. Vine."))
        deck.record(think.outcome(final: "Sink. Sink."))
        deck.record(think.outcome(final: "Sink. Sink."))
        XCTAssertEqual(deck.due(), ["think", "wine"])
        XCTAssertEqual(deck.due(.wv), ["wine"])
    }

    func testEveryAccentCategoryHasPairsWithDistinctWords() {
        for category in DrillCatalog.accentCategories {
            let pairs = DrillCatalog.pairs[category] ?? []
            XCTAssertGreaterThanOrEqual(pairs.count, 6, category.rawValue)
            for pair in pairs {
                XCTAssertNotEqual(SpeechText.tokens(pair.target), SpeechText.tokens(pair.rival), "\(pair.target) and \(pair.rival) read as the same word")
                XCTAssertEqual(SpeechText.tokens(pair.target).count, 1)
                XCTAssertEqual(SpeechText.tokens(pair.rival).count, 1)
            }
        }
    }

    func testPairSessionIsRepeatableAndEveryTargetIsFoundInItsItem() throws {
        for category in DrillCatalog.accentCategories {
            var first = SplitMix64(seed: 4)
            var second = SplitMix64(seed: 4)
            let session = try XCTUnwrap(DrillCatalog.pairSession(category, count: 4, random: &first))
            XCTAssertEqual(session, DrillCatalog.pairSession(category, count: 4, random: &second))
            XCTAssertEqual(session.items.filter { $0.id.hasSuffix("-words") }.count, 4)
            let matcher = DrillMatcher(items: session.items)
            let expectedTargets = session.items.reduce(0) { $0 + $1.targets.count }
            XCTAssertEqual(matcher.expected.filter { $0.category != nil }.count, expectedTargets, category.rawValue)
        }
        var random = SplitMix64(seed: 1)
        XCTAssertNil(DrillCatalog.pairSession(.twister, random: &random))
    }

    func testPairSessionPutsDueWordsFirst() throws {
        var random = SplitMix64(seed: 9)
        let session = try XCTUnwrap(DrillCatalog.pairSession(.th, due: ["breathe"], count: 3, random: &random))
        XCTAssertTrue(session.items[0].targets.contains { $0.word == "breathe" })
    }

    func testReadingAPairSessionAloudScoresEveryTarget() throws {
        var random = SplitMix64(seed: 2)
        let session = try XCTUnwrap(DrillCatalog.pairSession(.wv, count: 5, random: &random))
        let outcome = DrillMatcher(items: session.items).outcome(final: session.items.map(\.text).joined(separator: " "))
        XCTAssertEqual(outcome.itemsRead, session.items.count)
        XCTAssertEqual(outcome.targetAccuracy, 1)
        XCTAssertEqual(outcome.wordAccuracy, 1)
    }

    func testTwistersComeInBothLanguagesAndFallBackToEnglish() {
        XCTAssertTrue(DrillCatalog.twisterSession(language: "de-DE").items[0].text.contains("Fischers"))
        XCTAssertEqual(DrillCatalog.twisterSession(language: "fr").language, "en")
        XCTAssertEqual(DrillCatalog.twisterSession(language: "en").items.count, 16)
    }

    func testScriptSessionSplitsSentencesAndVoiceCheckHasAPassage() {
        let session = DrillCatalog.scriptSession(text: "Good morning. Today I want to show three things!\nFirst: the plan?", language: "en-US")
        XCTAssertEqual(session.items.map(\.text), ["Good morning", "Today I want to show three things", "First: the plan"])
        XCTAssertEqual(session.language, "en")
        XCTAssertGreaterThan(DrillCatalog.voiceCheckSession(language: "de").items.count, 2)
    }
}
