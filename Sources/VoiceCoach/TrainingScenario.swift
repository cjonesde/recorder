import Foundation

public struct TrainingScenario: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let situation: String
    public let coaching: String
    public let preset: CoachPreset
    public let seconds: Double
    public let targets: [TrainingMeasure: TargetBand]
    public let focus: [TrainingMeasure]
    public let prompts: [String: [String]]
    public let promptsAreQuestions: Bool

    public func prompts(language: String) -> [String] {
        prompts[String(language.prefix(2)).lowercased()] ?? prompts["en"] ?? []
    }

    public func plan(language: String, focus override: TrainingMeasure? = nil, blind: Bool = false, seconds limit: Double? = nil, script: String? = nil) -> TrainingPlan {
        var targets = targets
        if String(language.prefix(2)).lowercased() == "en" { targets[.accent] = TargetBand(high: 0.2) }
        let drill = script.flatMap { text -> DrillSession? in
            let session = DrillCatalog.scriptSession(text: text, language: language)
            return session.items.isEmpty ? nil : session
        }
        return TrainingPlan(
            kind: .scenario,
            id: id,
            title: title,
            targets: targets,
            focus: override.map { [$0] } ?? focus,
            seconds: limit ?? seconds,
            drill: drill,
            blind: blind
        )
    }
}

extension TrainingScenario {
    public static let all: [TrainingScenario] = [presentation, stage, meeting, questions, pitch, podcast]

    public static func find(_ id: String) -> TrainingScenario? {
        all.first { $0.id == id }
    }

    public static let presentation = TrainingScenario(
        id: "presentation",
        title: "Presentation",
        situation: "You present slides to a group on a call. They cannot interrupt you easily, so they depend on your pace and your pauses.",
        coaching: "One thought per breath. Pause after each point long enough to feel slightly too long.",
        preset: .presentation,
        seconds: 120,
        targets: [
            .pace: TargetBand(low: 0.85, high: 1.05),
            .energy: TargetBand(low: 0.6),
            .clarity: TargetBand(low: 0.5),
            .melody: TargetBand(low: 5),
            .pauses: TargetBand(high: 12),
            .endings: TargetBand(high: 0.25),
            .trailing: TargetBand(high: 0.25),
            .soStarts: TargetBand(high: 0.2),
        ],
        focus: [.pace, .pauses, .endings],
        prompts: [
            "en": [
                "Explain one slide: what it shows, why it matters, what happens next.",
                "Present last quarter's result of your team in three points.",
                "Walk the group through a decision you need from them today.",
                "Explain a technical topic to people who are not engineers.",
                "Open the meeting: goal, agenda, and what you expect at the end.",
            ],
            "de": [
                "Erkläre eine Folie: was sie zeigt, warum das zählt, was als Nächstes passiert.",
                "Stelle das Ergebnis deines Teams aus dem letzten Quartal in drei Punkten vor.",
                "Führe die Gruppe zu einer Entscheidung, die du heute von ihr brauchst.",
                "Erkläre ein technisches Thema für Menschen ohne Technikhintergrund.",
                "Eröffne das Meeting: Ziel, Ablauf und was am Ende stehen soll.",
            ],
        ],
        promptsAreQuestions: false
    )

    public static let stage = TrainingScenario(
        id: "stage",
        title: "Talk on stage",
        situation: "You stand in front of a room. Sound travels slowly, people need time, and the last row decides how loud you are.",
        coaching: "Slower than feels natural, bigger than feels natural. Silence is part of the talk.",
        preset: .presentation,
        seconds: 90,
        targets: [
            .pace: TargetBand(low: 0.75, high: 0.95),
            .energy: TargetBand(low: 0.75),
            .clarity: TargetBand(low: 0.55),
            .melody: TargetBand(low: 6.5),
            .pauses: TargetBand(high: 10),
            .endings: TargetBand(high: 0.2),
            .trailing: TargetBand(high: 0.15),
        ],
        focus: [.energy, .pauses, .trailing, .melody],
        prompts: [
            "en": [
                "The first minute of your talk: hook, promise, and why you.",
                "Tell a 90 second story that makes exactly one point.",
                "Deliver your closing line three times, each time slower.",
                "Explain the one idea you want the room to remember tomorrow.",
                "Introduce the next speaker with warmth and energy.",
            ],
            "de": [
                "Die erste Minute deines Vortrags: Einstieg, Versprechen und warum du.",
                "Erzähle in 90 Sekunden eine Geschichte mit genau einer Aussage.",
                "Sprich deinen Schlusssatz dreimal, jedes Mal langsamer.",
                "Erkläre die eine Idee, die der Saal morgen noch wissen soll.",
                "Kündige die nächste Rednerin warm und mit Energie an.",
            ],
        ],
        promptsAreQuestions: false
    )

    public static let meeting = TrainingScenario(
        id: "meeting",
        title: "Speaking up in a meeting",
        situation: "A call with several people. You get a short window, so the point comes first and the sentence ends with the voice down.",
        coaching: "Answer in the first sentence. Then one reason. Then stop.",
        preset: .group,
        seconds: 45,
        targets: [
            .pace: TargetBand(low: 0.9, high: 1.15),
            .energy: TargetBand(low: 0.5),
            .clarity: TargetBand(low: 0.5),
            .pauses: TargetBand(high: 15),
            .endings: TargetBand(high: 0.25),
            .trailing: TargetBand(high: 0.25),
            .soStarts: TargetBand(high: 0.15),
        ],
        focus: [.soStarts, .endings, .clarity],
        prompts: [
            "en": [
                "Where does your project stand right now?",
                "Why is this taking longer than planned?",
                "What do you need from this group to move forward?",
                "You disagree with the proposal. What do you suggest instead?",
                "Can you summarise the risk in two sentences?",
                "What did we decide last week, and what changed since?",
            ],
            "de": [
                "Wo steht dein Projekt gerade?",
                "Warum dauert das länger als geplant?",
                "Was brauchst du von dieser Runde, um weiterzukommen?",
                "Du siehst den Vorschlag anders. Was schlägst du stattdessen vor?",
                "Kannst du das Risiko in zwei Sätzen zusammenfassen?",
                "Was haben wir letzte Woche entschieden, und was hat sich seitdem geändert?",
            ],
        ],
        promptsAreQuestions: true
    )

