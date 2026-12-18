import AVFoundation
import CoreMedia
import Foundation
import Observation
import Speech

struct StreamingTranscript {
    struct Part {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
    }

    private(set) var lines: [TranscriptLine] = []
    private var provisional: [Part] = []
    private(set) var finalEnd: TimeInterval = 0

    var latestProvisionalEnd: Double? { provisional.map(\.end).max() }

    var hypothesis: String { provisional.sorted { $0.start < $1.start }.map(\.text).joined(separator: " ") }

    mutating func update(text: String, start: TimeInterval, end: TimeInterval, final: Bool, speaker: String?, words: [TranscriptWord] = []) {
        guard start.isFinite, end.isFinite, end >= start, end > finalEnd else { return }
        provisional.removeAll { $0.start < end && $0.end > start || $0.start == start }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if final {
            if !text.isEmpty { lines.append(TranscriptLine(time: max(0, start), text: text, speaker: speaker, end: end, words: words)) }
            finalEnd = end
            provisional.removeAll { $0.end <= end }
        } else if !text.isEmpty {
            provisional.append(Part(start: start, end: end, text: text))
        }
    }

    mutating func clearProvisional() { provisional = [] }

    mutating func markIncomplete(_ reason: String) {
        for part in provisional.sorted(by: { $0.start < $1.start }) {
            lines.append(TranscriptLine(time: part.start, text: "[unconfirmed] \(part.text)", speaker: nil))
        }
        provisional = []
        lines.append(TranscriptLine(time: finalEnd, text: "[incomplete: \(reason)]", speaker: nil))
    }
}

final class QueuedAudioMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var rate: Double = 0

    var seconds: Double { lock.withLock { rate > 0 ? Double(max(0, frames)) / rate : 0 } }

    func reset(rate: Double) {
        lock.withLock {
            frames = 0
            self.rate = rate
        }
    }

    func add(_ count: Int) { lock.withLock { frames += count } }

    func remove(_ count: Int) { lock.withLock { frames -= count } }
}

struct MeteredAnalyzerInputs: AsyncSequence, Sendable {
    typealias Element = AnalyzerInput

    let base: AsyncStream<AnalyzerInput>
    let meter: QueuedAudioMeter

    struct AsyncIterator: AsyncIteratorProtocol {
        var base: AsyncStream<AnalyzerInput>.Iterator
        let meter: QueuedAudioMeter

        mutating func next() async -> AnalyzerInput? {
            let input = await base.next()
            if let input { meter.remove(Int(input.buffer.frameLength)) }
            return input
        }
    }

    func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(base: base.makeAsyncIterator(), meter: meter)
    }
}

/// SpeechTranscriber covers fewer languages than Apple's dictation model, so a language it
/// lacks, such as Vietnamese, runs on DictationTranscriber in the same analyzer.
enum AppleTranscriber {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)

    static func make(language: String) async -> (AppleTranscriber, Locale)? {
        let requested = Locale(identifier: language)
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            return (.speech(SpeechTranscriber(locale: locale, transcriptionOptions: [],
                reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])), locale)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            return (.dictation(DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])), locale)
        }
        return nil
    }

    var module: any SpeechModule {
        switch self {
        case .speech(let transcriber): transcriber
        case .dictation(let transcriber): transcriber
        }
    }

    var name: String {
        switch self {
        case .speech: "SpeechTranscriber"
        case .dictation: "DictationTranscriber"
        }
    }
}

@MainActor
@Observable
final class AppleLiveTranscriber: LiveSpeechEngine {
    let kind = LiveEngineKind.apple
    let finalizationTimeout: Duration = .seconds(10)
    var displayName: String { "Apple \(transcriberName) (\(localeIdentifier))" }
    var isLoaded: Bool { loadedLocale != nil }

    private(set) var isSessionActive = false
    private(set) var revision = 0
    private(set) var failureMessage: String?
    private(set) var stopReason: LiveStopReason?
    private(set) var localeIdentifier = ""
    private(set) var transcriberName = "SpeechTranscriber"
    var labelSpeakers = true
    var onFailure: (() -> Void)?

    private var text = StreamingTranscript()
    var confirmedLines: [TranscriptLine] { text.lines }
    var hypothesis: String { text.hypothesis }

