import Foundation

/// Read-only requests. This is the only way the app builds outbound X32 packets, and no case
/// carries a value to set, so nothing here can change mixer or stagebox state.
/// Addresses follow the unofficial X32 OSC document and are unverified on hardware.
enum X32Query: Equatable, Sendable {
    static let port: UInt16 = 10023

    case info
    case status
    case headampGain(ChannelID)
    case headampPhantom(ChannelID)
    case channelName(Int)
    case channelColor(Int)
    case channelSource(Int)
    case routingIn(block: Int)
    case aes50State
    case aes50Port(AES50Port)
    /// Subscription keep-alive so the mixer pushes changes made elsewhere.
    case keepAlive
    case subscribeMeters

    static let meterBlock = 4

    /// Assumes each DL153 starts at AES50 slot 1: A = 032-047, B = 080-095.
    static func headampIndex(_ id: ChannelID) -> Int {
        (id.port == .a ? 32 : 80) + id.socket - 1
    }

    var message: OSCMessage {
        switch self {
        case .info: OSCMessage(address: "/xinfo")
        case .status: OSCMessage(address: "/status")
        case .headampGain(let id): OSCMessage(address: Self.headamp(id, "gain"))
        case .headampPhantom(let id): OSCMessage(address: Self.headamp(id, "phantom"))
        case .channelName(let n): OSCMessage(address: Self.channel(n, "name"))
        case .channelColor(let n): OSCMessage(address: Self.channel(n, "color"))
        case .channelSource(let n): OSCMessage(address: Self.channel(n, "source"))
        case .routingIn(let block): OSCMessage(address: "/config/routing/IN/\(X32Routing.blockNames[block])")
        case .aes50State: OSCMessage(address: "/-stat/aes50/state")
        case .aes50Port(let port): OSCMessage(address: "/-stat/aes50/\(port.label)")
        case .keepAlive: OSCMessage(address: "/xremote")
        case .subscribeMeters: OSCMessage(address: "/meters", arguments: [.string("/meters/\(Self.meterBlock)")])
        }
    }

    var packet: Data { OSCCodec.encode(message) }

    private static func headamp(_ id: ChannelID, _ leaf: String) -> String {
        "/headamp/" + String(format: "%03d", headampIndex(id)) + "/" + leaf
    }

    private static func channel(_ n: Int, _ leaf: String) -> String {
        "/ch/" + String(format: "%02d", n) + "/config/" + leaf
    }

    /// Everything needed to learn the current state of both boxes and the name import.
    static var fullRead: [X32Query] {
        [.info, .status, .aes50State, .aes50Port(.a), .aes50Port(.b)]
            + (0..<4).map { .routingIn(block: $0) }
            + ChannelID.all.flatMap { [.headampGain($0), .headampPhantom($0)] }
            + (1...32).flatMap { [.channelName($0), .channelColor($0), .channelSource($0)] }
    }
}

enum X32Routing {
    static let blockNames = ["1-8", "9-16", "17-24", "25-32"]

    /// Where a block of eight mixer inputs is patched from. Only AES50 A/B are relevant.
    /// Value layout (0-3 AN, 4-9 A, 10-15 B, ...) is from the unofficial document and unverified.
    static func aes50Port(forPatch value: Int) -> (port: AES50Port, firstSocket: Int)? {
        switch value {
        case 4, 5: (.a, (value - 4) * 8 + 1)
        case 10, 11: (.b, (value - 10) * 8 + 1)
        default: nil
        }
    }
}

struct X32Info: Equatable, Sendable {
    var address: String
    var name: String
    var model: String
    var firmware: String
}

struct MeterFrame: Equatable, Sendable {
    /// Linear levels as reported by the mixer.
    var values: [Float]

    /// The blob is a little-endian int32 count followed by that many little-endian float32 values.
    init?(blob: Data) {
        let bytes = Array(blob)
        guard bytes.count >= 4 else { return nil }
        let count = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        guard count >= 0, bytes.count - 4 >= count * 4 else { return nil }
        values = (0..<count).map { i in
            let o = 4 + i * 4
            let raw = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            return Float(bitPattern: raw)
        }
    }

    init(values: [Float]) { self.values = values }
}

/// Maps each meter channel (32 inputs then 16 outputs) to an index in the /meters/4 frame.
/// /meters/4 reports mixer inputs and outputs, not physical sockets, so nothing is mapped until a tap
/// has been verified with an isolated signal; unmapped channels read as unavailable.
struct MeterTapMap: Equatable, Sendable {
    var taps: [Int: Int]