    public static let questions = TrainingScenario(
        id: "questions",
        title: "Questions and answers",
        situation: "Someone asks you something you did not prepare. You think while you speak, which is when pace and endings slip.",
        coaching: "Take a breath before the first word. Point, reason, example, point.",
        preset: .oneOnOne,
        seconds: 60,
        targets: [
            .pace: TargetBand(low: 0.85, high: 1.1),
            .energy: TargetBand(low: 0.5),
            .clarity: TargetBand(low: 0.5),
            .pauses: TargetBand(high: 15),
            .endings: TargetBand(high: 0.25),
            .trailing: TargetBand(high: 0.25),
            .soStarts: TargetBand(high: 0.15),
        ],
        focus: [.pace, .endings, .soStarts],
        prompts: [
            "en": [
                "What is the hardest part of your job, and how do you handle it?",
                "Which decision of the last year would you make differently?",
                "How do you explain what your company does to a stranger?",
                "What should your industry stop doing?",
                "What did you change your mind about recently?",
                "Why should we trust your numbers?",
            ],
            "de": [
                "Was ist das Schwierigste an deiner Arbeit, und wie gehst du damit um?",
                "Welche Entscheidung des letzten Jahres würdest du heute anders treffen?",
                "Wie erklärst du einem Fremden, was deine Firma macht?",
                "Womit sollte deine Branche aufhören?",
                "Wobei hast du zuletzt deine Meinung geändert?",
                "Warum sollten wir deinen Zahlen vertrauen?",
            ],
        ],
        promptsAreQuestions: true
    )

    public static let pitch = TrainingScenario(
        id: "pitch",
        title: "Pitch and introduction",
        situation: "You have one minute and no second chance: an introduction round, an elevator, the start of a sales call.",
        coaching: "Know your last sentence before you start. End on it, on time, voice down.",
        preset: .oneOnOne,
        seconds: 60,
        targets: [
            .pace: TargetBand(low: 0.9, high: 1.1),
            .energy: TargetBand(low: 0.65),
            .clarity: TargetBand(low: 0.5),
            .melody: TargetBand(low: 5.5),
            .endings: TargetBand(high: 0.2),
            .trailing: TargetBand(high: 0.2),
        ],
        focus: [.energy, .endings, .pace],
        prompts: [
            "en": [
                "Introduce yourself to a new team in 60 seconds.",
                "Pitch your product to someone who has never heard of it.",
                "Explain what you do and why it matters, in 30 seconds.",
                "Convince a sceptical buyer to take a second meeting.",
            ],
            "de": [
                "Stelle dich einem neuen Team in 60 Sekunden vor.",
                "Stelle dein Produkt jemandem vor, der noch nie davon gehört hat.",
                "Erkläre in 30 Sekunden, was du machst und warum das zählt.",
                "Überzeuge eine skeptische Käuferin von einem zweiten Termin.",
            ],
        ],
        promptsAreQuestions: false
    )

    public static let podcast = TrainingScenario(
        id: "podcast",
        title: "Podcast and interview",
        situation: "A conversation that others listen to later. Nobody sees you, so the voice carries everything.",
        coaching: "Smile on the first word. Vary pitch and pace the way you would with a friend.",
        preset: .oneOnOne,
        seconds: 120,
        targets: [
            .pace: TargetBand(low: 0.9, high: 1.15),
            .energy: TargetBand(low: 0.5),
            .clarity: TargetBand(low: 0.5),
            .melody: TargetBand(low: 6),
            .pauses: TargetBand(high: 18),
            .soStarts: TargetBand(high: 0.2),
        ],
        focus: [.melody, .clarity, .soStarts],
        prompts: [
            "en": [
                "Tell the story of how you got into your field.",
                "What is one thing most people get wrong about your topic?",
                "Describe a project that failed and what it taught you.",
                "What are you curious about right now?",
            ],
            "de": [
                "Erzähle, wie du zu deinem Fachgebiet gekommen bist.",
                "Was verstehen die meisten an deinem Thema falsch?",
                "Beschreibe ein gescheitertes Projekt und was du daraus gelernt hast.",
                "Worauf bist du gerade neugierig?",
            ],
        ],
        promptsAreQuestions: true
    )
}

extension TrainingPlan {
    public static func drill(_ session: DrillSession) -> TrainingPlan {
        var targets: [TrainingMeasure: TargetBand] = [:]
        var focus: [TrainingMeasure] = []
        if session.category == .twister {
            targets[.clarity] = TargetBand(low: 0.55)
            focus = [.clarity]
        } else if session.category == .th {
            targets[.accent] = TargetBand(high: 0.2)
            focus = [.accent]
        }
        return TrainingPlan(kind: .drill, id: session.id, title: session.title, targets: targets, focus: focus, drill: session)
    }

    public static func voiceCheck(_ step: VoiceCheckStep, language: String) -> TrainingPlan {
        TrainingPlan(
            kind: .voiceCheck,
            id: "voice-check-\(step.rawValue)",
            title: "Voice check",
            drill: DrillCatalog.voiceCheckSession(language: language),
            voiceCheck: step
        )
    }
}
