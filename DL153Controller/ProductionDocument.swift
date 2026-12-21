import Foundation

/// Versioned production file: names, colors, input links, recall safes and saved
/// snapshots for both boxes. Live readings (gain, phantom, meters), pending writes
/// and connection preferences are deliberately not part of it.
struct ProductionDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    struct Entry: Codable, Equatable, Sendable {
        var socket: Int
        var name: String
        var color: ChannelColor
    }

    struct Box: Codable, Equatable, Sendable {
        var port: AES50Port
        var inputs: [Entry]
        var outputs: [Entry]
    }

    struct Link: Codable, Equatable, Sendable {
        var port: AES50Port
        var first: Int
        var second: Int
    }

    /// Only inputs with at least one safe are listed.
    struct Safe: Codable, Equatable, Sendable {
        var port: AES50Port
        var socket: Int
        var gain: Bool
        var phantom: Bool
    }

    var schemaVersion = ProductionDocument.currentSchemaVersion
    var boxes: [Box]
    var links: [Link]
    var safes: [Safe] = []
    var snapshots: [PreampSnapshot] = []

    static var blank: ProductionDocument {
        ProductionDocument(boxes: AES50Port.allCases.map { port in
            Box(port: port,
                inputs: (1...ChannelID.socketsPerBox).map { Entry(socket: $0, name: "Input \($0)", color: .blue) },
                outputs: (1...OutputID.socketsPerBox).map { Entry(socket: $0, name: "Output \($0)", color: .green) })
        }, links: [])
    }
}

extension ProductionDocument {
    private enum CodingKeys: String, CodingKey { case schemaVersion, boxes, links, safes, snapshots }

    /// Files written before safes and snapshots existed still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        boxes = try c.decode([Box].self, forKey: .boxes)
        links = try c.decode([Link].self, forKey: .links)
        safes = try c.decodeIfPresent([Safe].self, forKey: .safes) ?? []
        snapshots = try c.decodeIfPresent([PreampSnapshot].self, forKey: .snapshots) ?? []
    }
}

enum ProductionFileError: LocalizedError, Equatable {
    case malformed(String)
    case unsupportedSchemaVersion(Int)
    case missingBox(AES50Port)
    case duplicateBox(AES50Port)
    case wrongEntryCount(port: AES50Port, kind: String, expected: Int, found: Int)
    case socketOutOfRange(port: AES50Port, kind: String, socket: Int)
    case duplicateSocket(port: AES50Port, kind: String, socket: Int)
    case invalidLink(port: AES50Port, first: Int, second: Int)
    case duplicateLink(port: AES50Port, socket: Int)
    case duplicateSafe(port: AES50Port, socket: Int)
    case invalidSnapshot(port: AES50Port, detail: String)
    case noFileSelected

    var errorDescription: String? {
        switch self {
        case .malformed(let detail): "The file is not a valid DL153 production file. \(detail)"
        case .unsupportedSchemaVersion(let v): "Unsupported schema version \(v). Expected \(ProductionDocument.currentSchemaVersion)."
        case .missingBox(let p): "DL153 \(p.label) is missing."
        case .duplicateBox(let p): "DL153 \(p.label) appears more than once."
        case let .wrongEntryCount(p, kind, expected, found): "DL153 \(p.label) has \(found) \(kind)s, expected \(expected)."
        case let .socketOutOfRange(p, kind, s): "DL153 \(p.label) has \(kind) socket \(s) out of range."
        case let .duplicateSocket(p, kind, s): "DL153 \(p.label) lists \(kind) \(s) more than once."
        case let .invalidLink(p, a, b): "DL153 \(p.label) link \(a)–\(b) is not a pair of adjacent inputs."
        case let .duplicateLink(p, s): "DL153 \(p.label) input \(s) belongs to more than one link."
        case let .duplicateSafe(p, s): "DL153 \(p.label) input \(s) has more than one safe entry."
        case let .invalidSnapshot(p, detail): "The DL153 \(p.label) snapshot is invalid. \(detail)"
        case .noFileSelected: "No file is selected."
        }
    }
}

