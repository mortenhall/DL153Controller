import XCTest
@testable import DL153Controller

@MainActor
final class SnapshotAndMeterTests: XCTestCase {
    private func id(_ socket: Int, _ port: AES50Port = .a) -> ChannelID { ChannelID(port: port, socket: socket) }
    private let gains = Array(repeating: 0.0, count: 32)

    private func makeStore() -> (PreampStore, SimulatedDevice) {
        let device = SimulatedDevice()
        return (PreampStore(sink: device), device)
    }

    private func allA() -> Set<ChannelID> { Set(ChannelID.all.filter { $0.port == .a }) }

    // MARK: Meters

    func testPeakHoldExpiresAfterConfiguredTime() {
        let meters = MeterSimulator()
        meters.peakHold = .three
        for _ in 0..<40 { meters.advance(by: 0.05, gains: Array(repeating: 40, count: 32)) }
        let held = meters.peaks[0]
        XCTAssertGreaterThan(held, MeterSimulator.floor)
        for _ in 0..<10 { meters.advance(by: 0.05, gains: Array(repeating: -12, count: 32)) }
        XCTAssertEqual(meters.peaks[0], held, "still held 0.5 s later")
        for _ in 0..<80 { meters.advance(by: 0.05, gains: Array(repeating: -12, count: 32)) }
        XCTAssertLessThan(meters.peaks[0], held, "expired after the hold time")
    }

    func testInfinitePeakHoldNeverExpires() {
        let meters = MeterSimulator()
        meters.peakHold = .infinite
        for _ in 0..<40 { meters.advance(by: 0.05, gains: Array(repeating: 40, count: 32)) }
        let held = meters.peaks[0]
        for _ in 0..<400 { meters.advance(by: 0.05, gains: Array(repeating: -12, count: 32)) }
        XCTAssertGreaterThanOrEqual(meters.peaks[0], held)
    }

    func testIndividualResetLeavesOtherChannelsAlone() {
        let meters = MeterSimulator()
        meters.peakHold = .infinite
        for _ in 0..<60 { meters.advance(by: 0.05, gains: Array(repeating: 60, count: 32)) }
        XCTAssertTrue(meters.clipped[0] && meters.clipped[1])
        let peakOfSecond = meters.peaks[1]
        for _ in 0..<5 { meters.advance(by: 0.05, gains: Array(repeating: -12, count: 32)) }
        meters.resetPeak(at: 0)
        XCTAssertFalse(meters.clipped[0])
        XCTAssertEqual(meters.peaks[0], min(meters.levels[0], 0))
        XCTAssertTrue(meters.clipped[1])
        XCTAssertEqual(meters.peaks[1], peakOfSecond)
    }

    func testUnknownReadingIsDistinctFromSilence() {
        let meters = MeterSimulator()
        for _ in 0..<40 { meters.advance(by: 0.05, gains: gains) }
        let silentOutput = MeterSimulator.index(of: OutputID(port: .b, socket: 8))
        XCTAssertTrue(meters.known[silentOutput])
        XCTAssertEqual(meters.levels[silentOutput], MeterSimulator.floor)
        meters.setKnown(false, at: 3)
        for _ in 0..<10 { meters.advance(by: 0.05, gains: gains) }
        XCTAssertFalse(meters.known[3])
        XCTAssertEqual(meters.levels[3], MeterSimulator.floor)
        XCTAssertTrue(meters.known[2])
        meters.setKnown(true, at: 3)
        meters.advance(by: 0.05, gains: gains)
        XCTAssertGreaterThan(meters.levels[3], MeterSimulator.floor)
    }

    // MARK: Snapshot compare and recall

    func testCaptureCompareAndCaptureSendsNothing() {
        let (store, device) = makeStore()
        store.captureSnapshot(port: .a)
        XCTAssertEqual(device.sentCount, 0)
        XCTAssertTrue(store.differences(port: .a).allSatisfy { !$0.differs })
        store.setGain(id(1), to: 40)
        store.setPhantom(id(2), true)
        let changed = store.differences(port: .a).filter(\.differs).map(\.id)
        XCTAssertEqual(changed, [id(1), id(2)])
        XCTAssertTrue(store.differences(port: .b).isEmpty)
    }

    func testRecallOnlyTouchesSelectedChannels() {
        let (store, device) = makeStore()
        store.captureSnapshot(port: .a)
        store.setGain(id(1), to: 40)
        store.setGain(id(2), to: 41)
        let before = device.sentCount
        let report = store.recall(port: .a, selection: RecallSelection(channels: [id(1)]))
        XCTAssertEqual(store.channel(id(1)).gain, 25)
        XCTAssertEqual(store.channel(id(2)).gain, 41)
        XCTAssertEqual(report.appliedCount, 1)
        XCTAssertEqual(device.sentCount - before, 1)
    }

