import Foundation

enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
}

/// Confirmed values read back from the device. Kept apart from the production document and from
/// anything the user requested. A value of nil means unknown, never zero or off.
struct DeviceReadings: Equatable, Sendable {
    /// No datagram at all for this long means the link is stale.
    static let staleAfter: TimeInterval = 6
    /// Meter frames are expected continuously, so they go stale much sooner.
    static let meterStaleAfter: TimeInterval = 1

    private(set) var connection = ConnectionState.disconnected
    private(set) var info: X32Info?
    private(set) var status: String?
    private(set) var gains: [Double?] = Array(repeating: nil, count: ChannelID.all.count)
    private(set) var phantoms: [Bool?] = Array(repeating: nil, count: ChannelID.all.count)
    private(set) var names: [Int: String] = [:]
    private(set) var colors: [Int: Int] = [:]
    private(set) var sources: [Int: Int] = [:]
    private(set) var routingIn: [Int: Int] = [:]
    private(set) var aes50State: Int?
    private(set) var aes50Ports: [AES50Port: Int] = [:]
    private(set) var meterFrame: MeterFrame?
    private(set) var lastPacket: Date?
    private(set) var lastMeterFrame: Date?

    mutating func beginConnecting() {
        self = DeviceReadings()
        connection = .connecting
    }

    /// Everything read earlier becomes unknown. Nothing is kept as if it were current.
    mutating func markDisconnected() {
        self = DeviceReadings()
    }

    mutating func apply(_ event: X32Event, at date: Date) {
        guard connection != .disconnected else { return }
        connection = .connected
        lastPacket = date
        switch event {
        case .info(let value): info = value
        case .status(let state): status = state
        case .gain(let id, let value): gains[id.index] = value
        case .phantom(let id, let value): phantoms[id.index] = value
        case .channelName(let n, let value): names[n] = value
        case .channelColor(let n, let value): colors[n] = value
        case .channelSource(let n, let value): sources[n] = value
        case .routingIn(let block, let value): routingIn[block] = value
        case .aes50State(let value): aes50State = value
        case .aes50Port(let port, let value): aes50Ports[port] = value
        case .meters(let frame):
            meterFrame = frame
            lastMeterFrame = date
        }
    }

    func isStale(at date: Date) -> Bool {
        guard connection == .connected, let lastPacket else { return false }
        return date.timeIntervalSince(lastPacket) > Self.staleAfter
    }

    func metersAreFresh(at date: Date) -> Bool {
        guard connection == .connected, !isStale(at: date), let lastMeterFrame else { return false }
        return date.timeIntervalSince(lastMeterFrame) <= Self.meterStaleAfter
    }

    /// Confirmed gain, or nil when unknown or stale.
    func confirmedGain(_ id: ChannelID, at date: Date) -> Double? {
        isStale(at: date) ? nil : gains[id.index]
    }

    func confirmedPhantom(_ id: ChannelID, at date: Date) -> Bool? {
        isStale(at: date) ? nil : phantoms[id.index]
    }
}

/// Preview of names and colors read from the mixer, mapped onto DL153 sockets through the
/// active input patch. Nothing is applied until the user confirms.
struct NameImportPreview: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case ready
        case skippedBlank
        case skippedNotOnStagebox
        case ambiguous(String)
    }

    struct Row: Equatable, Sendable, Identifiable {
        var id: Int { mixerChannel }
        let mixerChannel: Int
        let target: ChannelID?
        let name: String
        let color: ChannelColor?
        var status: Status
    }

    private(set) var rows: [Row]

    var importable: [Row] { rows.filter { $0.status == .ready } }
    var ambiguousCount: Int { rows.filter { if case .ambiguous = $0.status { true } else { false } }.count }

    init(readings: DeviceReadings) {
        var rows: [Row] = []
        for n in 1...32 {
            let name = (readings.names[n] ?? "").trimmingCharacters(in: .whitespaces)
            let color = readings.colors[n].flatMap(X32Color.color)
            func row(_ target: ChannelID?, _ status: Status) -> Row {
                Row(mixerChannel: n, target: target, name: name, color: color, status: status)
            }
            guard let source = readings.sources[n] else {
                rows.append(row(nil, .ambiguous("Source not read")))
                continue
            }
            guard (1...32).contains(source) else {
                rows.append(row(nil, .skippedNotOnStagebox))
                continue
            }
            let block = (source - 1) / 8
            guard let patch = readings.routingIn[block] else {
                rows.append(row(nil, .ambiguous("Input patch not read")))
                continue
            }
            guard let (port, first) = X32Routing.aes50Port(forPatch: patch) else {
                rows.append(row(nil, .skippedNotOnStagebox))
                continue
            }
            let socket = first + (source - 1) % 8
            guard (1...ChannelID.socketsPerBox).contains(socket) else {
                rows.append(row(nil, .skippedNotOnStagebox))
                continue
            }
            let target = ChannelID(port: port, socket: socket)
            rows.append(row(target, name.isEmpty && color == nil ? .skippedBlank : .ready))
        }
        // Two mixer channels fed from one socket cannot both be applied.
        let counts = Dictionary(grouping: rows.compactMap(\.target), by: { $0 }).mapValues(\.count)
        self.rows = rows.map { row in
            guard let target = row.target, counts[target, default: 0] > 1, row.status != .skippedBlank else { return row }
            var copy = row
            copy.status = .ambiguous("Socket used by several mixer channels")
            return copy
        }
    }
}
