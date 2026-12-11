import Foundation

public struct CoachBaseline: Codable, Equatable, Sendable {
    public static let keep = 10
    public static let minimumSessions = 3
    public static let minimumOwnSeconds = 120.0

    public var rates: [String: [Double]] = [:]
    public var levels: [String: [Double]] = [:]
    public var contrasts: [String: [Double]] = [:]
    public var crisps: [String: [Double]] = [:]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case rates, levels, contrasts, crisps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rates = try container.decodeIfPresent([String: [Double]].self, forKey: .rates) ?? [:]
        levels = try container.decodeIfPresent([String: [Double]].self, forKey: .levels) ?? [:]
        contrasts = try container.decodeIfPresent([String: [Double]].self, forKey: .contrasts) ?? [:]
        crisps = try container.decodeIfPresent([String: [Double]].self, forKey: .crisps) ?? [:]
    }

    public func rate(language: String) -> Double? {
        Self.value(rates[language])
    }

    public func level(mic: String) -> Double? {
        Self.value(levels[mic])
    }

    public func clarity(mic: String) -> ClarityLevels? {
        guard let contrast = Self.value(contrasts[mic]), let crisp = Self.value(crisps[mic]) else { return nil }
        return ClarityLevels(contrastDB: contrast, crispDB: crisp)
    }

    public mutating func record(_ summary: CoachSessionSummary, mic: String) {
        guard summary.ownSpeechSeconds >= Self.minimumOwnSeconds else { return }
        if let rate = summary.articulationRate { rates[summary.language] = Self.appending(rate, to: rates[summary.language]) }
        if let level = summary.levelDB { levels[mic] = Self.appending(level, to: levels[mic]) }
        if let clarity = summary.clarity {
            contrasts[mic] = Self.appending(clarity.contrastDB, to: contrasts[mic])
            crisps[mic] = Self.appending(clarity.crispDB, to: crisps[mic])
        }
    }

    private static func value(_ history: [Double]?) -> Double? {
        guard let history, history.count >= minimumSessions else { return nil }
        return median(history)
    }

    private static func appending(_ value: Double, to history: [Double]?) -> [Double] {
        Array(((history ?? []) + [value]).suffix(keep))
    }
}