    static let verified = MeterTapMap(taps: [:])

    func levels(from frame: MeterFrame) -> [Double?] {
        (0..<MeterSimulator.count).map { channel in
            guard let tap = taps[channel], frame.values.indices.contains(tap) else { return nil }
            let value = Double(frame.values[tap])
            guard value.isFinite, value >= 0 else { return nil }
            return value == 0 ? MeterSimulator.floor : max(20 * log10(value), MeterSimulator.floor)
        }
    }
}

enum X32Event: Equatable, Sendable {
    case info(X32Info)
    case status(state: String)
    case gain(ChannelID, Double)
    case phantom(ChannelID, Bool)
    case channelName(Int, String)
    case channelColor(Int, Int)
    case channelSource(Int, Int)
    case routingIn(block: Int, value: Int)
    case aes50State(Int)
    case aes50Port(AES50Port, Int)
    case meters(MeterFrame)
}

enum X32Decoder {
    /// Normalized headamp gain, (dB + 12) / 72. Candidate mapping, unverified.
    static func gain(fromNormalized value: Float) -> Double {
        GainRange.snap(Double(value) * 72 - 12)
    }

    static func event(for message: OSCMessage) -> X32Event? {
        let parts = message.address.split(separator: "/").map(String.init)
        let args = message.arguments
        let first = args.first
        switch parts.first {
        case "xinfo" where parts.count == 1:
            let strings = args.compactMap { if case .string(let s) = $0 { s } else { nil } }
            guard strings.count == 4, args.count == 4 else { return nil }
            return .info(X32Info(address: strings[0], name: strings[1], model: strings[2], firmware: strings[3]))
        case "status" where parts.count == 1:
            guard case .string(let state)? = first else { return nil }
            return .status(state: state)
        case "headamp" where parts.count == 3:
            guard let id = channel(headamp: parts[1]) else { return nil }
            if parts[2] == "gain", case .float(let f)? = first, f.isFinite { return .gain(id, gain(fromNormalized: f)) }
            if parts[2] == "phantom", case .int(let i)? = first, i == 0 || i == 1 { return .phantom(id, i == 1) }
            return nil
        case "ch" where parts.count == 4 && parts[2] == "config":
            guard parts[1].count == 2, let number = Int(parts[1]), (1...32).contains(number) else { return nil }
            switch (parts[3], first) {
            case ("name", .string(let s)?): return .channelName(number, s)
            case ("color", .int(let i)?): return .channelColor(number, Int(i))
            case ("source", .int(let i)?): return .channelSource(number, Int(i))
            default: return nil
            }
        case "config" where parts.count == 4 && parts[1] == "routing" && parts[2] == "IN":
            guard let b = X32Routing.blockNames.firstIndex(of: parts[3]), case .int(let i)? = first else { return nil }
            return .routingIn(block: b, value: Int(i))
        case "-stat" where parts.count == 3 && parts[1] == "aes50":
            guard case .int(let i)? = first else { return nil }
            switch parts[2] {
            case "state": return .aes50State(Int(i))
            case "A": return .aes50Port(.a, Int(i))
            case "B": return .aes50Port(.b, Int(i))
            default: return nil
            }
        case "meters" where parts.count == 2 && parts[1] == String(X32Query.meterBlock):
            guard case .blob(let data)? = first, let frame = MeterFrame(blob: data) else { return nil }
            return .meters(frame)
        default:
            return nil
        }
    }

    /// Decodes a datagram into events. Malformed or unrecognised content is dropped.
    static func events(from datagram: Data) -> [X32Event] {
        guard let messages = try? OSCCodec.decode(datagram) else { return [] }
        return messages.compactMap(event(for:))
    }

    private static func channel(headamp index: String) -> ChannelID? {
        guard index.count == 3, let n = Int(index) else { return nil }
        switch n {
        case 32...47: return ChannelID(port: .a, socket: n - 31)
        case 80...95: return ChannelID(port: .b, socket: n - 79)
        default: return nil
        }
    }
}

/// X32 channel color enum (0 = off, 1-7 plain, 8-15 inverted) mapped to the app palette.
enum X32Color {
    static func color(_ value: Int) -> ChannelColor? {
        switch value & 7 {
        case 1: .red
        case 2: .green
        case 3: .yellow
        case 4: .blue
        case 5: .magenta
        case 6: .cyan
        case 7: .white
        default: nil
        }
    }
}