    nonisolated let inbox = StreamingAudioInput()
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var module: AppleTranscriber?
    @ObservationIgnored private var format: AVAudioFormat?
    @ObservationIgnored private var loadedLocale: String?
    @ObservationIgnored private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var resultTask: Task<Void, Never>?
    @ObservationIgnored private var pump: StreamingInputPump?
    @ObservationIgnored private var generation = 0
    private let energyLog = StreamingEnergyLog()
    private let queued = QueuedAudioMeter()

    func prepare(language: String, progress: @escaping @Sendable (Double?) -> Void) async throws -> PreparationInfo {
        let clock = ContinuousClock()
        let began = clock.now
        try Task.checkCancellation()
        cancelSession()
        let generation = self.generation
        guard let found = await AppleTranscriber.make(language: language) else {
            throw StreamingSpeechError.unavailableLanguage
        }
        let (transcriber, locale) = found
        try Task.checkCancellation()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber.module]) {
            try await request.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber.module]),
              format.channelCount == 1, [.pcmFormatFloat32, .pcmFormatInt16].contains(format.commonFormat) else {
            throw StreamingSpeechError.unsupportedFormat
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber.module])
        do {
            try await analyzer.prepareToAnalyze(in: format)
            try Task.checkCancellation()
            guard generation == self.generation else { throw CancellationError() }
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }

        self.analyzer = analyzer
        self.module = transcriber
        self.format = format
        localeIdentifier = locale.identifier
        transcriberName = transcriber.name
        let firstLoad = loadedLocale != locale.identifier
        loadedLocale = locale.identifier
        let elapsed = clock.now - began
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return PreparationInfo(loadSeconds: seconds, firstLoad: firstLoad, modelBytesOnDisk: nil, computeUnits: "Managed by macOS")
    }

    nonisolated static let analyzerQueueChunks = 40

    nonisolated static func makeAnalyzerInputs() -> (AsyncStream<AnalyzerInput>, AsyncStream<AnalyzerInput>.Continuation) {
        AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(analyzerQueueChunks))
    }

    nonisolated static func overflowDetail(_ result: AsyncStream<AnalyzerInput>.Continuation.YieldResult) -> String {
        switch result {
        case .enqueued: "analyzer accepted the chunk"
        case .dropped: "analyzer queue full, a chunk was dropped"
        case .terminated: "analyzer input stream had already ended"
        @unknown default: "analyzer rejected a chunk"
        }
    }

    func startSession() throws {
        guard !isSessionActive, let analyzer, let module, let format else {
            throw LiveStopError(reason: .engineError, detail: "Apple speech was not prepared")
        }
        let generation = self.generation
        let (inputs, continuation) = Self.makeAnalyzerInputs()
        self.continuation = continuation
        let queued = queued
        queued.reset(rate: format.sampleRate)
        let metered = MeteredAnalyzerInputs(base: inputs, meter: queued)
        energyLog.resetSubmitted()
        inbox.begin(format: format)
        isSessionActive = true

        resultTask = Task { [weak self] in
            do {
                switch module {
                case .speech(let transcriber):
                    for try await result in transcriber.results {
                        guard let self, generation == self.generation else { return }
                        self.apply(result.text, range: result.range, isFinal: result.isFinal)
                    }
                case .dictation(let transcriber):
                    for try await result in transcriber.results {
                        guard let self, generation == self.generation else { return }
                        self.apply(result.text, range: result.range, isFinal: result.isFinal)
                    }
                }
            } catch {
                self?.fail(error, generation: generation)
            }
        }
        analysisTask = Task.detached { [weak self] in
            do { _ = try await analyzer.analyzeSequence(metered) }
            catch { await self?.fail(error, generation: generation) }
        }
        let energyLog = energyLog
        let pump = StreamingInputPump(
            inbox: inbox,
            deliver: { chunk in
                energyLog.record(chunk)
                let frames = Int(chunk.buffer.frameLength)
                queued.add(frames)
                let result = continuation.yield(AnalyzerInput(buffer: chunk.buffer, bufferStartTime: chunk.startTime))
                guard case .enqueued = result else {
                    queued.remove(frames)
                    throw LiveStopError(reason: .engineQueueFull, detail: Self.overflowDetail(result))
                }
            },
            onFailure: { [weak self] error in
                Task { @MainActor in self?.fail(error, generation: generation) }
            }
        )
        self.pump = pump
        pump.start()
    }

    func endSession() async -> LiveSessionResult {
        guard isSessionActive, let analyzer else {
            return LiveSessionResult(lines: confirmedLines, complete: failureMessage == nil, stopReason: stopReason)
        }
        let generation = self.generation
        inbox.end()
        if let error = pump?.finish() { fail(error, generation: generation) }
        pump = nil
        inbox.discard()
        continuation?.finish()
        continuation = nil
        let finalizationTimeout = finalizationTimeout
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: finalizationTimeout) } catch { return }
            self?.fail(LiveStopError(reason: .finalizationTimedOut, detail: nil), generation: generation)
            await analyzer.cancelAndFinishNow()
        }
        await analysisTask?.value
        do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
        catch { fail(error, generation: generation) }
        await resultTask?.value
        timeout.cancel()
        await analyzer.cancelAndFinishNow()
        guard generation == self.generation else { return LiveSessionResult(lines: [], complete: false, stopReason: nil) }
        if let failureMessage { text.markIncomplete(failureMessage); revision += 1 }
        self.analyzer = nil
        module = nil
        format = nil
        analysisTask = nil
        resultTask = nil
        energyLog.clear()
        queued.reset(rate: 0)
        isSessionActive = false
        return LiveSessionResult(lines: confirmedLines, complete: failureMessage == nil, stopReason: stopReason)
    }

    private func apply(_ result: AttributedString, range: CMTimeRange, isFinal: Bool) {
        let start = CMTimeGetSeconds(range.start)
        let end = CMTimeGetSeconds(CMTimeRangeGetEnd(range))
        text.update(text: String(result.characters), start: start, end: end,
                    final: isFinal, speaker: speaker(start: start, end: end),
                    words: isFinal ? Self.words(in: result) : [])
        revision += 1
    }

    nonisolated static func words(in text: AttributedString) -> [TranscriptWord] {
        text.runs.compactMap { run in
            guard let range = run.audioTimeRange else { return nil }
            let word = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, range.start.isNumeric, range.duration.isNumeric else { return nil }
            return TranscriptWord(text: word, start: CMTimeGetSeconds(range.start), end: CMTimeGetSeconds(CMTimeRangeGetEnd(range)))
        }
    }

    func captureFailed(_ error: Error) { fail(error, generation: generation) }

    func cancelSession() {
        generation += 1
        inbox.discard()
        pump?.stop()
        analysisTask?.cancel()
        resultTask?.cancel()
        continuation?.finish()
        continuation = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        module = nil
        format = nil
        pump = nil
        analysisTask = nil
        resultTask = nil
        energyLog.clear()
        queued.reset(rate: 0)
        isSessionActive = false
        failureMessage = nil
        stopReason = nil
        text = StreamingTranscript()
        revision += 1
    }

    func diagnostics() -> EngineDiagnostics {
        let inboxSeconds = inbox.pendingSeconds
        let queuedSeconds = queued.seconds
        return EngineDiagnostics(
            submittedThroughSeconds: energyLog.submittedThrough,
            latestProvisionalEnd: text.latestProvisionalEnd,
            latestFinalEnd: text.finalEnd > 0 ? text.finalEnd : nil,
            heldAudioSeconds: inboxSeconds + queuedSeconds,
            heldAudioQuality: .measured,
            rows: [
                DiagnosticRow(label: "App inbox", value: String(format: "%.2f s", inboxSeconds), quality: .measured),
                DiagnosticRow(label: "Queued for Apple", value: String(format: "%.2f s", queuedSeconds), quality: .measured),
                Self.bufferReleaseRow(inbox.bufferLifetimes.summary),
                DiagnosticRow(label: "Inside Apple", value: "unknown", quality: .unknown)
            ]
        )
    }

    nonisolated static func bufferReleaseRow(_ summary: BufferLifetimeLog.Summary?) -> DiagnosticRow {
        guard let summary else {
            return DiagnosticRow(label: "Buffer release", value: "none yet", quality: .unknown)
        }
        return DiagnosticRow(label: "Buffer release",
                             value: String(format: "median %.2f s, max %.2f s", summary.median, summary.longest),
                             quality: .measured)
    }

    func unload() async {
        cancelSession()
        loadedLocale = nil
    }

    private func fail(_ error: Error, generation: Int) {
        guard generation == self.generation, failureMessage == nil else { return }
        let stop = error as? LiveStopError ?? LiveStopError(reason: .engineError, detail: error.localizedDescription)
        failureMessage = stop.localizedDescription
        stopReason = stop.reason
        inbox.discard()
        continuation?.finish()
        pump?.stop()
        onFailure?()
    }

    private func speaker(start: TimeInterval, end: TimeInterval) -> String? {
        labelSpeakers ? energyLog.speaker(start: start, end: end) : nil
    }
}