extension ProductionDocument {
    /// Checks everything that must hold before a document may replace live state.
    func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ProductionFileError.unsupportedSchemaVersion(schemaVersion)
        }
        var seen = Set<AES50Port>()
        for box in boxes {
            guard seen.insert(box.port).inserted else { throw ProductionFileError.duplicateBox(box.port) }
            try Self.check(box.inputs, kind: "input", expected: ChannelID.socketsPerBox, port: box.port)
            try Self.check(box.outputs, kind: "output", expected: OutputID.socketsPerBox, port: box.port)
        }
        for port in AES50Port.allCases where !seen.contains(port) {
            throw ProductionFileError.missingBox(port)
        }
        var linked = Set<ChannelID>()
        for link in links {
            let range = 1...ChannelID.socketsPerBox
            guard range.contains(link.first), range.contains(link.second), link.second == link.first + 1 else {
                throw ProductionFileError.invalidLink(port: link.port, first: link.first, second: link.second)
            }
            for socket in [link.first, link.second]
            where !linked.insert(ChannelID(port: link.port, socket: socket)).inserted {
                throw ProductionFileError.duplicateLink(port: link.port, socket: socket)
            }
        }
        try validateSafesAndSnapshots()
    }

    private func validateSafesAndSnapshots() throws {
        var safeKeys = Set<ChannelID>()
        for safe in safes {
            guard (1...ChannelID.socketsPerBox).contains(safe.socket) else {
                throw ProductionFileError.socketOutOfRange(port: safe.port, kind: "safe", socket: safe.socket)
            }
            guard safeKeys.insert(ChannelID(port: safe.port, socket: safe.socket)).inserted else {
                throw ProductionFileError.duplicateSafe(port: safe.port, socket: safe.socket)
            }
        }
        var ports = Set<AES50Port>()
        for snapshot in snapshots {
            let port = snapshot.port
            guard ports.insert(port).inserted else {
                throw ProductionFileError.invalidSnapshot(port: port, detail: "There is more than one for this box.")
            }
            guard snapshot.entries.count == ChannelID.socketsPerBox else {
                throw ProductionFileError.invalidSnapshot(
                    port: port, detail: "It has \(snapshot.entries.count) channels, expected \(ChannelID.socketsPerBox).")
            }
            var sockets = Set<Int>()
            for entry in snapshot.entries {
                guard (1...ChannelID.socketsPerBox).contains(entry.socket), sockets.insert(entry.socket).inserted else {
                    throw ProductionFileError.invalidSnapshot(port: port, detail: "Input \(entry.socket) is out of range or repeated.")
                }
                guard entry.gain.isFinite, (GainRange.minimum...GainRange.maximum).contains(entry.gain) else {
                    throw ProductionFileError.invalidSnapshot(port: port, detail: "Input \(entry.socket) has a gain outside the allowed range.")
                }
            }
        }
    }

    private static func check(_ entries: [Entry], kind: String, expected: Int, port: AES50Port) throws {
        var sockets = Set<Int>()
        for entry in entries {
            guard (1...expected).contains(entry.socket) else {
                throw ProductionFileError.socketOutOfRange(port: port, kind: kind, socket: entry.socket)
            }
            guard sockets.insert(entry.socket).inserted else {
                throw ProductionFileError.duplicateSocket(port: port, kind: kind, socket: entry.socket)
            }
        }
        guard entries.count == expected else {
            throw ProductionFileError.wrongEntryCount(port: port, kind: kind, expected: expected, found: entries.count)
        }
    }
}

enum ProductionFile {
    private struct Header: Decodable { var schemaVersion: Int }

    static func encode(_ document: ProductionDocument) throws -> Data {
        try document.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    static func decode(_ data: Data) throws -> ProductionDocument {
        do {
            let header = try JSONDecoder().decode(Header.self, from: data)
            guard header.schemaVersion == ProductionDocument.currentSchemaVersion else {
                throw ProductionFileError.unsupportedSchemaVersion(header.schemaVersion)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let document = try decoder.decode(ProductionDocument.self, from: data)
            try document.validate()
            return document
        } catch let error as ProductionFileError {
            throw error
        } catch {
            throw ProductionFileError.malformed(String(describing: error))
        }
    }
}
