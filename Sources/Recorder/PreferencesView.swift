import SwiftUI
import VoiceCoach

/// The content of the dedicated **Preferences window**.
///
/// The window itself is an AppKit `NSWindow` hosting this view — see
/// `PreferencesWindowController` for why we don't use SwiftUI's `Settings` scene.
///   - **General**: silence auto-stop.
///   - **Recording**: what a recording may leave on disk.
///   - **Transcription**: on-device model, language, live transcription.
///   - **Speakers**: labelling, voice profiles, and the saved voice list.
///
/// Grouped `Form`s in a `TabView` give the standard macOS System-Settings look.
/// The `TabView` is given a single fixed size so the host window doesn't clip
/// the taller tab or leave the window resizing as you switch tabs.
struct PreferencesView: View {
    var body: some View {
        TabView {
            GeneralPreferences()
                .tabItem { Label("General", systemImage: "gearshape") }

            RecordingPreferences()
                .tabItem { Label("Recording", systemImage: "waveform") }

            TranscriptionPreferences()
                .tabItem { Label("Transcription", systemImage: "text.bubble") }

            SpeakerPreferences()
                .tabItem { Label("Speakers", systemImage: "person.wave.2") }

            CoachPreferences()
                .tabItem { Label("Coach", systemImage: "gauge.with.dots.needle.33percent") }
        }
        .frame(width: 480, height: 620)
    }
}

// MARK: - General

