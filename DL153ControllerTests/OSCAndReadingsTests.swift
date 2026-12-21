import XCTest
@testable import DL153Controller

/// Synthetic packets only. Nothing here opens a socket or talks to a device.
@MainActor
final class OSCAndReadingsTests: XCTestCase {
    private func id(_ socket: Int, _ port: AES50Port = .a) -> ChannelID { ChannelID(port: port, socket: socket) }
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func readings(_ events: [X32Event]) -> DeviceReadings {
        var r = DeviceReadings()
        r.beginConnecting()
        for e in events { r.apply(e, at: t0) }
        return r
    }

    // MARK: Codec

    func testEncodesKnownBytes() {
        XCTAssertEqual([UInt8](OSCCodec.encode(OSCMessage(address: "/xinfo"))),
                       Array("/xinfo".utf8) + [0, 0] + Array(",".utf8) + [0, 0, 0])
        let f = [UInt8](OSCCodec.encode(OSCMessage(address: "/a", arguments: [.float(1)])))
        XCTAssertEqual(Array(f.suffix(4)), [0x3F, 0x80, 0, 0])
    }

    func testRoundTripAllTypesAndBlobPadding() throws {
        let message = OSCMessage(address: "/test/x", arguments: [.int(-5), .float(0.25), .string("Kick"),
                                                                 .blob(Data([1, 2, 3])), .string("")])
        XCTAssertEqual(try OSCCodec.decode(OSCCodec.encode(message)), [message])
    }

    func testBundleIsFlattened() throws {
        let a = OSCCodec.encode(OSCMessage(address: "/a", arguments: [.int(1)]))
        let b = OSCCodec.encode(OSCMessage(address: "/b", arguments: [.int(2)]))
        var bundle = Data("#bundle\0".utf8) + Data(repeating: 0, count: 8)
        for m in [a, b] {
            bundle += Data([0, 0, 0, UInt8(m.count)]) + m
        }
        XCTAssertEqual(try OSCCodec.decode(bundle).map(\.address), ["/a", "/b"])
    }

    func testMalformedPacketsNeverTrap() {
        let valid = OSCCodec.encode(OSCMessage(address: "/ch/01/config/name", arguments: [.string("Kick"), .blob(Data([9, 9]))]))
        for length in 0..<valid.count {
            _ = try? OSCCodec.decode(valid.prefix(length))
        }
        XCTAssertThrowsError(try OSCCodec.decode(Data()))
        XCTAssertThrowsError(try OSCCodec.decode(Data("nope\0\0\0\0".utf8)))
        var huge = OSCCodec.encode(OSCMessage(address: "/b", arguments: [.blob(Data([1]))]))
        huge.replaceSubrange(8..<12, with: [0x7F, 0xFF, 0xFF, 0xFF])
        XCTAssertThrowsError(try OSCCodec.decode(huge))
        XCTAssertEqual(X32Decoder.events(from: Data([0xFF, 0x00, 0x01])), [])
    }

    // MARK: Queries are read-only

    func testQueriesCarryNoValuesAndUseExpectedAddresses() throws {
        XCTAssertEqual(X32Query.headampGain(id(1)).message.address, "/headamp/032/gain")
        XCTAssertEqual(X32Query.headampPhantom(id(16)).message.address, "/headamp/047/phantom")
        XCTAssertEqual(X32Query.headampGain(id(1, .b)).message.address, "/headamp/080/gain")
        XCTAssertEqual(X32Query.headampGain(id(16, .b)).message.address, "/headamp/095/gain")
        XCTAssertEqual(X32Query.channelName(3).message.address, "/ch/03/config/name")
        XCTAssertEqual(X32Query.routingIn(block: 1).message.address, "/config/routing/IN/9-16")
        XCTAssertEqual(X32Query.aes50Port(.b).message.address, "/-stat/aes50/B")
        for query in X32Query.fullRead {
            let m = query.message
            XCTAssertTrue(m.arguments.isEmpty, "\(m.address) must be a pure query")
            XCTAssertEqual(try OSCCodec.decode(query.packet), [m])
        }
        XCTAssertEqual(X32Query.subscribeMeters.message.arguments, [.string("/meters/4")])
    }

    // MARK: Decoding replies

    func testDecodesGainPhantomAndRejectsOutOfRange() {
        func events(_ address: String, _ value: OSCValue) -> [X32Event] {
            X32Decoder.events(from: OSCCodec.encode(OSCMessage(address: address, arguments: [value])))
        }
        XCTAssertEqual(events("/headamp/032/gain", .float(12.0 / 72.0)), [.gain(id(1), 0)])
        XCTAssertEqual(events("/headamp/095/gain", .float(1)), [.gain(id(16, .b), 60)])
        XCTAssertEqual(events("/headamp/040/gain", .float(0)), [.gain(id(9), -12)])
        XCTAssertEqual(events("/headamp/033/phantom", .int(1)), [.phantom(id(2), true)])
        XCTAssertEqual(events("/headamp/033/phantom", .int(2)), [])
        XCTAssertEqual(events("/headamp/048/gain", .float(0.5)), [])
        XCTAssertEqual(events("/headamp/032/gain", .float(.nan)), [])
        XCTAssertEqual(events("/headamp/032/gain", .string("x")), [])
    }

