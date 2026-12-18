import Foundation
import Observation
import Accelerate
import AVFoundation
import os
import WhisperKit
import SpeakerKit

// MARK: - Model catalog

/// One selectable on-device Whisper model. All entries are multilingual
/// (German + English included); English-only `.en` variants are deliberately
/// excluded from the catalog.
struct WhisperModelOption: Identifiable, Equatable {
    /// WhisperKit variant name in the `argmaxinc/whisperkit-coreml` repo.
    let id: String
    let label: String
    let detail: String

    static let catalog: [WhisperModelOption] = [
        WhisperModelOption(
            id: "openai_whisper-tiny",
            label: "Tiny",
            detail: "~110 MB, fastest, lowest accuracy"
        ),
        WhisperModelOption(
            id: "openai_whisper-base",
            label: "Base",
            detail: "~150 MB, fast, fine for quick notes"
        ),
        WhisperModelOption(
            id: "openai_whisper-small_216MB",
            label: "Small (compressed)",
            detail: "~220 MB, good accuracy"
        ),
        WhisperModelOption(
            id: "openai_whisper-small",
            label: "Small",
            detail: "~490 MB, good accuracy"
        ),
        WhisperModelOption(
            id: "openai_whisper-large-v3-v20240930_turbo_632MB",
            label: "Large v3 Turbo (compressed)",
            detail: "~630 MB, best accuracy"
        ),
    ]

    static let defaultModelID = "openai_whisper-base"

    static func label(for id: String) -> String {
        catalog.first(where: { $0.id == id })?.label ?? id
    }
}

enum TranscriptionLanguage {
    static let options: [(id: String, label: String)] = [
        ("de-DE", "German"), ("en-US", "English"), ("fr-FR", "French"),
        ("es-ES", "Spanish"), ("it-IT", "Italian"), ("vi-VN", "Vietnamese")
    ]

    static func selection(for stored: String, preferred: String = Locale.preferredLanguages.first ?? "en") -> String {
        let code = stored.isEmpty || stored == "auto" ? preferred : stored
        return options.first { $0.id.prefix(2) == code.prefix(2) }?.id ?? "en-US"
    }

    static func label(for id: String) -> String { options.first { $0.id == id }?.label ?? id }
}

// MARK: - LocalTranscriptionEngine

/// Apple handles live speech; WhisperKit and SpeakerKit handle retained audio files.
@MainActor
@Observable
final class LocalTranscriptionEngine {

    typealias EngineFactory = @MainActor @Sendable (LiveEngineKind) -> any LiveSpeechEngine

    nonisolated static let defaultFactory: EngineFactory = { kind in
        switch kind {
        case .apple: return AppleLiveTranscriber()
        case .nemotron: return NemotronLiveEngine()
        case .parakeet: return ParakeetLiveEngine()
        }
    }

    let host: WhisperModelHost
    private(set) var engine: any LiveSpeechEngine
    private(set) var lastPreparation: PreparationInfo?
    nonisolated let router = LiveInboxRouter()
    @ObservationIgnored private let factory: EngineFactory
    @ObservationIgnored var onFailure: (() -> Void)?
    @ObservationIgnored private var pendingSelection: Task<Void, Never>?

    init(factory: @escaping EngineFactory = LocalTranscriptionEngine.defaultFactory) {
        let host = WhisperModelStorage.makeHost()
        self.host = host
        self.factory = factory
        self.engine = factory(.apple)
        attach(engine)
    }

    func select(_ kind: LiveEngineKind) async {
        let earlier = pendingSelection
        let selection = Task { @MainActor [weak self] in
            await earlier?.value
            await self?.replaceEngine(with: kind)
        }
        pendingSelection = selection
        await selection.value
    }

    @discardableResult
    func releaseEngine() async -> Bool {
        let earlier = pendingSelection
        let release = Task { @MainActor [weak self] () -> Bool in
            await earlier?.value
            guard let self, !self.engine.isSessionActive else { return false }
            let wasLoaded = self.engine.isLoaded
            await self.engine.unload()
            return wasLoaded
        }
        pendingSelection = Task { _ = await release.value }
        return await release.value
    }

    private func replaceEngine(with kind: LiveEngineKind) async {
        guard kind != engine.kind else { return }
        let previous = engine
        router.set(nil)
        previous.onFailure = nil
        await previous.unload()
        lastPreparation = nil
        let next = factory(kind)
        engine = next
        attach(next)
    }

    private func attach(_ engine: any LiveSpeechEngine) {
        engine.labelSpeakers = labelSpeakers
        engine.onFailure = { [weak self] in self?.onFailure?() }
        router.set(engine.inbox)
    }

