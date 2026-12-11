import Foundation
import Observation
import VoiceCoach

struct TrainingTake: Equatable {
    let plan: TrainingPlan
    let language: String

    var folderTitle: String { "Training \(plan.title)" }
}

@MainActor
@Observable
final class TrainingStore {
    static let shared = TrainingStore()

    static let profilesName = "training-profiles.json"
    static let historyName = "training-history.json"
    static let deckName = "training-deck.json"

    @ObservationIgnored let directory: URL
    private(set) var profiles: [String: TrainingProfile] = [:]
    private(set) var history = TrainingHistory()
    private(set) var deck = PersonalDeck()

    init(directory: URL? = nil) {
        let directory = directory ?? CoachStore.defaultDirectory()
        self.directory = directory
        profiles = Self.load([String: TrainingProfile].self, from: directory.appendingPathComponent(Self.profilesName)) ?? [:]
        history = Self.load(TrainingHistory.self, from: directory.appendingPathComponent(Self.historyName)) ?? TrainingHistory()
        deck = Self.load(PersonalDeck.self, from: directory.appendingPathComponent(Self.deckName)) ?? PersonalDeck()
    }

    func profile(mic: String) -> TrainingProfile? { profiles[mic] }

    func finish(_ result: TrainingResult, mic: String, date: Date = Date()) {
        if result.plan.kind == .voiceCheck {
            var profile = profiles[mic] ?? TrainingProfile()
            guard profile.apply(result) else { return }
            profiles[mic] = profile
            save(profiles, as: Self.profilesName)
            return
        }
        history.add(TrainingRecord(result, date: date))
        save(history, as: Self.historyName)
        guard result.plan.kind == .drill, let outcome = result.drill else { return }
        deck.record(outcome)
        save(deck, as: Self.deckName)
    }

    func forgetProfile(mic: String) {
        profiles[mic] = nil
        save(profiles, as: Self.profilesName)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<Value: Encodable>(_ value: Value, as name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
