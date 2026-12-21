import Foundation
import Observation

/// Deterministic simulated meters: fast attack, smooth decay, latched peak until reset.
@MainActor @Observable final class MeterSimulator {
    static let floor = -90.0
    static let decayPerSecond = 24.0

    private(set) var levels = Array(repeating: floor, count: 32)
    private(set) var peaks = Array(repeating: floor, count: 32)
    private(set) var clipped = Array(repeating: false, count: 32)
    private var time = 0.0

    /// Fixed input level (dBFS at 0 dB gain) and movement phase per channel.
    private static func source(_ index: Int) -> (base: Double, phase: Double) {
        (-58 + Double((index * 7) % 11), Double(index) * 0.9)
    }

    func advance(by dt: Double, gains: [Double]) {
        time += dt
        for i in levels.indices {
            let s = Self.source(i)
            let wobble = 5 * sin(time * 2.1 + s.phase) + 3 * sin(time * 5.3 + s.phase * 1.7)
            let target = min(s.base + gains[i] + wobble, 6)
            let next = target > levels[i] ? target : max(target, levels[i] - Self.decayPerSecond * dt)
            levels[i] = max(next, Self.floor)
            if target >= 0 { clipped[i] = true }
            peaks[i] = max(peaks[i], min(levels[i], 0))
        }
    }

    func resetPeaks() {
        peaks = levels.map { min($0, 0) }
        clipped = Array(repeating: false, count: 32)
    }
}
