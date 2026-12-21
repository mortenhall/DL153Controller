import Foundation

/// Gain and 48 V of one box as they were when captured.
struct PreampSnapshot: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var socket: Int
        var gain: Double
        var phantom: Bool
    }

    var port: AES50Port
    var capturedAt: Date
    var entries: [Entry]

    func entry(for id: ChannelID) -> Entry? { entries.first { $0.socket == id.socket } }
}

struct RecallSelection: Equatable, Sendable {
    var channels: Set<ChannelID>
    var includeGain = true
    /// Phantom is off by default: it must be chosen deliberately.
    var includePhantom = false
}

enum RecallField: String, Sendable { case gain = "Gain", phantom = "48 V" }

enum RecallResult: Equatable, Sendable {
    case applied
    case unchanged
    case skippedSafe
    case skippedLocked
}

struct RecallOutcome: Equatable, Sendable {
    let id: ChannelID
    let field: RecallField
    let result: RecallResult
}

struct RecallReport: Equatable, Sendable {
    var outcomes: [RecallOutcome]

    func count(_ result: RecallResult) -> Int { outcomes.filter { $0.result == result }.count }
    var appliedCount: Int { count(.applied) }
    var skippedCount: Int { count(.skippedSafe) + count(.skippedLocked) }
    var isPartial: Bool { skippedCount > 0 }
}

/// Per-channel comparison of the saved snapshot with current values.
struct SnapshotDifference: Identifiable, Equatable, Sendable {
    let id: ChannelID
    let savedGain: Double
    let currentGain: Double
    let savedPhantom: Bool
    let currentPhantom: Bool

    var gainDiffers: Bool { savedGain != currentGain }
    var phantomDiffers: Bool { savedPhantom != currentPhantom }
    var differs: Bool { gainDiffers || phantomDiffers }
}