    func testDecodesInfoStatusChannelAndAes50() {
        let info = OSCMessage(address: "/xinfo", arguments: [.string("192.168.1.5"), .string("X32CORE"),
                                                            .string("X32RACK"), .string("4.06-8")])
        XCTAssertEqual(X32Decoder.event(for: info),
                       .info(X32Info(address: "192.168.1.5", name: "X32CORE", model: "X32RACK", firmware: "4.06-8")))
        XCTAssertEqual(X32Decoder.event(for: OSCMessage(address: "/ch/01/config/name", arguments: [.string("Kick")])),
                       .channelName(1, "Kick"))
        XCTAssertEqual(X32Decoder.event(for: OSCMessage(address: "/ch/01/config/source", arguments: [.int(5)])),
                       .channelSource(1, 5))
        XCTAssertNil(X32Decoder.event(for: OSCMessage(address: "/ch/33/config/name", arguments: [.string("x")])))
        XCTAssertEqual(X32Decoder.event(for: OSCMessage(address: "/-stat/aes50/A", arguments: [.int(1)])),
                       .aes50Port(.a, 1))
        XCTAssertEqual(X32Decoder.event(for: OSCMessage(address: "/config/routing/IN/17-24", arguments: [.int(4)])),
                       .routingIn(block: 2, value: 4))
        XCTAssertNil(X32Decoder.event(for: OSCMessage(address: "/unknown", arguments: [.int(1)])))
    }

    func testColorMappingTreatsInvertedAsPlainAndOffAsNone() {
        XCTAssertEqual(X32Color.color(4), .blue)
        XCTAssertEqual(X32Color.color(12), .blue)
        XCTAssertNil(X32Color.color(0))
        XCTAssertNil(X32Color.color(8))
    }

    // MARK: Meters

