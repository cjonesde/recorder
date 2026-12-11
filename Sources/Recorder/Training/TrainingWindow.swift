import AppKit
import AVFoundation
import Observation
import SwiftUI
import VoiceCoach

@MainActor
final class TrainingWindow: NSObject, NSWindowDelegate {
    static let shared = TrainingWindow()

    private var window: NSWindow?

    func show(model: RecorderModel) {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let root = TrainingView().environment(model).environment(TrainingStore.shared)
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = "Training"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 960, height: 700))
        window.contentMinSize = NSSize(width: 840, height: 580)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

enum TrainingSelection: Hashable {
    case voiceCheck
    case scenario(String)
    case twisters
    case sound(SoundCategory)
    case progress

    var needsEnglish: Bool {
        if case .sound = self { return true }
        return false
    }
}

@MainActor
@Observable
final class TrainingSession {
    var selection: TrainingSelection = .scenario(TrainingScenario.presentation.id)
    var language: String = Preferences.trainingLanguage {
        didSet { Preferences.trainingLanguage = language }
    }
    var promptIndex = 0
    var script = ""
    var usesScript = false
    var blind = false
    var focus: TrainingMeasure?
    var voiceStep: VoiceCheckStep = .normal

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    var takeLanguage: String { selection.needsEnglish ? "en-US" : language }

    var scenario: TrainingScenario? {
        guard case .scenario(let id) = selection else { return nil }
        return TrainingScenario.find(id)
    }

    var prompt: String? {
        guard let prompts = scenario?.prompts(language: takeLanguage), !prompts.isEmpty else { return nil }
        return prompts[promptIndex % prompts.count]
    }

    func plan(deck: PersonalDeck) -> TrainingPlan? {
        switch selection {
        case .voiceCheck:
            return TrainingPlan.voiceCheck(voiceStep, language: takeLanguage)
        case .scenario:
            return scenario?.plan(language: takeLanguage, focus: focus, blind: blind, script: usesScript ? script : nil)
        case .twisters:
            return TrainingPlan.drill(DrillCatalog.twisterSession(language: takeLanguage))
        case .sound(let category):
            var random = SystemRandomNumberGenerator()
            guard let drill = DrillCatalog.pairSession(category, due: deck.due(category), random: &random) else { return nil }
            return TrainingPlan.drill(drill)
        case .progress:
            return nil
        }
    }

    var canStart: Bool {
        switch selection {
        case .progress: return false
        case .scenario: return scenario != nil
        default: return true
        }
    }

    func shows(_ result: TrainingResult) -> Bool {
        switch selection {
        case .voiceCheck: return result.plan.kind == .voiceCheck
        case .scenario(let id): return result.plan.kind == .scenario && result.plan.id == id
        case .twisters: return result.plan.kind == .drill && result.plan.drill?.category == .twister
        case .sound(let category): return result.plan.kind == .drill && result.plan.drill?.category == category
        case .progress: return false
        }
    }

    func advanceVoiceStep(after result: TrainingResult?, profile: TrainingProfile?) {
        guard let result, result.plan.kind == .voiceCheck, let profile else { return }
        if profile.rate == nil {
            voiceStep = .normal
        } else if profile.mumbled == nil {
            voiceStep = .mumbled
        } else if profile.crisp == nil {
            voiceStep = .crisp
        }
    }

    func speak(_ text: String, language: String? = nil) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language ?? takeLanguage)
        synthesizer.speak(utterance)
    }

    func hush() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

struct TrainingView: View {
    @Environment(RecorderModel.self) private var model
    @Environment(TrainingStore.self) private var store
    @State private var session = TrainingSession()

    var body: some View {
        HStack(spacing: 0) {
            TrainingSidebar(session: session)
                .frame(width: 230)
                .disabled(model.state != .idle)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.lastTrainingResult) { _, result in
            session.advanceVoiceStep(after: result, profile: store.profile(mic: CoachController.currentMicrophoneName()))
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let take = model.activeTraining, model.state != .idle {
            TrainingLiveView(take: take, session: session)
        } else if session.selection == .progress {
            TrainingProgressView()
        } else {
            TrainingSetupView(session: session)
        }
    }
}

private struct TrainingSidebar: View {
    @Environment(TrainingStore.self) private var store
    let session: TrainingSession

    static func symbol(_ scenario: TrainingScenario) -> String {
        switch scenario.id {
        case "presentation": return "chart.bar.doc.horizontal"
        case "stage": return "music.mic"
        case "meeting": return "person.3"
        case "questions": return "questionmark.bubble"
        case "pitch": return "timer"
        default: return "headphones"
        }
    }

