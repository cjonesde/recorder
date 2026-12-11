import Foundation

struct Biquad {
    private let b0: Float
    private let b1: Float
    private let b2: Float
    private let a1: Float
    private let a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    init(highPassAt cutoff: Double, rate: Double, q: Double) {
        let omega = 2 * Double.pi * cutoff / rate
        let alpha = sin(omega) / (2 * q)
        let cosine = cos(omega)
        let a0 = 1 + alpha
        b0 = Float((1 + cosine) / 2 / a0)
        b1 = Float(-(1 + cosine) / a0)
        b2 = Float((1 + cosine) / 2 / a0)
        a1 = Float(-2 * cosine / a0)
        a2 = Float((1 - alpha) / a0)
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

struct HighBand {
    static let cutoff = 3_500.0

    private var first: Biquad
    private var second: Biquad

    init(rate: Double) {
        first = Biquad(highPassAt: Self.cutoff, rate: rate, q: 0.5412)
        second = Biquad(highPassAt: Self.cutoff, rate: rate, q: 1.3066)
    }

    mutating func process(_ samples: [Float], into out: inout [Float]) {
        out.removeAll(keepingCapacity: true)
        out.reserveCapacity(samples.count)
        for sample in samples { out.append(second.process(first.process(sample))) }
    }
}