    // MARK: Model state

    var engineState: ModelLoadState { host.state }
    var modelName: String { host.selectedModel }
    var loadedModelName: String? { host.loadedModel }
    var loadFailureMessage: String? { host.loadFailureMessage }

    func loadModel(_ name: String, downloadIfNeeded: Bool) async {
        await host.loadModel(name, downloadIfNeeded: downloadIfNeeded)
    }

    var holdsOfflineModels: Bool { loadedModelName != nil || speakerKit != nil }

    func unloadOfflineModels() {
        host.unload()
        speakerKit = nil
    }

    // MARK: Live surface

    var confirmedLines: [TranscriptLine] {
        guard carriesEarlierSessions else { return engine.confirmedLines }
        return earlierLines + engine.confirmedLines.map { $0.shifted(by: sessionOffset) }
    }
    var hypothesis: String { engine.hypothesis }
    private(set) var inRecordingSession = false
    private(set) var restarts = 0
    private var sessionLanguage: String?
    private var earlierLines: [TranscriptLine] = []
    private var sessionOffset: TimeInterval = 0
    @ObservationIgnored private var interruptedAt: TimeInterval?
    private var carriesEarlierSessions: Bool { !earlierLines.isEmpty || sessionOffset != 0 }
    var isSessionActive: Bool { engine.isSessionActive }
    var revision: Int { engine.revision }
    var hasText: Bool { !confirmedLines.isEmpty || !hypothesis.isEmpty }

    var language: String?

    var labelSpeakers = true {
        didSet { engine.labelSpeakers = labelSpeakers }
    }

    var inbox: StreamingAudioInput { engine.inbox }

    func beginSession(language: String, progress: @escaping @Sendable (Double?) -> Void = { _ in }) async throws {
        resetEarlierSessions()
        sessionLanguage = language
        let info = try await engine.prepare(language: language, progress: progress)
        lastPreparation = info
        try Task.checkCancellation()
        try engine.startSession()
        inRecordingSession = true
    }

    func restartSession() async throws {
        guard inRecordingSession, let language = sessionLanguage else { throw CancellationError() }
        if engine.isSessionActive {
            let fedSeconds = engine.diagnostics().submittedThroughSeconds
            let stoppedAt = ProcessInfo.processInfo.systemUptime
            let partial = await engine.endSession()
            earlierLines += partial.lines.map { $0.shifted(by: sessionOffset) }
            sessionOffset += fedSeconds
            interruptedAt = interruptedAt ?? stoppedAt
        }
        try Task.checkCancellation()
        guard inRecordingSession else { throw CancellationError() }
        _ = try await engine.prepare(language: language, progress: { _ in })
        try Task.checkCancellation()
        guard inRecordingSession else { throw CancellationError() }
        try engine.startSession()
        if let since = interruptedAt {
            sessionOffset += ProcessInfo.processInfo.systemUptime - since
            interruptedAt = nil
        }
        restarts += 1
    }

    func cancelSession() {
        engine.cancelSession()
        inRecordingSession = false
        resetEarlierSessions()
    }

    func endSession() async -> LiveSessionResult {
        let wasActive = engine.isSessionActive
        let result = await engine.endSession()
        inRecordingSession = false
        defer { resetEarlierSessions() }
        guard carriesEarlierSessions else { return result }
        let current = wasActive ? result.lines.map { $0.shifted(by: sessionOffset) } : []
        return LiveSessionResult(
            lines: earlierLines + current,
            complete: wasActive && result.complete,
            stopReason: result.stopReason,
            restarts: restarts
        )
    }

    private func resetEarlierSessions() {
        earlierLines = []
        sessionOffset = 0
        interruptedAt = nil
        restarts = 0
    }

    func transcript(includeHypothesis: Bool) -> String {
        (confirmedLines.map(\.markdown) + (includeHypothesis && !hypothesis.isEmpty ? [hypothesis] : []))
            .joined(separator: "\n\n")
    }

    // MARK: Private state

    @ObservationIgnored private var speakerKit: SpeakerKit?

    private static let log = Logger(subsystem: "com.tobi.Recorder", category: "LocalTranscription")