    var body: some View {
        let selection = Binding<TrainingSelection?>(
            get: { session.selection },
            set: { if let value = $0 { session.selection = value } }
        )
        List(selection: selection) {
            Section("Start here") {
                Label("Voice check", systemImage: "waveform").tag(TrainingSelection.voiceCheck)
            }
            Section("Scenarios") {
                ForEach(TrainingScenario.all) { scenario in
                    Label(scenario.title, systemImage: Self.symbol(scenario)).tag(TrainingSelection.scenario(scenario.id))
                }
            }
            Section("Articulation") {
                Label("Tongue twisters", systemImage: "mouth").tag(TrainingSelection.twisters)
            }
            Section("English sounds") {
                ForEach(DrillCatalog.accentCategories, id: \.self) { category in
                    HStack {
                        Text(category.title)
                        Spacer()
                        let due = store.deck.due(category).count
                        if due > 0 {
                            Text("\(due)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .background(Capsule().fill(Color.orange.opacity(0.25)))
                        }
                    }
                    .tag(TrainingSelection.sound(category))
                }
            }
            Section("Review") {
                Label("Progress", systemImage: "chart.line.uptrend.xyaxis").tag(TrainingSelection.progress)
            }
        }
        .listStyle(.sidebar)
    }
}

private struct TrainingSetupView: View {
    @Environment(RecorderModel.self) private var model
    @Environment(TrainingStore.self) private var store
    @Bindable var session: TrainingSession

