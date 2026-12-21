import Foundation

/// Versioned production file: names, colors and input links for both boxes.
/// Live readings (gain, phantom, meters), pending writes and connection
/// preferences are deliberately not part of it.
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

    var schemaVersion = ProductionDocument.currentSchemaVersion
    var boxes: [Box]
    var links: [Link]

    static var blank: ProductionDocument {
        ProductionDocument(boxes: AES50Port.allCases.map { port in
            Box(port: port,
                inputs: (1...ChannelID.socketsPerBox).map { Entry(socket: $0, name: "Input \($0)", color: .blue) },
                outputs: (1...OutputID.socketsPerBox).map { Entry(socket: $0, name: "Output \($0)", color: .green) })
        }, links: [])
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
        return try encoder.encode(document)
    }

    static func decode(_ data: Data) throws -> ProductionDocument {
        do {
            let header = try JSONDecoder().decode(Header.self, from: data)
            guard header.schemaVersion == ProductionDocument.currentSchemaVersion else {
                throw ProductionFileError.unsupportedSchemaVersion(header.schemaVersion)
            }
            let document = try JSONDecoder().decode(ProductionDocument.self, from: data)
            try document.validate()
            return document
        } catch let error as ProductionFileError {
            throw error
        } catch {
            throw ProductionFileError.malformed(String(describing: error))
        }
    }
}
