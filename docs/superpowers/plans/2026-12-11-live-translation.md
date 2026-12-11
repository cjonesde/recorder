# Live Translation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An optional, on-device live translation shown side by side with the live transcript, translating the sentence in progress while it is spoken.

**Architecture:** A main-actor `LiveTranslator` reads `live.confirmedLines` and `live.hypothesis` through closures (the voice coach's pattern in `RecorderModel.startCoach`), keys every translation by line id, and talks to Apple's classic translation model through a small `TranslationBackend` protocol so tests run on a fake. `RecorderModel` starts and stops it with the recording, the panel pairs each line with its translation in a 560 pt wide layout, and Settings gets a Translation tab where languages are downloaded ahead of a meeting.

**Tech Stack:** Swift 6.2 toolchain, macOS 26, SwiftPM, XCTest, SwiftUI, Translation framework (`TranslationSession`, `LanguageAvailability`, `translationTask`), NaturalLanguage (`NLLanguageRecognizer`).

**Spec:** `docs/superpowers/specs/2026-12-11-live-translation-design.md`

**Origin:** the spec above, and the user's saved picks on the mockup page https://claude.ai/artifact/KcrFVYhJNx6VLZMDrAnqsR (side by side, translate while speaking, English, live only).

**Evals:**
- [ ] Functional: with translation on, a recording shows each line's translation beside it and the sentence in progress translated while spoken (Tasks 5, 6, 11).
- [ ] Functional: languages can be downloaded in Settings > Translation with no recording running, and the idle panel says which are ready (Tasks 8, 10, 11).
- [ ] Regression: `transcript.md` and `transcript.json` are byte-identical with translation on and off; no translated text lands in any file (Task 9).
- [ ] Regression: the training picker still offers only `TranscriptionLanguage.options` (Task 2).
- [ ] Edge: a failing or missing translation never touches the transcript; stale results after a language change or Save are dropped (Tasks 5, 7).
- [ ] Performance: German and Portuguese to English have a median under 0.3 s after warm-up on this Mac (Task 4, opt-in).

## Global Constraints

- macOS 26 stays the minimum. The Translation framework needs no entitlement.
- Every `TranslationSession` and `LanguageAvailability` passes `preferredStrategy: .lowLatency` (apps built with the 26.4 SDK otherwise get the Apple Intelligence model).
- Translation uses only `TranslationSession(installedSource:target:preferredStrategy:)`, which can never download. Downloads happen only through SwiftUI `translationTask` plus `prepareTranslation()`, after the user clicks a Download button in Settings.
- No translated text is written anywhere: `transcript.md`, `transcript.json`, `debug.json`, logs, `os_log`, the clipboard. Debug output carries numbers only.
- A translation error or delay never reaches the live engine, the session result or the saved transcript.
- No model is loaded in Recorder's process.
- No code comments in new or changed code (repository owner's rule). Explanations go in commit messages.
- No em dashes and no `--` used as punctuation in prose, UI strings, commit messages or docs.
- The `Recorder` target stays in Swift 5 language mode.
- Tests: `swift test -c release -j 4` (use `-j 2` when the Mac is busy). All existing tests keep passing.
- Git identity for commits and pushes: `cjonesde` (`git config user.name` must print `cjonesde`). Work on branch `live-translation`.
- Manual app checks follow `.claude/skills/run-recorder/SKILL.md`: never kill a running Recorder; pressing Record, switching translation in the real app or clicking Download needs the user's go-ahead.
- Tests that set a persisted switch restore `UserDefaults` afterwards, following the save-and-restore pattern in `Tests/RecorderTests/DiagnosticsRecorderTests.swift:215-230`.

## Review Focus

1. A translation that arrives after the reading language changed must not appear under the new language. Test: `testAResultThatArrivesAfterTheReadingLanguageChangedIsDropped` (Task 7).
2. A translation that arrives after Save or Trash must not appear, be counted or change the revision. Test: `testAResultThatArrivesAfterStopIsDropped` (Task 7).
3. Lines that are blank or only punctuation ("…", "?") are never sent. Test: `testEngineMarkersAndBlankLinesAreNeverSent` (Task 5).
4. A hypothesis that grows into a long monologue keeps exactly one request in flight and sends only the newest text. Test: `testAVeryLongHypothesisStillHasOneRequestInFlight` (Task 6).
5. The reading language itself is not downloaded, so every pair is missing: the notice names the pair, and the idle line says nothing is ready. Tests: `testAMissingLanguageShowsTheNoticeAndRetriesLater` (Task 7), `testReadinessWhenNothingIsDownloaded` (Task 8).

## File Structure

| File | Responsibility |
| --- | --- |
| `Sources/Recorder/Translation/TranslationLanguages.swift` (new) | Reading-language list, speech-to-translation codes, the Portuguese rule, per-language status for Settings |
| `Sources/Recorder/Translation/LineLanguageDetector.swift` (new) | Per-line language detection for Nemotron and Parakeet |
| `Sources/Recorder/Translation/TranslationBackend.swift` (new) | Backend protocol and the real `AppleTranslationBackend` |
| `Sources/Recorder/Translation/LiveTranslator.swift` (new) | Queue, cache by line id, hypothesis coalescing, notices, stats |
| `Sources/Recorder/Translation/TranslationRows.swift` (new) | Pairs lines and hypothesis with their translation cells for the panel |
| `Sources/Recorder/Translation/TranslationPreferences.swift` (new) | The Settings > Translation tab |
| `Sources/Recorder/LocalTranscription.swift` | `TranscriptionLanguage.speechOptions`, `speechSelection(for:)`; `sessionLanguage` readable |
| `Sources/Recorder/TranscriptLine.swift` | `isEngineMarker` |
| `Sources/Recorder/Preferences.swift` | `translationEnabled`, `readingLanguage` |
| `Sources/Recorder/RecorderModel.swift` | Owns the translator, starts and stops it, width rule, readiness, debug numbers |
| `Sources/Recorder/RecorderPanel.swift` | Switch and picker, wide layout, notice, idle status line |
| `Sources/Recorder/PreferencesView.swift`, `PreferencesWindowController.swift` | Tab selection so the panel can open the Translation tab |
| `Sources/Recorder/DiagnosticsRecorder.swift`, `DebugReport.swift`, `DebugDrawerView.swift` | Translation numbers in the drawer and `debug.json` |
| `README.md` | Short privacy section |

---

### Task 1: Spike, resize the menu-bar panel while it is open

The design's top open risk. Nothing from this task's code is committed; only the outcome is.

**Files:**
- Temporarily modify: `Sources/Recorder/RecorderPanel.swift:27,95`
- Modify: `docs/superpowers/specs/2026-12-11-live-translation-design.md` (section "Open risks", first bullet)

**Interfaces:**
- Produces: the width rule Task 8 implements as `RecorderModel.usesWideLayout`. Rule A (resize works): `translator.isActive`. Rule B (fallback): `translationEnabled && liveTranscriptionEnabled`.

- [ ] **Step 1: Check that no Recorder is running**

Run: `pgrep -x Recorder || echo none`
Expected: `none`. If a PID prints, stop and ask the user to quit Recorder (it may be recording a meeting).

- [ ] **Step 2: Add the throwaway resize**

In `RecorderPanel`, add `@State private var spikeWide = false`, change `.frame(width: panelWidth)` to `.frame(width: spikeWide ? 560 : panelWidth)`, and add `.task { try? await Task.sleep(for: .seconds(3)); spikeWide = true; try? await Task.sleep(for: .seconds(5)); spikeWide = false }` to the outer `VStack`.

- [ ] **Step 3: Build, launch and record the window frame over ten seconds**

Run: `bash .claude/skills/run-recorder/scripts/launch.sh`, then `bash .claude/skills/run-recorder/scripts/open-panel.sh "$TMPDIR/spike-1.png"` and, in the same shell command, a loop that prints `position of window 1` and `size of window 1` of process "Recorder" every 0.5 s for 10 s, taking `open-panel.sh "$TMPDIR/spike-2.png"` at about 5 s and `open-panel.sh "$TMPDIR/spike-3.png"` at about 9.5 s.
Expected for rule A: the width goes from about 364 to about 584 and back, the window count stays 1, the panel stays under the menu-bar icon and inside the screen, and the three screenshots show no clipped content. Anything else (the panel closes, jumps away from the icon, clips, or keeps its old width) means rule B.

- [ ] **Step 4: Remove the spike**

Undo the three spike edits with the Edit tool.
Run: `git diff --stat Sources/Recorder/RecorderPanel.swift`
Expected: no output.

- [ ] **Step 5: Record the outcome**

Replace the first "Open risks" bullet with what was measured (widths, position, screenshots seen) and the chosen rule (A or B).

```bash
git add docs/superpowers/specs/2026-12-11-live-translation-design.md
git commit -m "Record how the menu-bar panel behaves when its width changes while open"
```

---

### Task 2: Speech languages with Portuguese, translation language codes

**Files:**
- Modify: `Sources/Recorder/LocalTranscription.swift:55-68` (`TranscriptionLanguage`)
- Modify: `Sources/Recorder/Preferences.swift:73-79` (`language` getter)
- Modify: `Sources/Recorder/RecorderPanel.swift:400-411` (`languagePicker`)
- Modify: `Sources/Recorder/PreferencesView.swift:137-140` (Language picker)
- Create: `Sources/Recorder/Translation/TranslationLanguages.swift`
- Test: `Tests/RecorderTests/TranslationLanguagesTests.swift`

**Interfaces:**
- Produces:
  - `TranscriptionLanguage.speechOptions: [(id: String, label: String)]` (= `options` + `("pt-BR", "Portuguese (Brazil)")`, `("pt-PT", "Portuguese (Portugal)")`)
  - `TranscriptionLanguage.speechSelection(for stored: String, preferred: String = Locale.preferredLanguages.first ?? "en") -> String`
  - `struct ReadingLanguage: Identifiable, Equatable { let id: String; let label: String }`
  - `enum TranslationLanguages` with `static let reading: [ReadingLanguage]`, `static let defaultTarget = "en"`, `static func code(forSpeech identifier: String) -> String`, `static func sameLanguage(_ a: String, _ b: String) -> Bool`, `static func portugueseSource(speechSetting: String, installed: Set<String>) -> String?`, `static func label(for code: String) -> String`

- [ ] **Step 1: Write the failing tests**

```swift
func testSpeechLanguagesAddBothPortugueseVariantsAndLeaveTrainingOptionsAlone() {
    XCTAssertEqual(TranscriptionLanguage.options.map(\.id), ["de-DE", "en-US", "fr-FR", "es-ES", "it-IT"])
    XCTAssertEqual(TranscriptionLanguage.speechOptions.map(\.id), ["de-DE", "en-US", "fr-FR", "es-ES", "it-IT", "pt-BR", "pt-PT"])
}

func testSpeechSelectionPrefersAnExactMatch() {
    XCTAssertEqual(TranscriptionLanguage.speechSelection(for: "pt-PT"), "pt-PT")
    XCTAssertEqual(TranscriptionLanguage.speechSelection(for: "pt-BR"), "pt-BR")
    XCTAssertEqual(TranscriptionLanguage.speechSelection(for: "pt"), "pt-BR")
    XCTAssertEqual(TranscriptionLanguage.speechSelection(for: "", preferred: "pt-PT"), "pt-PT")
    XCTAssertEqual(TranscriptionLanguage.speechSelection(for: "de-AT"), "de-DE")
    XCTAssertEqual(TranscriptionLanguage.selection(for: "pt-PT"), "en-US")
}

func testTranslationCodesFollowApplesPortugueseSplit() {
    XCTAssertEqual(TranslationLanguages.code(forSpeech: "de-DE"), "de")
    XCTAssertEqual(TranslationLanguages.code(forSpeech: "en-US"), "en")
    XCTAssertEqual(TranslationLanguages.code(forSpeech: "pt-BR"), "pt")
    XCTAssertEqual(TranslationLanguages.code(forSpeech: "pt-PT"), "pt-PT")
    XCTAssertTrue(TranslationLanguages.sameLanguage("en", "en-US"))
    XCTAssertTrue(TranslationLanguages.sameLanguage("pt", "pt-PT"))
    XCTAssertFalse(TranslationLanguages.sameLanguage("de", "en"))
}

func testPortugueseSourcePrefersTheSpeechSettingThenBrazil() {
    XCTAssertEqual(TranslationLanguages.portugueseSource(speechSetting: "pt-PT", installed: ["pt", "pt-PT"]), "pt-PT")
    XCTAssertEqual(TranslationLanguages.portugueseSource(speechSetting: "pt-PT", installed: ["pt"]), "pt")
    XCTAssertEqual(TranslationLanguages.portugueseSource(speechSetting: "de-DE", installed: ["pt", "pt-PT"]), "pt")
    XCTAssertEqual(TranslationLanguages.portugueseSource(speechSetting: "de-DE", installed: ["pt-PT"]), "pt-PT")
    XCTAssertNil(TranslationLanguages.portugueseSource(speechSetting: "pt-BR", installed: []))
}

func testReadingLanguagesIncludeGermanEnglishAndBothPortuguese() {
    XCTAssertEqual(TranslationLanguages.reading.map(\.id), ["en", "de", "pt", "pt-PT", "fr", "es", "it"])
    XCTAssertEqual(TranslationLanguages.defaultTarget, "en")
    XCTAssertEqual(TranslationLanguages.label(for: "pt-PT"), "Portuguese (Portugal)")
    XCTAssertEqual(TranslationLanguages.label(for: "pt"), "Portuguese (Brazil)")
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter TranslationLanguagesTests`
Expected: build failure, `speechOptions` and `TranslationLanguages` not found.

- [ ] **Step 3: Implement**

`speechSelection` tries an exact match in `speechOptions`, then the first two-letter prefix match, then `"en-US"`. `selection(for:)` stays unchanged, because `Preferences.trainingLanguage` uses it and the training picker must not gain Portuguese. `label(for:)` searches `speechOptions`. `Preferences.language` switches to `speechSelection`. The panel's `languagePicker` and the Transcription tab's Language picker iterate `speechOptions`; `Training/TrainingWindow.swift` keeps `options`. `code(forSpeech:)` maps `pt-PT` to `pt-PT`, `pt-BR` to `pt`, and everything else to its part before `-`.

- [ ] **Step 4: Check the other consumers of the speech language accept Portuguese**

Run: `grep -rn 'transcriptionLanguage.prefix\|language.prefix(2)\|live.language' Sources/Recorder`
Expected: every hit takes the two-letter prefix, which is `pt` for both variants; WhisperKit and the coach accept `pt` (the coach only enables its English-specific checks for `en`).

- [ ] **Step 5: Run the tests to verify they pass, then the whole suite**

Run: `swift test -c release -j 4 --filter TranslationLanguagesTests` then `swift test -c release -j 4`
Expected: PASS, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/Recorder/Translation/TranslationLanguages.swift Sources/Recorder/LocalTranscription.swift Sources/Recorder/Preferences.swift Sources/Recorder/RecorderPanel.swift Sources/Recorder/PreferencesView.swift Tests/RecorderTests/TranslationLanguagesTests.swift
git commit -m "Offer both Portuguese variants as speech languages and map languages for translation"
```

---

### Task 3: Line language detection

**Files:**
- Create: `Sources/Recorder/Translation/LineLanguageDetector.swift`
- Test: `Tests/RecorderTests/LineLanguageDetectorTests.swift`

**Interfaces:**
- Produces: `struct LineLanguageDetector { static let candidates: [NLLanguage]; static let minimumWords = 3; static let minimumConfidence = 0.5; func language(of text: String) -> String? }`, returning `NLLanguage.rawValue` (`"de"`, `"en"`, `"pt"`, ...) or nil.

- [ ] **Step 1: Write the failing tests**

```swift
func testFullSentencesAreLabelled() {
    let detector = LineLanguageDetector()
    XCTAssertEqual(detector.language(of: "Wir müssen bis Freitag entscheiden, ob wir den Vertrag verlängern."), "de")
    XCTAssertEqual(detector.language(of: "Precisamos decidir até sexta-feira se renovamos o contrato."), "pt")
    XCTAssertEqual(detector.language(of: "We need to decide by Friday whether we renew the contract."), "en")
}

func testShortLinesAreNotJudged() {
    let detector = LineLanguageDetector()
    XCTAssertNil(detector.language(of: "Okay"))
    XCTAssertNil(detector.language(of: "Ja, genau."))
    XCTAssertNil(detector.language(of: ""))
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter LineLanguageDetectorTests`
Expected: build failure, `LineLanguageDetector` not found.

- [ ] **Step 3: Implement**

`candidates` = `[.english, .german, .portuguese, .french, .spanish, .italian]`, set as `languageConstraints` on a fresh `NLLanguageRecognizer` per call. Return nil when the text has fewer than `minimumWords` words or the top entry of `languageHypotheses(withMaximum: 1)` is below `minimumConfidence`.

- [ ] **Step 4: Run them to verify they pass**

Run: `swift test -c release -j 4 --filter LineLanguageDetectorTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Translation/LineLanguageDetector.swift Tests/RecorderTests/LineLanguageDetectorTests.swift
git commit -m "Detect the language of a transcript line on device"
```

---

### Task 4: Translation backend

**Files:**
- Create: `Sources/Recorder/Translation/TranslationBackend.swift`
- Create: `Tests/RecorderTests/FakeTranslationBackend.swift`
- Test: `Tests/RecorderTests/TranslationFrameworkVerificationTests.swift` (opt-in)

**Interfaces:**
- Produces:
  - `enum TranslationAvailability: Equatable, Sendable { case installed, downloadable, unsupported }`
  - `@MainActor protocol TranslationBackend: AnyObject { func availability(from source: String, to target: String) async -> TranslationAvailability; func translate(_ text: String, from source: String, to target: String) async throws -> String; func warm(from source: String, to target: String) async; func reset() }`
  - `@MainActor final class AppleTranslationBackend: TranslationBackend`
  - Test double `@MainActor final class FakeTranslationBackend: TranslationBackend` with `var unavailable: [String: TranslationAvailability]` (key `"\(source)>\(target)"`, absent means `.installed`), `var failingTexts: Set<String>`, `var holds = false`, `func release()`, `private(set) var requests: [(text: String, source: String, target: String)]`, `private(set) var resets = 0`, `let clock: FakeClock`, `var secondsPerRequest = 0.05`, `init(clock: FakeClock = FakeClock())`. `translate` returns `"[\(target)] \(text)"`, advances `clock.now` by `secondsPerRequest`, and suspends while `holds` is true until `release()`. `warm` records nothing and does not advance the clock. `final class FakeClock { var now: TimeInterval = 0 }`.

- [ ] **Step 1: Write the opt-in verification test**

```swift
func testGermanAndPortugueseTranslateQuicklyOnThisMac() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["RECORDER_TRANSLATION"] == "1", "set RECORDER_TRANSLATION=1 to test Apple's on-device translation")
    let backend = AppleTranslationBackend()
    var measured = 0
    for (source, sentences) in [("de", Self.german), ("pt", Self.portuguese)] {
        guard await backend.availability(from: source, to: "en") == .installed else { continue }
        await backend.warm(from: source, to: "en")
        var seconds: [Double] = []
        for sentence in sentences {
            let start = ContinuousClock.now
            let text = try await backend.translate(sentence, from: source, to: "en")
            seconds.append((ContinuousClock.now - start).seconds)
            XCTAssertFalse(text.isEmpty)
        }
        XCTAssertLessThan(seconds.sorted()[seconds.count / 2], 0.3, source)
        measured += 1
    }
    if measured == 0 { throw XCTSkip("neither German nor Portuguese is installed for translation into English") }
}
```

`Self.german` and `Self.portuguese` hold ten ordinary meeting sentences each. `.seconds` is a small `Duration` helper in the test file.

- [ ] **Step 2: Run it to verify it fails**

Run: `RECORDER_TRANSLATION=1 swift test -c release -j 4 --filter TranslationFrameworkVerificationTests`
Expected: build failure, `AppleTranslationBackend` not found.

- [ ] **Step 3: Implement the protocol, the real backend and the fake**

`AppleTranslationBackend` keeps one `TranslationSession(installedSource: Locale.Language(identifier: source), target: Locale.Language(identifier: target), preferredStrategy: .lowLatency)` per `"source>target"`, created on first use; `translate` returns `try await session.translate(text).targetText`. `availability` maps `LanguageAvailability(preferredStrategy: .lowLatency).status(from:to:)`: `.installed` to `.installed`, `.supported` to `.downloadable`, everything else to `.unsupported`. `warm` translates `"Hello"` and ignores the result and any error. `reset` drops all sessions.

- [ ] **Step 4: Run it to verify it passes**

Run: `RECORDER_TRANSLATION=1 swift test -c release -j 4 --filter TranslationFrameworkVerificationTests`
Expected: PASS on this Mac (German and both Portuguese variants are installed). Without the variable: skipped.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Translation/TranslationBackend.swift Tests/RecorderTests/FakeTranslationBackend.swift Tests/RecorderTests/TranslationFrameworkVerificationTests.swift
git commit -m "Translate through Apple's classic on-device model behind a backend protocol"
```

---

### Task 5: LiveTranslator, confirmed lines

**Files:**
- Create: `Sources/Recorder/Translation/LiveTranslator.swift`
- Modify: `Sources/Recorder/TranscriptLine.swift` (add `var isEngineMarker: Bool`)
- Test: `Tests/RecorderTests/LiveTranslatorTests.swift`

**Interfaces:**
- Consumes: `TranslationBackend`, `FakeTranslationBackend`, `FakeClock` (Task 4); `LineLanguageDetector` (Task 3); `TranslationLanguages` (Task 2).
- Produces:
  - `enum TranslationNotice: Equatable { case missingPair(source: String, target: String), failing, sameLanguage }`
  - `enum TranslationCell: Equatable { case text(String), provisional(String), empty }`
  - `struct TranslationStats: Equatable { var lines = 0; var hypotheses = 0; var failures = 0; var medianSeconds: Double?; var slowestSeconds: Double? }`
  - `@MainActor @Observable final class LiveTranslator` with `static let failuresForNotice = 3`, `init(backend: any TranslationBackend, detector: LineLanguageDetector = LineLanguageDetector(), now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime })`, `private(set) var isActive: Bool`, `private(set) var target: String`, `private(set) var notice: TranslationNotice?`, `private(set) var revision: Int`, `private(set) var stats: TranslationStats`, `func start(engine: LiveEngineKind, speechLanguage: String, target: String, lines: @escaping @MainActor () -> [TranscriptLine], hypothesis: @escaping @MainActor () -> String)`, `func refresh()`, `func settle() async`, `func stop()`, `func cell(for line: TranscriptLine) -> TranslationCell`
  - `TranscriptLine.isEngineMarker` is true for text starting with `[incomplete:` or `[unconfirmed]`.

Behaviour the tests pin: with `.apple` the source of every line is `TranslationLanguages.code(forSpeech: speechLanguage)`, and a Portuguese speech language goes through `portugueseSource` (installed variants found with `availability(from:to:)`); when no Portuguese variant is installed, the source stays `code(forSpeech: speechLanguage)` so the missing-language notice names it; with `.nemotron` and `.parakeet` it is the detector's result, a line the detector cannot judge takes the previous line's source, and the first such line takes `code(forSpeech: speechLanguage)`; a detected `"pt"` goes through `portugueseSource`. A single drain task processes new confirmed lines in order. Each result is stored by line id and bumps `revision`. A failure leaves the cell `.empty`, counts in `stats.failures`, and after `failuresForNotice` consecutive failures sets `.failing`; the next success clears it.

- [ ] **Step 1: Write the failing tests**

```swift
func testEachConfirmedLineIsTranslatedOnce() async {
    let (translator, backend) = makeTranslator()
    var lines = [line("Guten Morgen zusammen."), line("Können mich alle hören?")]
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    translator.refresh()
    await translator.settle()
    lines.append(line("Dann fangen wir an."))
    translator.refresh(); translator.refresh()
    await translator.settle()
    XCTAssertEqual(backend.requests.map(\.text), ["Guten Morgen zusammen.", "Können mich alle hören?", "Dann fangen wir an."])
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[en] Guten Morgen zusammen."))
}

func testLinesAlreadyInTheReadingLanguageGetAnEmptyCell() async {
    let (translator, backend) = makeTranslator()
    let english = line("We need to decide by Friday whether we renew the contract.")
    translator.start(engine: .parakeet, speechLanguage: "de-DE", target: "en", lines: { [english] }, hypothesis: { "" })
    translator.refresh()
    await translator.settle()
    XCTAssertTrue(backend.requests.isEmpty)
    XCTAssertEqual(translator.cell(for: english), .empty)
}

func testEngineMarkersAndBlankLinesAreNeverSent() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("[incomplete: speech recognition stopped]"), line("[unconfirmed] und dann"), line("   "), line("…"), line("?")]
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    translator.refresh()
    await translator.settle()
    XCTAssertTrue(backend.requests.isEmpty)
}

func testDetectedLanguagesAndShortLinesInheritThePreviousLine() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Wir müssen bis Freitag entscheiden, ob wir verlängern."), line("Okay"), line("Precisamos decidir até sexta-feira se renovamos.")]
    translator.start(engine: .nemotron, speechLanguage: "en-US", target: "en", lines: { lines }, hypothesis: { "" })
    translator.refresh()
    await translator.settle()
    XCTAssertEqual(backend.requests.map(\.source), ["de", "de", "pt"])
}

func testAFailingBackendLeavesTheTranscriptUntouched() async {
    let (translator, backend) = makeTranslator()
    var lines = [line("Eins zwei drei vier.")]
    backend.failingTexts = ["Eins zwei drei vier.", "Fünf sechs sieben acht.", "Neun zehn elf zwölf."]
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    translator.refresh(); await translator.settle()
    XCTAssertEqual(translator.cell(for: lines[0]), .empty)
    XCTAssertNil(translator.notice)
    lines += [line("Fünf sechs sieben acht."), line("Neun zehn elf zwölf.")]
    translator.refresh(); await translator.settle()
    XCTAssertEqual(translator.notice, .failing)
    XCTAssertEqual(translator.stats.failures, 3)
    lines.append(line("Dreizehn vierzehn fünfzehn."))
    translator.refresh(); await translator.settle()
    XCTAssertNil(translator.notice)
    XCTAssertEqual(lines.count, 4)
}

func testLinesKeepTheirTranslationsAcrossALiveTextRestart() async {
    let (translator, backend) = makeTranslator()
    let first = [line("Guten Morgen zusammen."), line("Können mich alle hören?")]
    var lines = first
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    translator.refresh(); await translator.settle()
    lines = first.map { $0.shifted(by: 30) } + [line("Dann fangen wir an.")]
    translator.refresh(); await translator.settle()
    XCTAssertEqual(backend.requests.count, 3)
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[en] Guten Morgen zusammen."))
}

func testSpeechInTheReadingLanguageSaysThereIsNothingToTranslate() async {
    let (translator, backend) = makeTranslator()
    translator.start(engine: .apple, speechLanguage: "en-US", target: "en", lines: { [self.line("Good morning everyone.")] }, hypothesis: { "" })
    translator.refresh(); await translator.settle()
    XCTAssertEqual(translator.notice, .sameLanguage)
    XCTAssertTrue(backend.requests.isEmpty)
}
```

`makeTranslator()` builds `let clock = FakeClock()`, `let backend = FakeTranslationBackend(clock: clock)` and `LiveTranslator(backend: backend, now: { clock.now })`, and returns the translator and the backend; `line(_:)` builds a `TranscriptLine(time: 0, text:, speaker: nil)`.

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: build failure, `LiveTranslator` not found.

- [ ] **Step 3: Implement**

A line is skipped (cell `.empty`, never sent) when `isEngineMarker`, when it is empty after trimming whitespace and punctuation, or when its source is `sameLanguage` as the target. `settle()` awaits the current drain task and returns at once when idle. Results are keyed by `TranscriptLine.id`, never by position.

- [ ] **Step 4: Run them to verify they pass**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Translation/LiveTranslator.swift Sources/Recorder/TranscriptLine.swift Tests/RecorderTests/LiveTranslatorTests.swift
git commit -m "Translate each confirmed transcript line once, keyed by its id"
```

---

### Task 6: LiveTranslator, the sentence in progress

**Files:**
- Modify: `Sources/Recorder/Translation/LiveTranslator.swift`
- Test: `Tests/RecorderTests/LiveTranslatorTests.swift`

**Interfaces:**
- Consumes: Task 5's `LiveTranslator`.
- Produces: `var hypothesisCell: TranslationCell` (`.provisional(text)` while the hypothesis is not empty and has a translation, otherwise `.empty`). `cell(for:)` returns `.provisional(lastHypothesisTranslation)` for the newest confirmed line while that line has no translation of its own yet.

Behaviour the tests pin: at most one hypothesis request is in flight; while it runs, only the newest hypothesis text is kept; confirmed lines waiting in the queue go before the next hypothesis request; the hypothesis source follows the same rules as lines (the detector needs `minimumWords`, otherwise the previous line's source). No pause is added between hypothesis requests: one request in flight is the pacing.

- [ ] **Step 1: Write the failing tests**

```swift
func testOnlyTheNewestHypothesisIsSentWhileOneIsInFlight() async {
    let (translator, backend) = makeTranslator()
    var hypothesis = "Wir"
    backend.holds = true
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { [] }, hypothesis: { hypothesis })
    translator.refresh()
    hypothesis = "Wir müssen"; translator.refresh()
    hypothesis = "Wir müssen bis"; translator.refresh()
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertEqual(backend.requests.map(\.text), ["Wir", "Wir müssen bis"])
    XCTAssertEqual(translator.hypothesisCell, .provisional("[en] Wir müssen bis"))
}

