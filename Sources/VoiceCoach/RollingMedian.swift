import Foundation

func median(_ values: [Double]) -> Double? { sortedMedian(values) }

func sortedMedian(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
}

func percentile(_ values: [Double], _ fraction: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let position = min(max(fraction, 0), 1) * Double(sorted.count - 1)
    let lower = Int(position.rounded(.down))
    let upper = min(sorted.count - 1, lower + 1)
    return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
}

func unit(_ value: Double) -> Double { min(1, max(0, value)) }

struct LevelHistogram {
    private var bins = [Int](repeating: 0, count: 241)
    private(set) var count = 0

    mutating func add(_ db: Double) {
        let bin = Int(((db + 120) * 2).rounded())
        bins[max(0, min(bins.count - 1, bin))] += 1
        count += 1
    }

    func percentile(_ fraction: Double) -> Double? {
        guard count > 0 else { return nil }
        let target = fraction * Double(count)
        var seen = 0
        for (bin, hits) in bins.enumerated() {
            seen += hits
            if Double(seen) >= target, hits > 0 { return Double(bin) / 2 - 120 }
        }
        return nil
    }
}

struct RollingWindow {
    let capacity: Int
    private var storage: [Double] = []
    private var head = 0

    init(capacity: Int) {
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    mutating func append(_ value: Double) {
        if storage.count < capacity {
            storage.append(value)
        } else {
            storage[head] = value
            head = (head + 1) % capacity
        }
    }

    mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
    }

    var count: Int { storage.count }

    var values: [Double] { Array(storage[head...] + storage[..<head]) }

    var median: Double? { sortedMedian(storage) }

    var mean: Double? { storage.isEmpty ? nil : storage.reduce(0, +) / Double(storage.count) }
}
