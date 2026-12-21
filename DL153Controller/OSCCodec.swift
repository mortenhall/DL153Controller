import Foundation

enum OSCValue: Equatable, Sendable {
    case int(Int32)
    case float(Float)
    case string(String)
    case blob(Data)

    var tag: Character {
        switch self {
        case .int: "i"
        case .float: "f"
        case .string: "s"
        case .blob: "b"
        }
    }
}

struct OSCMessage: Equatable, Sendable {
    var address: String
    var arguments: [OSCValue] = []
}

enum OSCError: Error, Equatable {
    case truncated
    case malformedAddress
    case malformedTypeTags
    case unsupportedTag(Character)
    case badString
    case badBundle
}

/// Pure OSC 1.0 encoder and decoder. Decoding is bounds-checked and never traps on
/// malformed input, so it can run off the main actor on untrusted UDP data.
enum OSCCodec {
    static let maxBundleDepth = 4

    static func encode(_ message: OSCMessage) -> Data {
        var data = Data()
        appendString(message.address, to: &data)
        appendString("," + String(message.arguments.map(\.tag)), to: &data)
        for argument in message.arguments {
            switch argument {
            case .int(let value): append(UInt32(bitPattern: value), to: &data)
            case .float(let value): append(value.bitPattern, to: &data)
            case .string(let value): appendString(value, to: &data)
            case .blob(let value):
                append(UInt32(value.count), to: &data)
                data.append(value)
                data.append(Data(repeating: 0, count: padding(value.count)))
            }
        }
        return data
    }

    /// Decodes a message or a bundle (flattened, in order).
    static func decode(_ data: Data) throws -> [OSCMessage] {
        try decode(Array(data), depth: 0)
    }

    private static func decode(_ bytes: [UInt8], depth: Int) throws -> [OSCMessage] {
        guard !bytes.isEmpty else { throw OSCError.truncated }
        if bytes.starts(with: Array("#bundle".utf8)) {
            guard depth < maxBundleDepth else { throw OSCError.badBundle }
            return try decodeBundle(bytes, depth: depth)
        }
        return [try decodeMessage(bytes)]
    }

    private static func decodeBundle(_ bytes: [UInt8], depth: Int) throws -> [OSCMessage] {
        var offset = 0
        _ = try readString(bytes, &offset)
        guard bytes.count >= offset + 8 else { throw OSCError.truncated }
        offset += 8
        var messages: [OSCMessage] = []
        while offset < bytes.count {
            let size = Int(try readUInt32(bytes, &offset))
            guard size > 0, size % 4 == 0, bytes.count - offset >= size else { throw OSCError.badBundle }
            messages += try decode(Array(bytes[offset..<offset + size]), depth: depth + 1)
            offset += size
        }
        return messages
    }

    private static func decodeMessage(_ bytes: [UInt8]) throws -> OSCMessage {
        var offset = 0
        let address = try readString(bytes, &offset)
        guard address.hasPrefix("/") else { throw OSCError.malformedAddress }
        var arguments: [OSCValue] = []
        // Messages without a type tag string are tolerated as having no arguments.
        guard offset < bytes.count else { return OSCMessage(address: address) }
        let tags = try readString(bytes, &offset)
        guard tags.hasPrefix(",") else { throw OSCError.malformedTypeTags }
        for tag in tags.dropFirst() {
            switch tag {
            case "i": arguments.append(.int(Int32(bitPattern: try readUInt32(bytes, &offset))))
            case "f": arguments.append(.float(Float(bitPattern: try readUInt32(bytes, &offset))))
            case "s": arguments.append(.string(try readString(bytes, &offset)))
            case "b":
                let count = Int(try readUInt32(bytes, &offset))
                guard count <= bytes.count - offset else { throw OSCError.truncated }
                arguments.append(.blob(Data(bytes[offset..<offset + count])))
                offset += count
                let pad = padding(count)
                guard bytes.count - offset >= pad else { throw OSCError.truncated }
                offset += pad
            default: throw OSCError.unsupportedTag(tag)
            }
        }
        return OSCMessage(address: address, arguments: arguments)
    }

    // MARK: Primitives

    private static func padding(_ count: Int) -> Int { (4 - count % 4) % 4 }

    private static func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    private static func appendString(_ string: String, to data: inout Data) {
        let utf8 = Array(string.utf8)
        data.append(contentsOf: utf8)
        data.append(Data(repeating: 0, count: 4 - utf8.count % 4))
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: inout Int) throws -> UInt32 {
        guard bytes.count - offset >= 4 else { throw OSCError.truncated }
        let value = bytes[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        offset += 4
        return value
    }

    private static func readString(_ bytes: [UInt8], _ offset: inout Int) throws -> String {
        guard let end = bytes[offset...].firstIndex(of: 0) else { throw OSCError.truncated }
        guard let string = String(bytes: bytes[offset..<end], encoding: .utf8) else { throw OSCError.badString }
        let next = end + 1 + padding(end + 1 - offset)
        guard next <= bytes.count else { throw OSCError.truncated }
        offset = next
        return string
    }
}