func testConfirmedLinesGoAheadOfTheHypothesis() async {
    let (translator, backend) = makeTranslator()
    var lines: [TranscriptLine] = []
    var hypothesis = "Guten Morgen"
    backend.holds = true
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { hypothesis })
    translator.refresh()
    lines = [line("Guten Morgen zusammen.")]
    hypothesis = "Können mich"
    translator.refresh()
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertEqual(backend.requests.map(\.text), ["Guten Morgen", "Guten Morgen zusammen.", "Können mich"])
}

func testTheLastHypothesisTranslationCoversTheNewLineUntilItsOwnArrives() async {
    let (translator, backend) = makeTranslator()
    var lines: [TranscriptLine] = []
    var hypothesis = "Wir müssen bis Freitag"
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { hypothesis })
    translator.refresh(); await translator.settle()
    backend.holds = true
    lines = [line("Wir müssen bis Freitag entscheiden.")]
    hypothesis = ""
    translator.refresh()
    XCTAssertEqual(translator.cell(for: lines[0]), .provisional("[en] Wir müssen bis Freitag"))
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[en] Wir müssen bis Freitag entscheiden."))
}

func testAVeryLongHypothesisStillHasOneRequestInFlight() async {
    let (translator, backend) = makeTranslator()
    var hypothesis = "und"
    backend.holds = true
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { [] }, hypothesis: { hypothesis })
    translator.refresh()
    for _ in 0..<300 { hypothesis += " und dann haben wir noch"; translator.refresh() }
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertEqual(backend.requests.count, 2)
    XCTAssertEqual(backend.requests.last?.text, hypothesis)
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: the four new tests fail (`hypothesisCell` not found).