    func testPhantomIsExcludedUnlessChosen() {
        let (store, device) = makeStore()
        store.captureSnapshot(port: .a)
        store.setPhantom(id(1), true)
        store.setGain(id(1), to: 40)
        let selection = RecallSelection(channels: [id(1)])
        XCTAssertFalse(selection.includePhantom)
        store.recall(port: .a, selection: selection)
        XCTAssertTrue(store.channel(id(1)).phantom)
        XCTAssertEqual(store.channel(id(1)).gain, 25)
        XCTAssertFalse(device.recentCommands.contains(.phantom(id(1), false)))
        store.recall(port: .a, selection: RecallSelection(channels: [id(1)], includeGain: false, includePhantom: true))
        XCTAssertFalse(store.channel(id(1)).phantom)
    }

    func testSafesExcludeFieldsAndReportPartialResult() {
        let (store, _) = makeStore()
        store.captureSnapshot(port: .a)
        store.setGain(id(1), to: 40)
        store.setGain(id(2), to: 41)
        store.setPhantom(id(3), true)
        store.setSafe(id(1), gain: true)
        store.setSafe(id(3), phantom: true)
        let report = store.recall(port: .a, selection: RecallSelection(channels: [id(1), id(2), id(3)], includePhantom: true))
        XCTAssertEqual(store.channel(id(1)).gain, 40)
        XCTAssertEqual(store.channel(id(2)).gain, 32.5)
        XCTAssertTrue(store.channel(id(3)).phantom)
        XCTAssertTrue(report.isPartial)
        XCTAssertEqual(report.count(.skippedSafe), 2)
        XCTAssertTrue(report.outcomes.contains(.init(id: id(1), field: .gain, result: .skippedSafe)))
    }

    func testLockedChannelsAreSkippedAndLinksIgnored() {
        let (store, _) = makeStore()
        store.captureSnapshot(port: .a)
        store.setGain(id(7), to: 40, overrideLink: true)
        store.setGain(id(8), to: 45, overrideLink: true)
        store.toggleChannelLock(id(8))
        let report = store.recall(port: .a, selection: RecallSelection(channels: [id(7), id(8)]))
        XCTAssertEqual(store.channel(id(7)).gain, 30)
        XCTAssertEqual(store.channel(id(8)).gain, 45)
        XCTAssertEqual(report.count(.skippedLocked), 1)
    }

    func testRecallWithoutSnapshotDoesNothing() {
        let (store, device) = makeStore()
        XCTAssertTrue(store.recall(port: .b, selection: RecallSelection(channels: [id(1, .b)])).outcomes.isEmpty)
        XCTAssertEqual(device.sentCount, 0)
    }

    // MARK: Persistence

    func testSnapshotAndSafesRoundTripWithoutSending() throws {
        let (store, device) = makeStore()
        store.captureSnapshot(port: .a)
        store.setSafe(id(4), gain: true, phantom: true)
        let document = store.makeDocument()
        let decoded = try ProductionFile.decode(ProductionFile.encode(document))
        XCTAssertEqual(decoded, document)

        let (other, otherDevice) = makeStore()
        other.setGain(id(1), to: 10)
        let sentBefore = otherDevice.sentCount
        try other.apply(decoded)
        XCTAssertEqual(other.channel(id(1)).gain, 10)
        XCTAssertEqual(otherDevice.sentCount, sentBefore)
        XCTAssertTrue(other.channel(id(4)).gainSafe && other.channel(id(4)).phantomSafe)
        XCTAssertEqual(other.snapshots[.a], store.snapshots[.a])
        XCTAssertEqual(device.sentCount, 0)
    }

    func testOlderFileWithoutSnapshotKeysStillOpens() throws {
        let data = try ProductionFile.encode(.blank)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["safes"] = nil
        object["snapshots"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try ProductionFile.decode(old), .blank)
    }

    func testInvalidSnapshotsAndSafesAreRejected() {
        let (store, _) = makeStore()
        store.captureSnapshot(port: .a)
        var document = store.makeDocument()
        document.snapshots[0].entries[0].gain = 99
        XCTAssertThrowsError(try document.validate())
        document = store.makeDocument()
        document.snapshots[0].entries.removeLast()
        XCTAssertThrowsError(try document.validate())
        document = store.makeDocument()
        document.snapshots.append(document.snapshots[0])
        XCTAssertThrowsError(try document.validate())
        document = store.makeDocument()
        document.safes = [.init(port: .a, socket: 1, gain: true, phantom: false),
                          .init(port: .a, socket: 1, gain: false, phantom: true)]
        XCTAssertThrowsError(try document.validate()) {
            XCTAssertEqual($0 as? ProductionFileError, .duplicateSafe(port: .a, socket: 1))
        }
    }
}
