# Live translation beside the transcript

Date: 11 December 2026. Branch: `live-translation`, based on `main` at `a43ce07`
(see "Builder's calls").

## Intent

The user follows calls in languages they read less fluently, Portuguese among them, and
wants Recorder to show a live translation next to the literal transcript while the call
runs. Another dictation app they tried could not show live translations. The feature
must stay on the device and must not load the laptop (M1 Pro, 16 GB) noticeably more
than live transcription already does.

The user's starting idea was to reuse the transcription models for translation. None of
the three live engines can translate, so the translation is a separate, small step on
the text the engines already produce.

## Goals

1. An optional live translation, off by default, shown side by side with the live
   transcript while recording.
2. The sentence in progress is translated while it is being spoken, not only once it is
   final.
3. Works with all three live engines (Apple, Nemotron, Parakeet), including calls that
   mix languages.
4. Portuguese speech can be translated with every engine.
5. Fully on device. No transcript text leaves the Mac.
6. Light on resources: no translation model inside Recorder's own process.
7. Translation languages can be downloaded ahead of a meeting, and the panel shows
   before recording which languages are ready, so nothing has to download during a
   call.

## Non-goals

- Saving the translation. It is live only (the user's pick).
- Translating the polished Whisper transcript or old recordings.
- Speech-to-speech translation or spoken output.
- The Apple Intelligence translation model as an option or as a fallback (see
  Approaches). It can be added later with one parameter.
- Copying the translation to the clipboard. The copy button keeps copying the original.
- Translating the debug view, meeting titles or speaker names.

## Anti-goals (a failure even if it technically works)

- Translation text written anywhere: `transcript.md`, `transcript.json`, `debug.json`,
  logs or the clipboard.
- A translation problem that stops, delays or alters the recording or the transcript.
- Translation that trails the speech by seconds in an ordinary two-language call.
- A network request that carries transcript text.
- A download that starts without the user asking for it.

## Decided by the user

- Layout: **side by side**. Original on the left, translation on the right, rows aligned.
- Sentence in progress: **translate while speaking**. Early guesses may change as more
  words arrive; the user saw this in the mockup and chose it.
- Saved transcript: **live only**. Nothing extra is written when the recording ends.
- Reading language: **English** as the default target.
- Portuguese matters: the user had both Portuguese variants downloaded.
- On device, and aware of the laptop's resources.
- Languages must be downloadable up front, so there is no waiting during a live
  meeting.
- Translation is off by default and can be switched during a recording (the user
  confirmed the assistant's proposal).
- The technical route was handed to the assistant ("find the best practical solution").

Mockup with the saved picks: https://claude.ai/artifact/KcrFVYhJNx6VLZMDrAnqsR

## Approaches

Three routes were measured on the user's M1 Pro on 11 December 2026.

| | A. Apple classic text model | B. Apple Intelligence text model | C. Canary speech model |
| --- | --- | --- | --- |
| API | `TranslationSession`, strategy `.lowLatency` | `TranslationSession`, strategy `.highFidelity` | FluidAudio `CanaryManager` |
| Typical sentence | 0.04 s | 0.66 s | not measured |
| Slowest sentence (20 sentences) | 0.09 s | 1.1 s | not measured |
| First call | 0.6 to 0.9 s | 2.6 s | first load not finished after 29 minutes (see note) |
| After 45 s idle | 0.4 s | 1.9 s | n/a |
| Extra memory | about 50 MB in `translationd` | about 410 MB in the system inference service | 551 MB model in-app; test process peaked at 3.3 GB while loading |
| Languages | any supported pair, one download per language | any supported pair, no download | only to or from English |
| Change of language pair | 0.3 to 0.4 s once per change | none | needs a second decode pass |

- **A is chosen.** It is fast enough to re-translate a growing sentence on every update,
  costs almost no memory, runs in a system service, and works on text from any engine.
  Both directions of one pair share a loaded model; only a third language triggers the
  0.3 to 0.4 s swap.
- **B** reads slightly more naturally on unpunctuated speech but is about 15 times
  slower, which rules out translating the sentence in progress on every update. It also
  produced one broken sentence in a short Portuguese sample.
- **C** is the only route that uses "the same technology as transcription". It is a
  second large speech model beside the live engine, works on 15 s pieces instead of a
  stream, and cannot translate between two non-English languages. Its speed was not
  measured: the first load did not finish within 29 minutes. That wait cannot be blamed
  on Canary alone, because the system's Neural Engine compiler had been busy since ten
  minutes earlier, when another app downloaded a speech model of its own. The test was
  stopped and the Canary model removed.

The user handed this choice to the assistant; A is the assistant's pick.

## Builder's calls already made (by the assistant, open to the user's correction)

- The switch is remembered once it is on.
- Translation can be switched on or off, and the reading language changed, **during a
  recording**. It only reads text, so the rule that fixes the engine and speech language
  for a recording does not apply. Switching on mid-recording translates the lines
  already shown.
- The panel is 560 pt wide only while a live session is active and translation is on.
  Otherwise it stays 340 pt. The live transcript area is 170 pt high in the wide layout
  (150 pt today).
- Lines already in the reading language get an empty cell on the right.
- With the Apple engine the source language is the recording's speech language. For a
  training take that is the take's own language, which can differ from the
  speech-language setting, so the translator reads it from the recording, never from
  the setting (the same mistake in the live-text restart was fixed in `a8e21ab`). With
  Nemotron and Parakeet each line's language is detected on device with
  `NLLanguageRecognizer`. Lines too short to judge (single words such as "Okay") take
  the language of the previous line.
- If the speech language of an Apple-engine recording equals the reading language, the
  right column says there is nothing to translate instead of staying blank.
- Language downloads are managed in **Settings > Translation**, because the macOS
  download prompt needs a regular window and the menu-bar panel closes when it loses
  focus. When a needed language is missing, the translation column shows a one-line
  notice with a button that opens that settings pane. Lines that could not be
  translated are translated once their language becomes available.
- Downloading is possible at any time from that settings pane, with no recording
  running. While translation is on and no recording runs, the panel shows one status
  line: which installed languages can be translated into the reading language, and a
  warning if the Apple engine's speech language is not among them. With Nemotron and
  Parakeet the spoken languages are not known in advance, so the line lists what is
  covered.
- The Apple engine's speech-language picker gains Portuguese (Brazil) and Portuguese
  (Portugal). The speech assets for both are already installed on the user's Mac.
- Portuguese is added through a list of its own for the speech-language pickers.
  `TranscriptionLanguage.options` itself stays as it is. The training window's language
  picker reads `options` (`Training/TrainingWindow.swift`), so leaving it untouched
  keeps Portuguese out of the training picker.
- Apple's translation treats the two Portuguese variants as separate languages (`pt`
  for Brazil, `pt-PT` for Portugal), each with its own download. Both are installed on
  the user's Mac and both were measured. As a reading language the chosen variant must
  be installed. As a source the variant matters little, so the translator uses the
  variant of the speech-language setting if that is Portuguese and installed, otherwise
  whichever Portuguese variant is installed, Brazil first. The same rule applies when
  the recognizer reports plain `pt` for a Nemotron or Parakeet line.
- The marker lines the engines append (`[incomplete: ...]`, `[unconfirmed] ...`) are
  never sent to translation.
- When debug info is on, the debug view shows translation counts, latency and failures.
  Numbers only, never text.
- Base branch: `main` at `a43ce07`, which includes the training window (#7), the
  recording reliability and menu-bar work (#8) and the restart fix for word timings
  (#9). No other branch is open, so nothing has to be merged in later.
- Translation does not run during a training take, and the panel keeps its normal width
  then. A take is practice in the speaker's own language and is reviewed in the
  training window.

## How it works

### Translator

A new main-actor, observable component (working name `LiveTranslator`) owned by
`RecorderModel`. It follows the pattern the voice coach already uses in
`RecorderModel.startCoach`: it is handed closures for the confirmed lines and the
hypothesis and never touches an engine.

- **Input:** `live.confirmedLines`, `live.hypothesis`, and `live.revision` as the
  change signal. The lines are append-only and each has a stable `UUID` id. When live
  text fails, it restarts inside the same recording: the lines from before the restart
  stay in the list with their ids (their times may be shifted), a failed session may
  add an `[incomplete: ...]` marker line, and `revision` keeps increasing. The
  translator therefore keys everything by id, never by position.
- **Output:** a translation per confirmed line id, one translation for the hypothesis,
  a notice state (missing language, repeated failures, nothing to translate), and its
  own revision counter so the panel redraws and keeps scrolling to the bottom.
- **Backend boundary:** translation and availability checks sit behind a small protocol
  so tests run with a fake. The real backend wraps `TranslationSession` and
  `LanguageAvailability`.

### Sessions

- One `TranslationSession(installedSource:target:)` per source language, created on
  first use and kept until the recording ends or the reading language changes.
- The classic model must be used on every supported macOS. On macOS 26.4 and later that
  means passing `preferredStrategy: .lowLatency`, because apps built with the 26.4 SDK
  or later otherwise default to the Apple Intelligence model. On 26.0 to 26.3 only the
  classic model exists.
- Sessions created with `installedSource` cannot start downloads, so translating never
  triggers network activity.
- The first call of a session is slow (0.6 to 0.9 s). The translator warms the session
  for the Apple engine's speech language when a recording starts.

### Confirmed lines

- Every new confirmed line is translated once and cached by line id.
- Confirmed lines are sent in order and take priority over the hypothesis.
- A failure leaves that line's cell empty and is counted. It never propagates to the
  engine, the session result or the saved transcript.

### Sentence in progress

- When the hypothesis changes, it is translated again. At most one hypothesis request
  is in flight; while one runs, only the newest text is kept for the next request.
- The translation of the hypothesis is shown in the same italic, secondary style as the
  hypothesis itself.
- When a hypothesis becomes a confirmed line, the last hypothesis translation stays
  visible in the provisional style until the line's own translation arrives, so the
  right cell does not flash empty.
- For Nemotron and Parakeet the hypothesis language is detected from its text once it
  is long enough; before that it takes the previous line's language.
- Parakeet shows its newest words 11 to 13 s late by design. The translation follows
  whatever the engine shows and cannot be earlier.

### Panel

- A switch and a reading-language picker ("Translate into English") sit with the engine
  and language pickers, visible whenever live transcription is enabled.
- Wide layout: column headings "Original" and the reading language name above the
  scrolling area; one aligned row per line; a thin rule between the columns. The left
  cell is today's line (timestamp, speaker, text). The right cell is the translation
  only, selectable like the original.
- The notice line (missing language, repeated failures, nothing to translate) appears
  under the headings of the right column.

### Settings

A "Translation" section: the same switch and reading-language picker, a list of
languages with their status (installed, available to download) and a download button
each, and one sentence saying translation runs on the device. The download button uses
SwiftUI's `translationTask` with `prepareTranslation()`, which makes macOS ask the
user before downloading. This was verified in a throwaway helper hosted in an
`NSHostingController` window, the same hosting the Preferences window uses.

### Lifetime and privacy

- Translations live in memory for the recording only. They are dropped on save, on
  trash and when translation is switched off.
- Transcript text is handed to Apple's on-device translation service (`translationd`).
  What that service keeps internally is opaque, as documented today for Apple's speech
  service. The README gains a short section saying so.
- `transcript.md`, `transcript.json` and `debug.json` are byte-identical with
  translation on or off, apart from the debug numbers.

## Constraints

- macOS 26 remains the minimum. The Translation framework needs no entitlement; it
  worked from an unsigned command-line tool.
- No model is loaded in Recorder's process, so the 8 GB constraint from earlier designs
  is unaffected.
- No code comments (repository owner's rule); explanations go in commit messages.
- Existing tests keep passing: `swift test -c release -j 4`.
- `TranscriptionLanguage.selection(for:)` matches on the two-letter prefix. With two
  Portuguese entries the speech-language selection must prefer an exact match, or
  `pt-PT` silently becomes `pt-BR`.
- The speech-language setting also feeds the Whisper pass and the voice coach, which
  take its two-letter prefix. Both must keep working when it is Portuguese: Whisper
  with `pt`, the coach without language-specific checks.

## Verification expected

- Unit tests with a fake backend: each confirmed line translated once; lines in the
  reading language skipped; marker lines skipped; hypothesis requests coalesced to the
  newest text with one in flight; confirmed lines ahead of the hypothesis; a throwing
  backend leaves lines and the session result untouched; short lines take the previous
  line's language; switching on mid-recording translates existing lines; changing the
  reading language re-translates; a missing language produces the notice and a later
  retry; the idle status line lists the installed languages and warns when the Apple
  engine's speech language is missing.
- Saved files: with translation on, `transcript.md` and `transcript.json` equal the
  files written with translation off (extend `ModeMatrixIntegrationTests` or
  `TranscriptDocumentTests`).
- Language list: `pt-PT` and `pt-BR` round-trip through preferences;
  `TranscriptionLanguage.options` is unchanged, so the training window's language
  picker shows no Portuguese.
- Restart: after a live-text restart the lines from before it keep their translations
  and are not sent again; only new lines are translated.
- Training: starting a training take with translation switched on translates nothing
  and leaves the panel at 340 pt.
- Opt-in test against the real Translation framework (environment variable, following
  the repository's opt-in pattern): German to English and Portuguese to English return
  text, with a median under 0.3 s after warm-up. A language that is not installed
  skips its case instead of failing.
- Manual: `./build.sh`, then a short recording with each engine with translation on.
  Check the panel width change, aligned rows, the sentence in progress, a line in the
  reading language, and a Portuguese clip. Check that the panel survives the width
  change while open.

## Left to the builder

- Type, file and preference-key names; the backend protocol's exact shape.
- The exact reading-language list, as long as it has German, English and both
  Portuguese variants.
- The minimum length and confidence for language detection, and whether a short line
  inherits from the previous line overall or from the same speaker.
- Which candidate languages the recognizer is constrained to per engine.
- The smallest pause between two hypothesis translations.
- How many consecutive failures raise the notice.
- The debug rows and `debug.json` field names for translation.
- Exact wording of notices and settings text.

## Open risks

- The menu-bar panel is a `MenuBarExtra` window with a fixed 340 pt frame. Changing its
  width while it is open is untested. If it jumps or clips, the fallback is a panel
  that is 560 pt wide for as long as translation is switched on, session or not. This
  should be tried first.
- Latency was measured without a live engine running in the same moment, though during
  a heavy Neural Engine compile. A real call with Nemotron on the Neural Engine may add
  some delay; the debug numbers will show it.
- Per-line language detection can mislabel short lines in calls that switch language
  often. A mislabeled line gets a poor translation or none, never a changed transcript.
- macOS may remove a downloaded language. The translator then falls back to the
  missing-language notice.
- Apple's classic model translates idioms literally in places ("rausgeflogen" became
  "flew out"). That is a quality limit of route A, accepted for its speed.