- [ ] **Step 3: Implement**

- [ ] **Step 4: Run the file's tests to verify they pass**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: PASS, including Task 5's tests.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Translation/LiveTranslator.swift Tests/RecorderTests/LiveTranslatorTests.swift
git commit -m "Translate the sentence in progress, newest text first, one request at a time"
```

---

### Task 7: LiveTranslator lifecycle, missing languages and stats

**Files:**
- Modify: `Sources/Recorder/Translation/LiveTranslator.swift`
- Test: `Tests/RecorderTests/LiveTranslatorTests.swift`

**Interfaces:**
- Consumes: Tasks 5 and 6.
- Produces: `func setTarget(_ target: String)` (drops all translations, calls `backend.reset()`, translates every line again), `func retryMissing()` (re-checks availability for waiting sources and queues their lines). `start` translates the lines that already exist. `stop()` drops everything, calls `backend.reset()` (sessions live until the recording ends), sets `isActive = false` and discards results still in flight. Before a source's first request, the translator checks `availability(from:to:)`; anything but `.installed` sets `.missingPair(source:target:)` and parks that source's lines until `retryMissing()`. `start` with `.apple` calls `backend.warm` for the recording's source. Stats: `lines` and `hypotheses` count successes, latency is `now()` around each `translate`, `medianSeconds` and `slowestSeconds` over all successful requests.

Results are tagged with a generation number that `setTarget` and `stop` increase; a result from an older generation is discarded.

- [ ] **Step 1: Write the failing tests**

```swift
func testSwitchingOnMidRecordingTranslatesTheLinesAlreadyShown() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Eins zwei drei."), line("Vier fünf sechs."), line("Sieben acht neun.")]
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    await translator.settle()
    XCTAssertEqual(backend.requests.count, 3)
}