    private func blob(_ values: [Float]) -> Data {
        var d = Data()
        func le(_ v: UInt32) { d.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24)]) }
        le(UInt32(values.count))
        values.forEach { le($0.bitPattern) }
        return d
    }

    func testMeterFrameDecodingAndTruncation() throws {
        let frame = try XCTUnwrap(MeterFrame(blob: blob([0.5, 0.1])))
        XCTAssertEqual(frame.values, [0.5, 0.1])
        XCTAssertNil(MeterFrame(blob: blob([1, 2]).dropLast()))
        XCTAssertNil(MeterFrame(blob: Data([1, 2])))
        XCTAssertEqual(X32Decoder.events(from: OSCCodec.encode(OSCMessage(address: "/meters/4",
                                                                       arguments: [.blob(blob([0.5]))]))),
                       [.meters(MeterFrame(values: [0.5]))])
    }

    func testUnverifiedTapsAreUnavailableNotSilent() {
        let frame = MeterFrame(values: [0.5, 0.1])
        XCTAssertTrue(MeterTapMap.verified.levels(from: frame).allSatisfy { $0 == nil })
        let mapped = MeterTapMap(taps: [0: 1, 1: 0, 2: 9]).levels(from: frame)
        XCTAssertEqual(try XCTUnwrap(mapped[0]), -20, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(mapped[1]), -6.02, accuracy: 0.01)
        XCTAssertNil(mapped[2], "tap beyond the frame")
        XCTAssertEqual(MeterTapMap(taps: [0: 0]).levels(from: MeterFrame(values: [0]))[0], MeterSimulator.floor)
    }

    func testIngestMarksMissingReadingsUnknownAndRestoreReturnsSimulation() {
        let meters = MeterSimulator()
        var levels = [Double?](repeating: nil, count: MeterSimulator.count)
        levels[0] = -20
        meters.ingest(levels: levels, dt: 0.05)
        XCTAssertTrue(meters.known[0])
        XCTAssertFalse(meters.known[1])
        meters.ingest(levels: [], dt: 0.05)
        XCTAssertFalse(meters.known[0], "stale frames become unknown, not silent")
        meters.restoreSimulated()
        XCTAssertTrue(meters.known.allSatisfy { $0 })
    }

    // MARK: Readings, stale data

    func testReadingsIgnoredUntilConnectingAndClearedOnDisconnect() {
        var r = DeviceReadings()
        r.apply(.gain(id(1), 10), at: t0)
        XCTAssertNil(r.gains[0])
        r.beginConnecting()
        r.apply(.gain(id(1), 10), at: t0)
        XCTAssertEqual(r.connection, .connected)
        XCTAssertEqual(r.confirmedGain(id(1), at: t0), 10)
        r.markDisconnected()
        XCTAssertEqual(r.connection, .disconnected)
        XCTAssertNil(r.gains[0])
        XCTAssertNil(r.info)
    }

    func testStaleDataIsNotConfirmed() {
        let r = readings([.gain(id(1), 10), .phantom(id(1), true), .meters(MeterFrame(values: [0.1]))])
        XCTAssertFalse(r.isStale(at: t0.addingTimeInterval(5)))
        XCTAssertTrue(r.isStale(at: t0.addingTimeInterval(7)))
        XCTAssertNil(r.confirmedGain(id(1), at: t0.addingTimeInterval(7)))
        XCTAssertNil(r.confirmedPhantom(id(1), at: t0.addingTimeInterval(7)))
        XCTAssertTrue(r.metersAreFresh(at: t0.addingTimeInterval(0.5)))
        XCTAssertFalse(r.metersAreFresh(at: t0.addingTimeInterval(2)), "meters expire faster than the link")
    }

    // MARK: Name import preview

    func testImportMapsThroughPatchAndSkipsBlanksAndForeignSources() throws {
        let r = readings([
            .routingIn(block: 0, value: 4), .routingIn(block: 1, value: 11), .routingIn(block: 2, value: 0),
            .channelSource(1, 1), .channelName(1, "Kick"), .channelColor(1, 4),
            .channelSource(2, 2), .channelName(2, ""), .channelColor(2, 0),
            .channelSource(9, 9), .channelName(9, "Vox"), .channelColor(9, 1),
            .channelSource(17, 17), .channelName(17, "Analog"),
            .channelSource(18, 40), .channelName(18, "USB"),
        ])
        let rows = Dictionary(uniqueKeysWithValues: NameImportPreview(readings: r).rows.map { ($0.mixerChannel, $0) })
        XCTAssertEqual(rows[1]?.target, id(1)); XCTAssertEqual(rows[1]?.status, .ready)
        XCTAssertEqual(rows[1]?.color, .blue)
        XCTAssertEqual(rows[2]?.status, .skippedBlank)
        XCTAssertEqual(rows[9]?.target, id(9, .b)); XCTAssertEqual(rows[9]?.status, .ready)
        XCTAssertEqual(rows[17]?.status, .skippedNotOnStagebox)
        XCTAssertEqual(rows[18]?.status, .skippedNotOnStagebox)
        if case .ambiguous = rows[30]?.status {} else { XCTFail("unread source must be ambiguous") }
    }

    func testImportFlagsDuplicateSocketsAndUnreadPatch() {
        let r = readings([
            .routingIn(block: 0, value: 4), .routingIn(block: 1, value: 4),
            .channelSource(1, 1), .channelName(1, "Kick"),
            .channelSource(2, 1), .channelName(2, "Other"),
            .channelSource(3, 20), .channelName(3, "NoPatch"),
        ])
        let rows = Dictionary(uniqueKeysWithValues: NameImportPreview(readings: r).rows.map { ($0.mixerChannel, $0) })
        for n in [1, 2, 3] {
            if case .ambiguous = rows[n]?.status {} else { XCTFail("channel \(n) should be ambiguous") }
        }
        XCTAssertTrue(NameImportPreview(readings: r).importable.isEmpty)
    }

    func testApplyImportOnlyTouchesReadyRowsAndSendsNothing() {
        let device = SimulatedDevice()
        let store = PreampStore(sink: device)
        let before = store.channel(id(2))
        let r = readings([
            .routingIn(block: 0, value: 4),
            .channelSource(1, 1), .channelName(1, "A very long name here"), .channelColor(1, 2),
            .channelSource(2, 2), .channelName(2, ""),
        ])
        XCTAssertEqual(store.applyImport(NameImportPreview(readings: r)), 1)
        XCTAssertEqual(store.channel(id(1)).name, "A very long ")
        XCTAssertEqual(store.channel(id(1)).color, .green)
        XCTAssertEqual(store.channel(id(2)), before)
        XCTAssertEqual(device.sentCount, 0)
    }

    // MARK: Store while connected

    func testAdoptingConfirmedValuesNeverSendsAndReadOnlyBlocksEdits() {
        let device = SimulatedDevice()
        let store = PreampStore(sink: device)
        store.adoptConfirmed(id(1), gain: 40, phantom: true)
        XCTAssertEqual(store.channel(id(1)).gain, 40)
        XCTAssertTrue(store.channel(id(1)).phantom)
        XCTAssertEqual(device.sentCount, 0)

        store.isReadOnly = true
        XCTAssertNil(store.setGain(id(1), to: 10))
        store.setPhantom(id(1), false)
        XCTAssertEqual(store.channel(id(1)).gain, 40)
        XCTAssertTrue(store.channel(id(1)).phantom)
        XCTAssertEqual(device.sentCount, 0)
    }
}