private struct GeneralPreferences: View {
    @Environment(RecorderModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Stop automatically after silence", isOn: $model.silenceAutoStopEnabled)

                if model.silenceAutoStopEnabled {
                    Stepper(
                        value: Binding(
                            get: { Int((model.silenceTimeout / 60).rounded()) },
                            set: { model.silenceTimeout = TimeInterval(max(1, $0) * 60) }
                        ),
                        in: 1...60
                    ) {
                        Text("After \(Int((model.silenceTimeout / 60).rounded())) min of silence on both channels")
                            .monospacedDigit()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Silence threshold")
                            Spacer()
                            Text("\(Int(model.silenceThresholdDB)) dB")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $model.silenceThresholdDB, in: -80 ... -20, step: 1)
                        Text("A channel counts as silent below this level. Lower = more tolerant of quiet rooms.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Auto-stop")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Recording

private struct RecordingPreferences: View {
    @Environment(RecorderModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Audio handling", selection: Binding(
                    get: { model.audioHandlingMode }, set: { model.changeAudioHandling(to: $0) }
                )) {
                    ForEach(AudioHandlingMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .disabled(model.state == .preparing || model.state == .finishing)

                Text(model.audioHandlingMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if model.audioHandlingMode.producesNothing(
                    liveTranscriptionEnabled: model.liveTranscriptionEnabled
                ) {
                    Label(
                        "Transcript-only mode needs live transcription switched on, or nothing would be saved.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            } header: {
                Text("Audio handling")
            } footer: {
                Text("Transcript-only never writes audio to disk, not even temporarily, so a crash cannot leave a recording behind. The high-quality pass needs the audio file, so it is only available when audio is kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Transcription

private struct TranscriptionPreferences: View {
    @Environment(RecorderModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Language", selection: $model.transcriptionLanguage) {
                    ForEach(TranscriptionLanguage.options, id: \.id) { option in
                        Text(option.label).tag(option.id)
                    }
                }
                .disabled(!model.canStartRecording)
                Text("Select the language before recording. Apple speech streams on this Mac; it does not switch languages automatically. Language assets download before capture starts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Language")
            }

            Section {
                Toggle("Stream the transcript live while recording", isOn: $model.liveTranscriptionEnabled)
                    .disabled(!model.canStartRecording)
                Picker("Live engine", selection: $model.liveEngine) {
                    ForEach(LiveEngineKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .disabled(!model.canChangeLiveEngine || !model.liveTranscriptionEnabled)
                Text("Shows words while you speak. Transcript-only mode saves text and discards consumed audio buffers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Live transcription")
            }

            Section {
                Toggle("Show debug info", isOn: $model.showDebugInfo)
                Text("Shows a debug drawer in the panel and writes debug.json beside each transcript. It records memory, lag and timing, never audio or transcript text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Debug")
            }

            Section {
                Picker("Model", selection: $model.whisperModel) {
                    ForEach(WhisperModelOption.catalog) { option in
                        Text("\(option.label) · \(option.detail)").tag(option.id)
                    }
                }
                .disabled(!model.canStartRecording)
                engineStatus
            } header: {
                Text("Saved audio: high-quality pass")
            } footer: {
                Text("Whisper is used only for saved audio. Its model downloads when you transcribe a file. Live speech uses the live engine chosen above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var engineStatus: some View {
        switch model.live.engineState {
        case .downloading(let name, let fraction):
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                    .controlSize(.small)
                Text("Downloading \(WhisperModelOption.label(for: name))… \(Int(fraction * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .loading(let name):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading \(WhisperModelOption.label(for: name))…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .ready:
            if let message = model.live.loadFailureMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("Model loaded and ready", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .notDownloaded:
            Label("Downloads when you transcribe saved audio", systemImage: "arrow.down.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .unloaded:
            EmptyView()
        }
    }
}

// MARK: - Speakers

private struct SpeakerPreferences: View {
    @Environment(RecorderModel.self) private var model
    @State private var confirmingDeleteAll = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Label speakers", isOn: $model.speakerLabelsEnabled)
                Text("Live lines are labeled You (microphone) or Them (desktop audio) from the channel layout. Transcribing a saved file transcribes each channel on its own, so your own voice is always You, and the other voices are separated on-device and labeled Speaker 1, 2, ... (~50 MB one-time model download).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Labels")
            }

            Section {
                Toggle("Match voices to saved profiles", isOn: $model.voiceProfilesEnabled)
                Text("Renaming a speaker stores what that voice sounds like, so the same person is recognised in later recordings. A voiceprint is biometric data under GDPR Art. 9. It is kept in Application Support, never in the recording folder, so a transcript you share carries none.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Voice profiles")
            }

            Section {
                if model.speakerStore.profiles.isEmpty {
                    Text("No saved voices yet. Rename a speaker in a finished transcript to create one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.speakerStore.profiles) { profile in
                        HStack {
                            Text(profile.name)
                            Spacer()
                            Text("\(profile.centroids.count) sample\(profile.centroids.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button {
                                try? model.speakerStore.delete(profileID: profile.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete \(profile.name)'s voice profile")
                        }
                    }

                    Button("Delete all voice data", role: .destructive) {
                        confirmingDeleteAll = true
                    }
                    .confirmationDialog(
                        "Delete every saved voiceprint?",
                        isPresented: $confirmingDeleteAll,
                        titleVisibility: .visible
                    ) {
                        Button("Delete all voice data", role: .destructive) {
                            try? model.speakerStore.deleteAllVoiceData()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This removes every profile and every stored voiceprint, including ones waiting to be named. Transcripts keep the names already written into them.")
                    }
                }
            } header: {
                Text("Saved voices")
            }
        }
        .formStyle(.grouped)
    }
}

private struct CoachPreferences: View {
    @Environment(RecorderModel.self) private var model
    @AppStorage("coachShowsClarity") private var showsClarity = true
    @AppStorage("trainingKeepsAudio") private var trainingKeepsAudio = true

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Show the voice coach during recordings", isOn: $model.coachEnabled)
                Text("A small bar under the camera shows your energy and lights a tortoise when you speak faster than your usual pace. It only listens to your voice while the other side is quiet. Other checks run in the background and only appear once your labels show they are right nine times in ten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show clarity as a thin line under the energy bar", isOn: $showsClarity)
                Text("Clarity is how far your syllables stand apart and how strong your consonants are, against your own usual. The line appears once the app knows your usual: after the voice check in Training, or after three recordings with two minutes of your speech.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Training") {
                Button("Open Training…") {
                    TrainingWindow.shared.show(model: model)
                }
                Toggle("Keep the audio of training takes", isOn: $trainingKeepsAudio)
                Text("Practice a presentation, a talk on stage or a meeting answer with live feedback, and drill articulation and English sounds. Takes are saved like recordings, with a title that starts with Training. Kept audio lets you listen to flagged moments afterwards.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Does the cue help?") {
                Toggle("Skip half of the cues on purpose", isOn: $model.coachWithholding)
                Text("Each time a cue would light, a coin flip decides whether it shows. Skipped moments are still logged, and some calls show no cues at all, more often as the weeks go on. Comparing cued and uncued moments later tells you whether the cue changed anything, or whether you would have slowed down anyway.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Labels") {
                Button("Review flagged moments…") {
                    CoachReviewWindow.shared.show(model: model)
                }
                Text("Listen to the clips of flagged moments and mark each one right or a false alarm, ideally once a week. A check joins the HUD only when your labels show it is right nine times in ten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