func testChangingTheReadingLanguageTranslatesAgain() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Precisamos decidir até sexta-feira.")]
    translator.start(engine: .apple, speechLanguage: "pt-BR", target: "en", lines: { lines }, hypothesis: { "" })
    await translator.settle()
    translator.setTarget("de")
    await translator.settle()
    XCTAssertEqual(backend.resets, 1)
    XCTAssertEqual(backend.requests.map(\.target), ["en", "de"])
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[de] Precisamos decidir até sexta-feira."))
}

func testAResultThatArrivesAfterTheReadingLanguageChangedIsDropped() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Precisamos decidir até sexta-feira.")]
    backend.holds = true
    translator.start(engine: .apple, speechLanguage: "pt-BR", target: "en", lines: { lines }, hypothesis: { "" })
    translator.setTarget("de")
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[de] Precisamos decidir até sexta-feira."))
}

func testAResultThatArrivesAfterStopIsDropped() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Guten Morgen zusammen.")]
    backend.holds = true
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    translator.stop()
    let revision = translator.revision
    backend.holds = false; backend.release()
    await translator.settle()
    XCTAssertFalse(translator.isActive)
    XCTAssertEqual(translator.cell(for: lines[0]), .empty)
    XCTAssertEqual(translator.revision, revision)
    XCTAssertEqual(translator.stats.lines, 0)
    XCTAssertEqual(backend.resets, 1)
}