    private var microphone: String { CoachController.currentMicrophoneName() }
    private var profile: TrainingProfile? { store.profile(mic: microphone) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch session.selection {
                case .voiceCheck: voiceCheck
                case .scenario: scenarioSetup
                case .twisters: drillSetup(.twister)
                case .sound(let category): drillSetup(category)
                case .progress: EmptyView()
                }
                startRow
                if let result = model.lastTrainingResult, session.shows(result) {
                    Divider()
                    TrainingDebriefView(result: result, session: session)
                }
            }
            .padding(24)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private var startRow: some View {
        HStack(spacing: 12) {
            Button {
                start()
            } label: {
                Label("Start", systemImage: "record.circle")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canStartRecording || !session.canStart)
            if !session.selection.needsEnglish {
                Picker("Language", selection: $session.language) {
                    ForEach(TranscriptionLanguage.options, id: \.id) { option in
                        Text(option.label).tag(option.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if let status = model.statusMessage {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func start() {
        guard let plan = session.plan(deck: store.deck) else { return }
        model.startTraining(plan, language: session.takeLanguage)
    }

    @ViewBuilder
    private var scenarioSetup: some View {
        if let scenario = session.scenario {
            VStack(alignment: .leading, spacing: 6) {
                Text(scenario.title).font(.largeTitle.bold())
                Text(scenario.situation).foregroundStyle(.secondary)
            }
            Label(scenario.coaching, systemImage: "lightbulb")
                .font(.callout)
            if profile?.isComplete != true {
                Label("Run the voice check once on this microphone. Until then pace uses a default reference and clarity and energy start late.", systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    if session.usesScript {
                        TextEditor(text: $session.script)
                            .font(.body)
                            .frame(minHeight: 110)
                        Text("Paste your own text. Each word turns green as the recognizer hears it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let prompt = session.prompt {
                        Text(prompt).font(.title3)
                        HStack {
                            Button("Another prompt") { session.promptIndex += 1 }
                            if scenario.promptsAreQuestions {
                                Text("The question is read aloud when the take starts.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Toggle("Use my own script", isOn: $session.usesScript)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            } label: {
                Text("\(Int(scenario.seconds)) seconds")
            }
            TargetList(plan: scenario.plan(language: session.takeLanguage, focus: session.focus))
            HStack(spacing: 16) {
                Picker("Focus", selection: $session.focus) {
                    Text("Scenario default").tag(TrainingMeasure?.none)
                    ForEach(TrainingMeasure.allCases.filter { scenario.targets[$0] != nil }, id: \.self) { measure in
                        Text(measure.title).tag(TrainingMeasure?.some(measure))
                    }
                }
                .fixedSize()
                Toggle("Blind take", isOn: $session.blind)
            }
            if store.history.suggestsBlindTake(for: scenario.id), !session.blind {
                Text("Two takes with meters since the last blind one. Try a blind take: the meters stay hidden until you stop, which shows whether the skill holds without them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func drillSetup(_ category: SoundCategory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(category.title).font(.largeTitle.bold())
            Text(category.tip).foregroundStyle(.secondary)
        }
        if category.isAccent {
            Text("Read each line aloud. A word counts when the recognizer hears the word you meant. If it hears the other word of the pair, that is a slip, and the word comes back in later sessions until you got it right three times.")
                .font(.callout)
            let due = store.deck.due(category)
            if !due.isEmpty {
                Label("Coming back today: \(due.joined(separator: ", "))", systemImage: "arrow.counterclockwise")
                    .font(.callout)
            }
        } else {
            Text("Each line comes twice: first slow with every consonant exaggerated, then at speaking pace and just as clear. Watch the clarity meter.")
                .font(.callout)
        }
    }

    @ViewBuilder
    private var voiceCheck: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Voice check").font(.largeTitle.bold())
            Text("Three short readings of the same passage teach the app your usual pace and level on this microphone, and what mumbled and crisp sound like from you. About one minute in total.")
                .foregroundStyle(.secondary)
            Text("Microphone: \(microphone)").font(.caption).foregroundStyle(.secondary)
        }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(VoiceCheckStep.allCases, id: \.self) { step in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: done(step) ? "checkmark.circle.fill" : (step == session.voiceStep ? "circle.inset.filled" : "circle"))
                        .foregroundStyle(done(step) ? Color.green : Color.secondary)
                    Text(step.instruction)
                        .fontWeight(step == session.voiceStep ? .semibold : .regular)
                }
                .contentShape(Rectangle())
                .onTapGesture { session.voiceStep = step }
            }
        }
        GroupBox {
            Text(DrillCatalog.voiceCheckPassage[String(session.takeLanguage.prefix(2))] ?? DrillCatalog.voiceCheckPassage["en"] ?? "")
                .font(.title3)
                .padding(6)
        }
        if let measurable = profile?.clarityIsMeasurable {
            Label(
                measurable
                    ? "Mumbled and crisp sound different enough on this microphone. The clarity meter is calibrated to you."
                    : "Mumbled and crisp sounded almost the same on this microphone, so the clarity meter falls back to your usual level. Try again closer to the microphone.",
                systemImage: measurable ? "checkmark.seal" : "exclamationmark.triangle"
            )
            .font(.callout)
            Button("Forget this microphone") { store.forgetProfile(mic: microphone) }
                .buttonStyle(.link)
        }
    }

    private func done(_ step: VoiceCheckStep) -> Bool {
        switch step {
        case .normal: return profile?.rate != nil
        case .mumbled: return profile?.mumbled != nil
        case .crisp: return profile?.crisp != nil
        }
    }
}

private struct TargetList: View {
    let plan: TrainingPlan

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(TrainingMeasure.allCases.filter { plan.targets[$0] != nil }, id: \.self) { measure in
                HStack(spacing: 6) {
                    Image(systemName: plan.focus.contains(measure) ? "scope" : "circle")
                        .foregroundStyle(plan.focus.contains(measure) ? Color.accentColor : Color.secondary)
                    Text(measure.title).fontWeight(plan.focus.contains(measure) ? .semibold : .regular)
                    Text(MeasureFormat.band(measure, plan.targets[measure])).foregroundStyle(.secondary)
                }
                .font(.callout)
                .help(measure.explanation)
            }
        }
    }
}

enum MeasureFormat {
    static func range(_ measure: TrainingMeasure) -> ClosedRange<Double> {
        switch measure {
        case .pace: return 0.5...1.6
        case .melody: return 0...12
        case .pauses: return 0...25
        default: return 0...1
        }
    }

    static func value(_ measure: TrainingMeasure, _ value: Double?) -> String {
        guard let value else { return "…" }
        switch measure {
        case .melody: return String(format: "%.1f st", value)
        case .pauses: return String(format: "%.0f s", value)
        default: return "\(Int((value * 100).rounded()))%"
        }
    }

    static func band(_ measure: TrainingMeasure, _ band: TargetBand?) -> String {
        guard let band else { return "" }
        switch (band.low, band.high) {
        case let (low?, high?): return "\(value(measure, low)) to \(value(measure, high))"
        case let (low?, nil): return "at least \(value(measure, low))"
        case let (nil, high?): return "at most \(value(measure, high))"
        default: return ""
        }
    }

    static func position(_ measure: TrainingMeasure, _ value: Double) -> Double {
        let range = range(measure)
        return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }
}

private struct MeasureGauge: View {
    let measure: TrainingMeasure
    let reading: MeasureReading
    let focused: Bool

    private var tint: Color {
        switch reading.inBand {
        case .some(true): return .green
        case .some(false): return .orange
        case .none: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(measure.title).font(.callout.weight(focused ? .bold : .regular))
                Spacer()
                Text(MeasureFormat.value(measure, reading.value))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(tint)
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let low = reading.band?.low.map { MeasureFormat.position(measure, $0) } ?? 0
                let high = reading.band?.high.map { MeasureFormat.position(measure, $0) } ?? 1
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    if reading.band != nil {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.green.opacity(0.28))
                            .frame(width: max(2, width * (high - low)))
                            .offset(x: width * low)
                    }
                    if let value = reading.value {
                        Circle()
                            .fill(tint)
                            .frame(width: 12, height: 12)
                            .offset(x: max(0, width * MeasureFormat.position(measure, value) - 6))
                            .animation(.easeOut(duration: 0.3), value: value)
                    }
                }
            }
            .frame(height: 12)
            Text(MeasureFormat.band(measure, reading.band))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(focused ? 0.07 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
        .help(measure.explanation)
    }
}

private struct VoiceRibbon: View {
    let points: [RibbonPoint]
    let center: Double?
    let endings: [EndingMark]

    static let semitoneSpan = 16.0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                guard let first = points.first, let last = points.last, last.t > first.t else { return }
                let middle = center ?? points.compactMap(\.semitone).reduce(0, +) / Double(max(1, points.compactMap(\.semitone).count))
                let span = max(1, last.t - first.t)
                for point in points {
                    let x = (point.t - first.t) / span * size.width
                    let bar = CGRect(x: x, y: size.height * (1 - 0.35 * point.level), width: max(1, size.width / CGFloat(points.count)), height: size.height * 0.35 * point.level)
                    context.fill(Path(bar), with: .color(.primary.opacity(0.12)))
                    guard let semitone = point.semitone else { continue }
                    let offset = min(1, max(-1, (semitone - middle) / (Self.semitoneSpan / 2)))
                    let y = size.height * 0.5 * (1 - offset * 0.9)
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3, height: 3)), with: .color(.accentColor))
                }
            }
            .frame(height: 70)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
            HStack(spacing: 6) {
                Text("Sentence endings").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(endings.enumerated()), id: \.offset) { _, mark in
                    Image(systemName: Self.symbol(mark))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(mark.shape == .rise || mark.trailing ? Color.orange : Color.green)
                }
            }
        }
    }

