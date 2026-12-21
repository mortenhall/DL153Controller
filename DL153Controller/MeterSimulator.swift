import Foundation
import Observation

enum PeakHold: String, CaseIterable, Sendable {
    case one = "1 s", three = "3 s", five = "5 s", infinite = "∞"

    /// nil holds until reset.
    var seconds: Double? {
        switch self {
        case .one: 1
        case .three: 3
        case .five: 5
        case .infinite: nil
        }
    }
}

/// Deterministic simulated meters for 32 inputs followed by 16 outputs:
/// fast attack, smooth decay, timed peak hold and latched clip until reset.
@MainActor @Observable final class MeterSimulator {
    nonisolated static let floor = -90.0
    static let decayPerSecond = 24.0
    nonisolated static let inputCount = 32
    nonisolated static let outputCount = 16
    nonisolated static let count = inputCount + outputCount

    static func index(of output: OutputID) -> Int { inputCount + output.index }

    private(set) var levels = Array(repeating: floor, count: count)
    private(set) var peaks = Array(repeating: floor, count: count)
    private(set) var clipped = Array(repeating: false, count: count)
    /// false means there is no reading (not connected, stale), which is not the same as silence.
    private(set) var known = Array(repeating: true, count: count)
    var peakHold: PeakHold = .three
    private var peakAge = Array(repeating: 0.0, count: count)
    private var time = 0.0

    /// Fixed input level (dBFS at 0 dB gain) and movement phase per channel.
    private static func source(_ index: Int) -> (base: Double, phase: Double) {
        let phase = Double(index) * 0.9
        guard index >= inputCount else { return (-58 + Double((index * 7) % 11), phase) }
        let output = index - inputCount
        // Outputs sit after the mixer, so no input gain applies; the last two are silent.
        return (output >= count - inputCount - 2 ? -200 : -12 - Double((output * 5) % 11), phase)
    }

    func advance(by dt: Double, gains: [Double]) {
        time += dt
        for i in levels.indices where known[i] {
            let s = Self.source(i)
            let gain = i < Self.inputCount ? gains[i] : 0
            let wobble = 5 * sin(time * 2.1 + s.phase) + 3 * sin(time * 5.3 + s.phase * 1.7)
            let target = min(s.base + gain + wobble, 6)
            let next = target > levels[i] ? target : max(target, levels[i] - Self.decayPerSecond * dt)
            levels[i] = max(next, Self.floor)
            if target >= 0 { clipped[i] = true }
            updatePeak(i, dt: dt)
        }
    }

    /// Feeds externally measured levels (nil = no reading) through the same ballistics as the simulator.
    func ingest(levels readings: [Double?], dt: Double) {
        for i in levels.indices {
            guard i < readings.count, let level = readings[i] else {
                if known[i] { setKnown(false, at: i) }
                continue
            }
            known[i] = true
            let target = min(level, 6)
            let next = target > levels[i] ? target : max(target, levels[i] - Self.decayPerSecond * dt)
            levels[i] = max(next, Self.floor)
            if target >= 0 { clipped[i] = true }
            updatePeak(i, dt: dt)
        }
    }

    /// Returns to the simulator after live metering: all channels have readings again.
    func restoreSimulated() {
        for i in known.indices { known[i] = true }
        resetPeaks()
    }

    private func updatePeak(_ i: Int, dt: Double) {
        let current = min(levels[i], 0)
        if current >= peaks[i] {
            peaks[i] = current
            peakAge[i] = 0
            return
        }
        peakAge[i] += dt
        if let hold = peakHold.seconds, peakAge[i] >= hold {
            peaks[i] = current
            peakAge[i] = 0
        }
    }

    /// Marks a channel as having no reading. Its level and peak return to the floor.
    func setKnown(_ isKnown: Bool, at index: Int) {
        known[index] = isKnown
        if !isKnown { resetPeak(at: index, level: Self.floor); levels[index] = Self.floor }
    }

    func resetPeak(at index: Int) { resetPeak(at: index, level: levels[index]) }

    private func resetPeak(at index: Int, level: Double) {
        peaks[index] = min(level, 0)
        peakAge[index] = 0
        clipped[index] = false
    }

    func resetPeaks() {
        for i in levels.indices { resetPeak(at: i) }
    }
}