func testAMissingLanguageShowsTheNoticeAndRetriesLater() async {
    let (translator, backend) = makeTranslator()
    let lines = [line("Precisamos decidir até sexta-feira.")]
    backend.unavailable = ["pt>en": .downloadable, "pt-PT>en": .downloadable]
    translator.start(engine: .apple, speechLanguage: "pt-BR", target: "en", lines: { lines }, hypothesis: { "" })
    await translator.settle()
    XCTAssertEqual(translator.notice, .missingPair(source: "pt", target: "en"))
    XCTAssertTrue(backend.requests.isEmpty)
    backend.unavailable = [:]
    translator.retryMissing()
    await translator.settle()
    XCTAssertNil(translator.notice)
    XCTAssertEqual(translator.cell(for: lines[0]), .text("[en] Precisamos decidir até sexta-feira."))
}

func testStatsCountLinesFailuresAndLatency() async {
    let (translator, backend) = makeTranslator()
    backend.failingTexts = ["Drei vier fünf."]
    let lines = [line("Eins zwei drei."), line("Drei vier fünf."), line("Sechs sieben acht.")]
    translator.start(engine: .apple, speechLanguage: "de-DE", target: "en", lines: { lines }, hypothesis: { "" })
    await translator.settle()
    XCTAssertEqual(translator.stats.lines, 2)
    XCTAssertEqual(translator.stats.failures, 1)
    XCTAssertEqual(translator.stats.medianSeconds ?? 0, 0.05, accuracy: 1e-9)
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: the new tests fail (`setTarget`, `retryMissing` not found).

- [ ] **Step 3: Implement**

- [ ] **Step 4: Run the file's tests to verify they pass**

Run: `swift test -c release -j 4 --filter LiveTranslatorTests`
Expected: PASS, including Tasks 5 and 6.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Translation/LiveTranslator.swift Tests/RecorderTests/LiveTranslatorTests.swift
git commit -m "Retranslate on a new reading language, wait for missing languages and drop stale results"
```

---

### Task 8: Wire the translator into the recording

**Files:**
- Modify: `Sources/Recorder/Preferences.swift` (keys `translationEnabled`, default false; `readingLanguage`, default `"en"`)
- Modify: `Sources/Recorder/LocalTranscription.swift:171` (`private var sessionLanguage` becomes `private(set) var sessionLanguage`)
- Modify: `Sources/Recorder/RecorderModel.swift` (init, properties, start and stop points listed below)
- Test: `Tests/RecorderTests/TranslationWiringTests.swift`

**Interfaces:**
- Consumes: `LiveTranslator` (Tasks 5 to 7), `AppleTranslationBackend` and `FakeTranslationBackend` (Task 4), the width rule from Task 1.
- Produces on `RecorderModel`:
  - `init(engineFactory: ..., translationBackend: any TranslationBackend = AppleTranslationBackend())` (keep the current parameters and add this one last)
  - `let translator: LiveTranslator`
  - `var translationEnabled: Bool` (persisted; turning it on during a recording starts the translator, off stops it)
  - `var readingLanguage: String` (persisted; calls `translator.setTarget` while active)
  - `var usesWideLayout: Bool` (rule A or B from Task 1)
  - `static func shouldTranslate(enabled: Bool, usesLive: Bool, isTraining: Bool) -> Bool` (true only for `enabled && usesLive && !isTraining`), called with `translationEnabled`, `live.inRecordingSession` and `activeTraining != nil`
  - `func translationReadiness() async -> TranslationReadiness` with `struct TranslationReadiness: Equatable { let ready: [String]; let speechLanguageMissing: Bool }`: `ready` lists the reading-list languages other than the target whose pair into the target is `.installed`; `speechLanguageMissing` is true when `liveEngine` is `.apple` and `code(forSpeech: transcriptionLanguage)` is neither the target nor in `ready`.

Start: at the end of `startPreparedRecording` (after `state = .recording`), when `shouldTranslate(...)` holds, call `translator.start(engine: live.engine.kind, speechLanguage: live.sessionLanguage ?? transcriptionLanguage, target: readingLanguage, lines: { live.confirmedLines }, hypothesis: { live.hypothesis })` and begin a `withObservationTracking` loop on `live.revision`, `live.confirmedLines` and `live.hypothesis` that calls `translator.refresh()`, re-armed like `watchFirstText` (`RecorderModel.swift:962-973`). Stop: `translator.stop()` in `saveAndStop`, `trashAndStop` and the capture-failure path of `startPreparedRecording`.

- [ ] **Step 1: Write the failing tests**

```swift
func testATrainingTakeIsNeverTranslated() {
    XCTAssertTrue(RecorderModel.shouldTranslate(enabled: true, usesLive: true, isTraining: false))
    XCTAssertFalse(RecorderModel.shouldTranslate(enabled: true, usesLive: true, isTraining: true))
    XCTAssertFalse(RecorderModel.shouldTranslate(enabled: true, usesLive: false, isTraining: false))
    XCTAssertFalse(RecorderModel.shouldTranslate(enabled: false, usesLive: true, isTraining: false))
}

func testTranslationFollowsTheSwitchDuringARecordingInTheRecordingsLanguage() async throws {
    let backend = FakeTranslationBackend(clock: FakeClock())
    let model = RecorderModel(engineFactory: { FakeLiveEngine(kind: $0) }, translationBackend: backend)
    model.configureCaptures()
    try await model.live.beginSession(language: "pt-PT")
    model.state = .recording
    let fake = try XCTUnwrap(model.live.engine as? FakeLiveEngine)
    fake.confirmedLines = [TranscriptLine(time: 1, text: "Precisamos decidir até sexta-feira.", speaker: nil)]
    model.translationEnabled = true
    model.translator.refresh()
    await model.translator.settle()
    XCTAssertTrue(model.translator.isActive)
    XCTAssertEqual(backend.requests.map(\.source), ["pt-PT"])
    model.translationEnabled = false
    XCTAssertFalse(model.translator.isActive)
}

func testReadinessListsReadyLanguagesAndWarnsAboutTheSpeechLanguage() async {
    let backend = FakeTranslationBackend(clock: FakeClock())
    backend.unavailable = ["pt-PT>en": .downloadable, "fr>en": .downloadable, "es>en": .unsupported, "it>en": .downloadable]
    let model = RecorderModel(engineFactory: { FakeLiveEngine(kind: $0) }, translationBackend: backend)
    model.readingLanguage = "en"
    model.transcriptionLanguage = "pt-PT"
    let readiness = await model.translationReadiness()
    XCTAssertEqual(readiness.ready, ["de", "pt"])
    XCTAssertTrue(readiness.speechLanguageMissing)
}

func testReadinessWhenNothingIsDownloaded() async {
    let backend = FakeTranslationBackend(clock: FakeClock())
    for code in ["de", "pt", "pt-PT", "fr", "es", "it"] { backend.unavailable["\(code)>en"] = .downloadable }
    let model = RecorderModel(engineFactory: { FakeLiveEngine(kind: $0) }, translationBackend: backend)
    model.readingLanguage = "en"
    let readiness = await model.translationReadiness()
    XCTAssertEqual(readiness.ready, [])
}
```

These tests set persisted switches: save and restore the touched keys (Global Constraints). The fake engine is not observable, so the tests call `refresh()` themselves.

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter TranslationWiringTests`
Expected: build failure, `translationBackend:` and `shouldTranslate` not found.

- [ ] **Step 3: Implement**

`onAppear` loads both preferences like the other switches (`RecorderModel.swift:370-380`). `usesWideLayout` implements the rule Task 1 recorded.

- [ ] **Step 4: Run them to verify they pass, then the whole suite**

Run: `swift test -c release -j 4 --filter TranslationWiringTests` then `swift test -c release -j 4`
Expected: PASS, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/Preferences.swift Sources/Recorder/LocalTranscription.swift Sources/Recorder/RecorderModel.swift Tests/RecorderTests/TranslationWiringTests.swift
git commit -m "Start live translation with the recording, in the recording's language, never for training"
```

---

### Task 9: Saved files stay identical, debug numbers only

**Files:**
- Modify: `Sources/Recorder/DiagnosticsRecorder.swift` (add `private(set) var translationSummary: [String: Double]` and `func noteTranslation(_ stats: TranslationStats)`)
- Modify: `Sources/Recorder/DebugReport.swift:128-145` (`summaryValues()` merges `translationSummary`)
- Modify: `Sources/Recorder/DebugDrawerView.swift` (one row, label `Translation`, value like `12 lines, median 0.04 s, 0 failures`, shown when `translationSummary` is not empty)
- Modify: `Sources/Recorder/RecorderModel.swift` (call `diagnostics?.noteTranslation(translator.stats)` in `sampleDiagnostics()` and before `translator.stop()` in `saveAndStop`)
- Test: `Tests/RecorderTests/ModeMatrixIntegrationTests.swift`, `Tests/RecorderTests/DebugReportTests.swift`

**Interfaces:**
- Consumes: `TranslationStats` (Task 5), the wiring from Task 8.
- Produces: `debug.json` summary keys `translationLines`, `translationHypotheses`, `translationFailures`, `translationMedianSeconds`, `translationSlowestSeconds`.

- [ ] **Step 1: Write the failing tests**

In `ModeMatrixIntegrationTests`, add `testTranslationLeavesTheSavedFilesUnchanged`: run the file's existing record-and-save flow twice with the same fake lines, once with `translationEnabled = false` and once with `true` and a `FakeTranslationBackend`, then assert `transcript.md` and `transcript.json` are byte-identical (`XCTAssertEqual(Data(contentsOf:), Data(contentsOf:))`) and that no file in the second recording folder contains the string `"[en] "`.

In `DebugReportTests`, add:

```swift
func testTranslationNumbersReachTheSummaryWithoutText() throws {
    let recorder = DiagnosticsRecorder(source: FakeMetrics([]), now: { 0 }, engine: .apple, settings: [:])
    recorder.noteTranslation(TranslationStats(lines: 12, hypotheses: 40, failures: 1, medianSeconds: 0.04, slowestSeconds: 0.09))
    let report = recorder.report(language: "de-DE")
    XCTAssertEqual(report.summary["translationLines"], 12)
    XCTAssertEqual(report.summary["translationFailures"], 1)
    XCTAssertEqual(report.summary["translationMedianSeconds"], 0.04)
}
```

`FakeMetrics` is the double the file already uses (`DebugReportTests.swift:81`); pass whatever empty reading list it accepts.

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter 'ModeMatrixIntegrationTests|DebugReportTests'`
Expected: build failure, `noteTranslation` not found.

- [ ] **Step 3: Implement**

- [ ] **Step 4: Run them to verify they pass**

Run: `swift test -c release -j 4 --filter 'ModeMatrixIntegrationTests|DebugReportTests'`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/Recorder/DiagnosticsRecorder.swift Sources/Recorder/DebugReport.swift Sources/Recorder/DebugDrawerView.swift Sources/Recorder/RecorderModel.swift Tests/RecorderTests/ModeMatrixIntegrationTests.swift Tests/RecorderTests/DebugReportTests.swift
git commit -m "Keep saved transcripts identical with translation on and report its numbers in debug"
```

---

### Task 10: Settings > Translation

**Files:**
- Create: `Sources/Recorder/Translation/TranslationPreferences.swift`
- Modify: `Sources/Recorder/PreferencesView.swift:16-35` (tab selection)
- Modify: `Sources/Recorder/PreferencesWindowController.swift:27-46` (open at a tab)
- Modify: `Sources/Recorder/Translation/TranslationLanguages.swift` (status list)
- Test: `Tests/RecorderTests/TranslationLanguagesTests.swift`

**Interfaces:**
- Consumes: `TranslationBackend` (Task 4), `RecorderModel.translationEnabled`, `readingLanguage`, `translator.retryMissing()` (Task 8).
- Produces:
  - `enum PreferencesTab: Hashable { case general, recording, transcription, speakers, coach, translation }`
  - `@MainActor @Observable final class PreferencesNavigation { var tab: PreferencesTab = .general }`, owned by `PreferencesWindowController` and injected into `PreferencesView` with `.environment`
  - `PreferencesWindowController.show(model: RecorderModel, tab: PreferencesTab = .general)` (an open window switches to `tab`)
  - `struct TranslationLanguageStatus: Identifiable, Equatable { let id: String; let label: String; let availability: TranslationAvailability }`
  - `static func statuses(target: String, backend: any TranslationBackend) async -> [TranslationLanguageStatus]` on `TranslationLanguages`: every reading-list language except the target, in list order, with the availability of its pair into the target

The tab shows: the switch ("Translate the live transcript"), the reading-language picker ("Translate into"), one row per `TranslationLanguageStatus` with its label, "Ready" or "Not downloaded" or "Not available", and a "Download" button for `.downloadable` rows, then the sentence "Translation runs on this Mac. Transcript text is not sent anywhere." The Download button sets a `TranslationSession.Configuration(source:target:preferredStrategy: .lowLatency)` that drives `.translationTask(configuration) { session in try? await session.prepareTranslation() }`; when it returns, the tab reloads the statuses and calls `model.translator.retryMissing()`. The backend for statuses is the model's (add `let translationBackend: any TranslationBackend` on `RecorderModel` if Task 8 kept it private).

- [ ] **Step 1: Write the failing test**

```swift
func testStatusesListEveryOtherLanguageAgainstTheReadingLanguage() async {
    let backend = FakeTranslationBackend(clock: FakeClock())
    backend.unavailable = ["fr>en": .downloadable, "it>en": .unsupported]
    let statuses = await TranslationLanguages.statuses(target: "en", backend: backend)
    XCTAssertEqual(statuses.map(\.id), ["de", "pt", "pt-PT", "fr", "es", "it"])
    XCTAssertEqual(statuses.first { $0.id == "fr" }?.availability, .downloadable)
    XCTAssertEqual(statuses.first { $0.id == "it" }?.availability, .unsupported)
    XCTAssertEqual(statuses.first { $0.id == "de" }?.availability, .installed)
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `swift test -c release -j 4 --filter TranslationLanguagesTests`
Expected: build failure, `statuses` not found.

- [ ] **Step 3: Implement the status list, the tab, the tab selection and `show(model:tab:)`**

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test -c release -j 4 --filter TranslationLanguagesTests`
Expected: PASS.

- [ ] **Step 5: Look at the tab in the real app**

With the user's go-ahead (Global Constraints), launch with `.claude/skills/run-recorder/scripts/launch.sh`, open Settings from the panel and take a screenshot of the Translation tab.
Expected: German and both Portuguese variants show "Ready" into English on this Mac. Do not click Download; the user may try it on French to see the macOS prompt.

- [ ] **Step 6: Commit**

```bash
git add Sources/Recorder/Translation/TranslationPreferences.swift Sources/Recorder/Translation/TranslationLanguages.swift Sources/Recorder/PreferencesView.swift Sources/Recorder/PreferencesWindowController.swift Tests/RecorderTests/TranslationLanguagesTests.swift
git commit -m "Add a Translation tab to download languages ahead of a meeting"
```

---

### Task 11: The panel

**Files:**
- Create: `Sources/Recorder/Translation/TranslationRows.swift`
- Modify: `Sources/Recorder/RecorderPanel.swift` (frame width, pickers, `liveTranscriptScroll` at 433-470, idle status line)
- Test: `Tests/RecorderTests/TranslationRowsTests.swift`

**Interfaces:**
- Consumes: `LiveTranslator.cell(for:)`, `hypothesisCell`, `notice` (Tasks 5 to 7); `RecorderModel.usesWideLayout`, `translationEnabled`, `readingLanguage`, `translationReadiness()` (Task 8); `PreferencesWindowController.show(model:tab:)` (Task 10).
- Produces:
  - `enum TranslationRowID: Hashable { case line(UUID), hypothesis }`
  - `struct TranslationRow: Identifiable, Equatable { let id: TranslationRowID; let line: TranscriptLine?; let hypothesis: String?; let translation: TranslationCell }`
  - `enum TranslationRows { static func rows(lines: [TranscriptLine], hypothesis: String, cell: (TranscriptLine) -> TranslationCell, hypothesisCell: TranslationCell) -> [TranslationRow] }`
  - `enum TranslationCopy` with `static func notice(_ notice: TranslationNotice, target: String) -> String` and `static func readiness(_ readiness: TranslationReadiness, target: String, speechLanguage: String) -> String`

Exact copy (labels come from `TranslationLanguages.label(for:)`):
- `.missingPair("pt", "en")`: `Portuguese (Brazil) to English is not downloaded.` followed by a `Settings…` button that calls `show(model:tab: .translation)`.
- `.failing`: `Translation is not responding. The transcript is unaffected.`
- `.sameLanguage` with target `en`: `Speech is already in English. Nothing to translate.`
- Idle, ready `["de", "pt"]`, target `en`: `Ready to translate into English: German, Portuguese (Brazil).`
- Idle, plus a missing speech language `pt-PT`: append ` Portuguese (Portugal) is not downloaded.`
- Idle, nothing ready: `No language is downloaded for translation into English yet.`

Layout: `.frame(width: model.usesWideLayout ? 560 : panelWidth)`. In the wide layout, the live transcript area is 170 pt high with headings "Original" and the reading language's label, then one `HStack(alignment: .top)` per `TranslationRow`: the left cell is today's line view, a 1 pt rule, then the right cell (`.text` in the line's style and selectable, `.provisional` italic and secondary like the hypothesis, `.empty` as an empty `Text("")` so rows stay aligned). The notice line sits under the right heading. Otherwise the area stays exactly as today. The `Translate` toggle and the `into` reading-language picker sit under the engine and language pickers whenever `liveTranscriptionEnabled`. The idle status line shows under them when `translationEnabled && model.state == .idle`, loaded with `.task(id: model.readingLanguage)`. The scroll-to-bottom `onChange` also watches `model.translator.revision`. The copy button keeps copying the original only.

- [ ] **Step 1: Write the failing tests**

```swift
func testEveryLineGetsARowAndTheHypothesisComesLast() {
    let lines = [TranscriptLine(time: 0, text: "Guten Morgen.", speaker: "Them"), TranscriptLine(time: 2, text: "[incomplete: stopped]", speaker: nil)]
    let rows = TranslationRows.rows(lines: lines, hypothesis: "Können mich", cell: { $0.text == "Guten Morgen." ? .text("Good morning.") : .empty }, hypothesisCell: .provisional("Can me"))
    XCTAssertEqual(rows.map(\.id), [.line(lines[0].id), .line(lines[1].id), .hypothesis])
    XCTAssertEqual(rows.map(\.translation), [.text("Good morning."), .empty, .provisional("Can me")])
}

func testNoHypothesisRowWhileNothingIsInProgress() {
    let rows = TranslationRows.rows(lines: [], hypothesis: "", cell: { _ in .empty }, hypothesisCell: .empty)
    XCTAssertTrue(rows.isEmpty)
}

func testNoticeAndReadinessCopy() {
    XCTAssertEqual(TranslationCopy.notice(.missingPair(source: "pt", target: "en"), target: "en"), "Portuguese (Brazil) to English is not downloaded.")
    XCTAssertEqual(TranslationCopy.notice(.failing, target: "en"), "Translation is not responding. The transcript is unaffected.")
    XCTAssertEqual(TranslationCopy.notice(.sameLanguage, target: "en"), "Speech is already in English. Nothing to translate.")
    XCTAssertEqual(TranslationCopy.readiness(TranslationReadiness(ready: ["de", "pt"], speechLanguageMissing: true), target: "en", speechLanguage: "pt-PT"),
                   "Ready to translate into English: German, Portuguese (Brazil). Portuguese (Portugal) is not downloaded.")
    XCTAssertEqual(TranslationCopy.readiness(TranslationReadiness(ready: [], speechLanguageMissing: false), target: "en", speechLanguage: "de-DE"),
                   "No language is downloaded for translation into English yet.")
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `swift test -c release -j 4 --filter TranslationRowsTests`
Expected: build failure, `TranslationRows` not found.

- [ ] **Step 3: Implement `TranslationRows`, `TranslationCopy` and the panel changes**

- [ ] **Step 4: Run the tests, then the whole suite**

Run: `swift test -c release -j 4 --filter TranslationRowsTests` then `swift test -c release -j 4`
Expected: PASS, 0 failures.

- [ ] **Step 5: Look at the panel**

With the user's go-ahead, launch and run `open-panel.sh` with translation on and no recording.
Expected: the idle status line `Ready to translate into English: German, Portuguese (Brazil), Portuguese (Portugal).` (or what this Mac has), the panel at 340 pt under rule A. Recording checks belong to Task 12.

- [ ] **Step 6: Commit**

```bash
git add Sources/Recorder/Translation/TranslationRows.swift Sources/Recorder/RecorderPanel.swift Tests/RecorderTests/TranslationRowsTests.swift
git commit -m "Show the translation beside the live transcript"
```

---

### Task 12: README and end-to-end checks

**Files:**
- Modify: `README.md` (a "Live translation" section)
- Modify: `docs/superpowers/2026-12-11-live-translation-handover.md` (delete it; it is untracked)

- [ ] **Step 1: Write the README section**

Four to six sentences: what the feature does and that it is off by default; that it uses Apple's on-device classic translation model and never sends text over the network; that transcript text is handed to Apple's translation service (`translationd`), whose internal retention is not documented, as with Apple's speech service; that nothing translated is saved; where languages are downloaded.

- [ ] **Step 2: Run the whole suite and the opt-in translation test**

Run: `swift test -c release -j 4` then `RECORDER_TRANSLATION=1 swift test -c release -j 4 --filter TranslationFrameworkVerificationTests`
Expected: 0 failures; the opt-in test passes.

- [ ] **Step 3: Manual checks with the user**

The user records (Record captures the microphone and system audio, so only with their go-ahead) a short clip with each engine with translation on: Apple in German, Nemotron, Parakeet, and a Portuguese clip on Apple with speech language Portuguese (Portugal). Check, with screenshots from `open-panel.sh`: the width change (rule A) while the panel is open, aligned rows, the sentence in progress translated while spoken, an English line with an empty right cell, the notice when a language is missing, the copy button copying only the original, and after Save, `transcript.md` without any translation. Then start a training take with translation on and check that nothing is translated and the panel stays 340 pt.

- [ ] **Step 4: Delete the handover note and commit**

Run: `rm docs/superpowers/2026-12-11-live-translation-handover.md` (untracked, a working note that asks to be deleted once the work has moved on).

```bash
git add README.md
git commit -m "Document live translation and what it keeps on the device"
git push
```