    private func cleanSegments(_ results: [TranscriptionResult]) -> [TranscriptionSegment] {
        results
            .flatMap { $0.segments }
            .sorted { $0.start < $1.start }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func decodingOptions(forFile: Bool) -> DecodingOptions {
        DecodingOptions(
            task: .transcribe,
            language: language,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            suppressBlank: true,
            chunkingStrategy: forFile ? .vad : nil
        )
    }

    // MARK: Offline files

    /// Transcribe a saved recording, one channel at a time.
    ///
    /// `StereoMixer` writes desktop to ch0 and mic to ch1, padded by each source's
    /// host-time offset, so the two channels are sample-aligned and their independent
    /// timelines merge by a plain sort. Decoding them separately keeps the microphone
    /// speaker identifiable by construction and spares Whisper the crosstalk of two
    /// people in one mixed signal.
    ///
    /// Serialized against the live tick loop: WhisperKit carries mutable decode state, so
    /// one pipe must never transcribe twice concurrently. The two channel passes
    /// therefore run one after the other.
    func transcribeFile(_ url: URL) async throws -> OfflineTranscription {
        let path = url.path
        guard Self.channelCount(of: url) >= 2 else {
            return try await transcribeSingleChannel(path: path)
        }

        let desktopSamples = try await Self.load(path: path, channel: 0)
        let micSamples = try await Self.load(path: path, channel: 1)

        let desktop = Self.hasSignal(desktopSamples) ? try await transcribe(desktopSamples) : []
        let mic = Self.hasSignal(micSamples) ? try await transcribe(micSamples) : []

        var diarized: [DiarizedSpan] = []
        var centroids: [Int: [Float]] = [:]
        if labelSpeakers, !desktop.isEmpty {
            (diarized, centroids) = try await diarize(desktopSamples)
        }

        return OfflineTranscription.build(
            mic: mic,
            desktop: desktop,
            diarized: diarized,
            centroids: centroids
        )
    }

    /// Legacy or externally supplied recordings that are not our two-channel layout.
    /// Everything is treated as desktop audio: diarized if labelling is on, with no
    /// "You" attribution available.
    private func transcribeSingleChannel(path: String) async throws -> OfflineTranscription {
        let samples = try await Task.detached(priority: .utility) {
            try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
        }.value
        let segments = try await transcribe(samples)

        var diarized: [DiarizedSpan] = []
        var centroids: [Int: [Float]] = [:]
        if labelSpeakers, !segments.isEmpty {
            (diarized, centroids) = try await diarize(samples)
        }

        return OfflineTranscription.build(
            mic: [],
            desktop: segments,
            diarized: diarized,
            centroids: centroids
        )
    }

    private func transcribe(_ samples: [Float]) async throws -> [TimedText] {
        let options = decodingOptions(forFile: true)
        let results = try await host.withPipe { pipe in
            try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        }
        return cleanSegments(results).map {
            TimedText(
                start: TimeInterval($0.start),
                end: TimeInterval($0.end),
                text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    /// Diarization is never allowed to fail the transcription: a failure costs the
    /// speaker labels and nothing else.
    private func diarize(_ samples: [Float]) async throws -> ([DiarizedSpan], [Int: [Float]]) {
        do {
            let kit = try await diarizer()
            let result = try await kit.diarize(audioArray: samples)
            let spans = result.segments.compactMap { segment in
                segment.speaker.speakerId.map {
                    DiarizedSpan(
                        start: TimeInterval(segment.startTime),
                        end: TimeInterval(segment.endTime),
                        clusterID: $0
                    )
                }
            }
            return (spans, result.speakerCentroidEmbeddings)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            Self.log.error("diarization failed, transcript left unlabeled: \(error.localizedDescription)")
            return ([], [:])
        }
    }

    private static func load(path: String, channel: Int) async throws -> [Float] {
        try await Task.detached(priority: .utility) {
            try AudioProcessor.loadAudioAsFloatArray(
                fromPath: path,
                channelMode: .specificChannel(channel)
            )
        }.value
    }

    private static func channelCount(of url: URL) -> Int {
        guard let file = try? AVAudioFile(forReading: url) else { return 1 }
        return Int(file.fileFormat.channelCount)
    }

    /// Skip a decode pass for a channel that holds nothing, which is the common case for
    /// a listen-only meeting or a solo dictation.
    private static func hasSignal(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return false }
        var meanSquare: Float = 0
        vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(samples.count))
        return sqrt(meanSquare) > 1e-4
    }

    /// Lazily create the SpeakerKit diarizer. Its pyannote CoreML models
    /// (segmenter + embedder + clusterer, ~50 MB total) download on first use
    /// into the same Application Support folder as the Whisper models.
    private func diarizer() async throws -> SpeakerKit {
        if let speakerKit { return speakerKit }
        let config = PyannoteConfig(
            downloadBase: WhisperModelStorage.base.path,
            download: true,
            load: false,
            verbose: false
        )
        let kit = try await SpeakerKit(config)
        speakerKit = kit
        return kit
    }

}