    static func symbol(_ mark: EndingMark) -> String {
        if mark.trailing { return "arrow.down.right.circle" }
        switch mark.shape {
        case .fall: return "arrow.down.right"
        case .rise: return "arrow.up.right"
        case .level: return "arrow.right"
        case .unclear: return "minus"
        }
    }
}

private struct DrillText: View {
    let drill: DrillSession
    let progress: DrillProgress?
    let session: TrainingSession

    private func line(_ index: Int) -> AttributedString {
        let tokens = progress?.tokens.filter { $0.item == index } ?? []
        guard !tokens.isEmpty else { return AttributedString(drill.items[index].text) }
        var line = AttributedString()
        for token in tokens {
            var word = AttributedString(token.text)
            var color = Color.secondary
            switch token.state {
            case .pending:
                break
            case .heard:
                color = .green
            case .slip(let heard):
                color = .red
                word.swiftUI.strikethroughStyle = Text.LineStyle.single
                word.append(AttributedString(" \(heard)"))
            case .other(let heard):
                color = .orange
                word.append(AttributedString(" (\(heard))"))
            case .missed:
                word.swiftUI.strikethroughStyle = Text.LineStyle.single
            }
            if token.isTarget { word.inlinePresentationIntent = .stronglyEmphasized }
            word.swiftUI.foregroundColor = token.tentative ? color.opacity(0.5) : color
            line.append(word)
            line.append(AttributedString(" "))
        }
        return line
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(drill.items.enumerated()), id: \.offset) { index, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line(index)).font(.title2)
                                if let note = item.note {
                                    Text(note).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                session.speak(item.text, language: drill.language == "de" ? "de-DE" : "en-US")
                            } label: {
                                Image(systemName: "speaker.wave.2")
                            }
                            .buttonStyle(.borderless)
                            .help("Hear it")
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(progress?.currentItem == index ? 0.1 : 0)))
                        .id(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: progress?.currentItem) { _, current in
                guard let current else { return }
                withAnimation { reader.scrollTo(current, anchor: .center) }
            }
        }
    }
}

