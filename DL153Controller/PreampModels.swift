import Foundation

enum AES50Port: Int, CaseIterable, Sendable, Hashable, Comparable {
    case a = 0
    case b = 1

    var label: String { self == .a ? "A" : "B" }
    static func < (lhs: AES50Port, rhs: AES50Port) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension AES50Port: Codable {
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "A": self = .a
        case "B": self = .b
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Unknown AES50 port \(value)"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(label)
    }
}

/// Physical input, keyed by AES50 port and one-based socket, never by display name.
struct ChannelID: Hashable, Comparable, Sendable {
    static let socketsPerBox = 16
    let port: AES50Port
    let socket: Int

    init(port: AES50Port, socket: Int) {
        precondition((1...Self.socketsPerBox).contains(socket), "socket out of range")
        self.port = port
        self.socket = socket
    }

    var index: Int { port.rawValue * Self.socketsPerBox + socket - 1 }
    static func < (lhs: ChannelID, rhs: ChannelID) -> Bool { lhs.index < rhs.index }
    static let all: [ChannelID] = AES50Port.allCases.flatMap { port in
        (1...socketsPerBox).map { ChannelID(port: port, socket: $0) }
    }
}

enum ChannelColor: String, CaseIterable, Codable, Sendable {
    case blue, cyan, purple, green, yellow, orange, magenta, red, white
}

/// Physical output, keyed by AES50 port and one-based socket.
struct OutputID: Hashable, Comparable, Sendable {
    static let socketsPerBox = 8
    let port: AES50Port
    let socket: Int

    init(port: AES50Port, socket: Int) {
        precondition((1...Self.socketsPerBox).contains(socket), "socket out of range")
        self.port = port
        self.socket = socket
    }

    var index: Int { port.rawValue * Self.socketsPerBox + socket - 1 }
    static func < (lhs: OutputID, rhs: OutputID) -> Bool { lhs.index < rhs.index }
    static let all: [OutputID] = AES50Port.allCases.flatMap { port in
        (1...socketsPerBox).map { OutputID(port: port, socket: $0) }
    }
}

struct OutputChannel: Identifiable, Sendable, Equatable {
    let id: OutputID
    var name: String
    var color: ChannelColor
}

struct PreampChannel: Identifiable, Sendable, Equatable {
    let id: ChannelID
    var name: String
    var color: ChannelColor
    var gain: Double
    var phantom: Bool
    var isLocked = false
    /// Safes exclude a field from snapshot recall. They never block manual edits.
    var gainSafe = false
    var phantomSafe = false
}

/// Two adjacent inputs on the same box. Membership only; the offset is implied by current gains.
struct LinkedPair: Hashable, Sendable {
    let first: ChannelID
    let second: ChannelID

    init?(_ first: ChannelID, _ second: ChannelID) {
        guard first.port == second.port, second.socket == first.socket + 1 else { return nil }
        self.first = first
        self.second = second
    }

    func contains(_ id: ChannelID) -> Bool { id == first || id == second }
    func partner(of id: ChannelID) -> ChannelID? {
        id == first ? second : (id == second ? first : nil)
    }
}

enum GainRange {
    static let minimum = -12.0
    static let maximum = 60.0
    static let step = 0.5

    static func clamp(_ value: Double) -> Double { min(max(value, minimum), maximum) }
    static func snap(_ value: Double) -> Double { clamp((value / step).rounded() * step) }
}

enum LinkedGainMath {
    /// Largest delta toward `requested` that keeps BOTH channels inside the gain range.
    static func allowedDelta(requested: Double, gains: (Double, Double)) -> Double {
        let upper = min(GainRange.maximum - gains.0, GainRange.maximum - gains.1)
        let lower = max(GainRange.minimum - gains.0, GainRange.minimum - gains.1)
        return min(max(requested, lower), upper)
    }
}

enum BankSelection: String, CaseIterable, Sendable {
    case a = "DL153 A", b = "DL153 B", both = "Both"

    var ports: [AES50Port] {
        switch self {
        case .a: [.a]
        case .b: [.b]
        case .both: [.a, .b]
        }
    }
}

enum MeterZone: Sendable {
    case green, yellow, orange, red

    init(dBFS: Double) {
        switch dBFS {
        case ..<(-18): self = .green
        case ..<(-6): self = .yellow
        case ..<(-1): self = .orange
        default: self = .red
        }
    }
}