private struct TrainingLiveView: View {
    @Environment(RecorderModel.self) private var model
    let take: TrainingTake
    let session: TrainingSession

    private var snapshot: TrainingSnapshot { model.coach.training ?? TrainingSnapshot() }
    private var plan: TrainingPlan { take.plan }

    private var clock: String {
        let elapsed = Int(model.elapsed)
        let now = String(format: "%d:%02d", elapsed / 60, elapsed % 60)
        guard let limit = plan.seconds else { return now }
        return "\(now) / \(String(format: "%d:%02d", Int(limit) / 60, Int(limit) % 60))"
    }

    private var overtime: Bool { plan.seconds.map { model.elapsed > $0 } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(plan.title).font(.title2.bold())
                Spacer()
                Text(clock)
                    .font(.title2.monospacedDigit())
                    .foregroundStyle(overtime ? Color.red : Color.primary)
                Button("Discard") { model.trashAndStop() }
                Button {
                    session.hush()
                    model.saveAndStop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.isCapturing)
            }
            if plan.blind {
                Label("Blind take. The meters stay hidden until you stop.", systemImage: "eye.slash")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                cueBanner
                gauges
                VoiceRibbon(points: snapshot.ribbon, center: snapshot.centerSemitone, endings: snapshot.endings)
            }
            content
            Spacer(minLength: 0)
            heard
        }
        .padding(24)
        .onAppear {
            guard plan.kind == .scenario, plan.drill == nil,
                  let scenario = TrainingScenario.find(plan.id), scenario.promptsAreQuestions, let prompt = session.prompt else { return }
            session.speak(prompt, language: take.language)
        }
        .onDisappear { session.hush() }
    }

    private var cueBanner: some View {
        HStack(spacing: 14) {
            if let cue = snapshot.cue {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cue.headline).font(.system(size: 34, weight: .bold))
                    Text(cue.detail).font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text(snapshot.speaking ? "On target" : "Speak when you are ready")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .frame(minHeight: 70)
        .animation(.easeOut(duration: 0.2), value: snapshot.cue)
    }

    private var gauges: some View {
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                ForEach(TrainingMeasure.allCases.filter { plan.targets[$0] != nil }, id: \.self) { measure in
                    MeasureGauge(
                        measure: measure,
                        reading: snapshot.readings[measure] ?? MeasureReading(value: nil, band: plan.targets[measure], inBand: nil, score: nil),
                        focused: plan.focus.contains(measure)
                    )
                }
            }
            if snapshot.usesDefaultPace {
                Text("Pace is compared with a default reference until the voice check has run.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let drill = plan.drill {
            if let step = plan.voiceCheck {
                Text(step.instruction).font(.callout.weight(.semibold))
            }
            DrillText(drill: drill, progress: snapshot.drill, session: session)
        } else if let prompt = session.prompt {
            GroupBox {
                Text(prompt)
                    .font(.title3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
        }
    }

    private var heard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "ear").foregroundStyle(.secondary)
            Text(model.live.hypothesis.isEmpty ? (model.live.confirmedLines.last?.text ?? "…") : model.live.hypothesis)
                .lineLimit(2)
                .foregroundStyle(.secondary)
            Spacer()
            if !snapshot.slips.isEmpty {
                Text("th with a hiss: \(snapshot.slips.filter { $0.category == .th && $0.heardAs == nil }.map(\.word).suffix(4).joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .font(.callout)
    }
}

private struct TrainingDebriefView: View {
    @Environment(RecorderModel.self) private var model
    @Environment(TrainingStore.self) private var store
    let result: TrainingResult
    let session: TrainingSession

    private var best: Double? { store.history.best(for: result.plan.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Last take").font(.title2.bold())
                if let score = result.score ?? result.drill?.targetAccuracy ?? result.drill?.wordAccuracy {
                    Text("\(Int((score * 100).rounded()))%")
                        .font(.system(size: 34, weight: .bold).monospacedDigit())
                    if let best {
                        Text("best \(Int((best * 100).rounded()))%").font(.callout).foregroundStyle(.secondary)
                    }
                }
                if result.plan.blind {
                    Label("blind", systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(format: "%.0f s speaking", result.ownSeconds)).font(.caption).foregroundStyle(.secondary)
            }
            if result.plan.kind == .voiceCheck {
                Text(result.ownSeconds >= TrainingProfile.minimumOwnSeconds ? "Saved for this microphone." : "Too short to use. Read the whole passage.")
                    .font(.callout)
            }
            if let focus = result.nextFocus, result.plan.kind == .scenario {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("One thing for the next take: \(focus.title)").font(.headline)
                            if let cue = result.cue(for: focus) {
                                Text("\(cue.headline). \(cue.detail)").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Again, only this") {
                            session.focus = focus
                            session.blind = false
                            guard let plan = session.plan(deck: store.deck) else { return }
                            model.startTraining(plan, language: session.takeLanguage)
                        }
                        .disabled(!model.canStartRecording)
                    }
                    .padding(4)
                }
            }
            if !result.measures.isEmpty, result.plan.kind == .scenario {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(TrainingMeasure.allCases.filter { result.measures[$0]?.band != nil }, id: \.self) { measure in
                        let entry = result.measures[measure]
                        HStack(spacing: 10) {
                            Text(measure.title).frame(width: 90, alignment: .leading)
                            ProgressView(value: entry?.score ?? 0)
                                .tint((entry?.score ?? 0) >= 0.8 ? Color.green : Color.orange)
                                .frame(width: 160)
                            Text(entry?.score.map { "\(Int(($0 * 100).rounded()))% of the time in range" } ?? "not measured")
                                .font(.callout)
                            Spacer()
                            Text("typical \(MeasureFormat.value(measure, entry?.median)), target \(MeasureFormat.band(measure, entry?.band))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let drill = result.drill, result.plan.kind != .voiceCheck {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(drill.wordsHeard) of \(drill.words) words heard as written, \(drill.itemsRead) of \(drill.items) lines read")
                        .font(.callout)
                    ForEach(Array(drill.misses.enumerated()), id: \.offset) { _, miss in
                        HStack(spacing: 8) {
                            Image(systemName: miss.isSlip ? "xmark.circle.fill" : "questionmark.circle")
                                .foregroundStyle(miss.isSlip ? Color.red : Color.orange)
                            Text(miss.word).fontWeight(.semibold)
                            Text("heard as \(miss.heardAs ?? "something else")").foregroundStyle(.secondary)
                            Button {
                                session.speak(miss.word, language: "en-US")
                            } label: {
                                Image(systemName: "speaker.wave.2")
                            }
                            .buttonStyle(.borderless)
                        }
                        .font(.callout)
                    }
                }
            }
            let hissed = result.slips.filter { $0.heardAs == nil }.map(\.word)
            if !hissed.isEmpty {
                Label("th with a hiss: \(hissed.joined(separator: ", "))", systemImage: "globe.americas")
                    .font(.callout)
            }
            Button("Listen to the flagged moments…") {
                CoachReviewWindow.shared.show(model: model)
            }
            .buttonStyle(.link)
        }
    }
}

private struct TrainingProgressView: View {
    @Environment(TrainingStore.self) private var store

    private var plans: [(id: String, title: String)] {
        var seen = Set<String>()
        return store.history.records.reversed().compactMap { record in
            seen.insert(record.planID).inserted ? (record.planID, record.title) : nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Progress").font(.largeTitle.bold())
                let week = store.history.practiceSeconds(since: Date().addingTimeInterval(-7 * 86_400))
                Text("\(Int((week / 60).rounded())) minutes of practice in the last seven days, \(store.deck.count) words in your deck.")
                    .foregroundStyle(.secondary)
                if plans.isEmpty {
                    Text("No takes yet. Pick a scenario and press Start.")
                }
                ForEach(plans, id: \.id) { plan in
                    let records = store.history.records(for: plan.id)
                    let scores = records.compactMap { $0.score ?? $0.accuracy }
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.title).font(.headline)
                            Text("\(records.count) takes").font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(width: 200, alignment: .leading)
                        Sparkline(values: Array(scores.suffix(20)))
                            .frame(width: 220, height: 34)
                        if let last = scores.last {
                            Text("last \(Int((last * 100).rounded()))%").font(.callout.monospacedDigit())
                        }
                        if let best = scores.max() {
                            Text("best \(Int((best * 100).rounded()))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
                let due = store.deck.due(limit: 40)
                if !due.isEmpty {
                    Divider()
                    Text("Words that come back").font(.headline)
                    Text(due.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Sparkline: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            var path = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(
                    x: size.width * CGFloat(index) / CGFloat(values.count - 1),
                    y: size.height * (1 - CGFloat(min(1, max(0, value))))
                )
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(.accentColor), lineWidth: 2)
        }
    }
}
