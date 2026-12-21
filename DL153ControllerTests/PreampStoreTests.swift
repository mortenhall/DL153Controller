import XCTest
@testable import DL153Controller

@MainActor
final class PreampStoreTests: XCTestCase {
    private func id(_ socket: Int, _ port: AES50Port = .a) -> ChannelID { ChannelID(port: port, socket: socket) }

    private func makeStore(a: Double, b: Double) -> PreampStore {
        let store = PreampStore()
        store.setGain(id(7), to: a, overrideLink: true)
        store.setGain(id(8), to: b, overrideLink: true)
        return store
    }

    func testLinkedChannelsMoveByIdenticalDelta() {
        let store = makeStore(a: 30, b: 32.5)
        store.setGain(id(7), to: 35)
        XCTAssertEqual(store.channel(id(7)).gain, 35)
        XCTAssertEqual(store.channel(id(8)).gain, 37.5)
    }

    func testLinkingAndUnlinkingLeaveGainsUnchanged() {
        let store = PreampStore()
        let before = store.channels.map(\.gain)
        store.toggleLink(after: id(1))
        store.toggleLink(after: id(7))
        store.toggleLink(after: id(7))
        XCTAssertEqual(store.channels.map(\.gain), before)
    }

    func testUpperLimitOfEitherChannelCapsBothAndKeepsOffset() {
        let store = makeStore(a: 55, b: 58)
        store.setGain(id(7), to: 60)
        XCTAssertEqual(store.channel(id(7)).gain, 57)
        XCTAssertEqual(store.channel(id(8)).gain, 60)
    }

    func testLowerLimitOfEitherChannelCapsBoth() {
        let store = makeStore(a: -10, b: -5)
        store.setGain(id(8), to: -12)
        XCTAssertEqual(store.channel(id(7)).gain, -12)
        XCTAssertEqual(store.channel(id(8)).gain, -7)
    }

    func testOptionOverrideMovesOnlyOneAndSetsNewOffset() {
        let store = makeStore(a: 30, b: 32.5)
        store.setGain(id(7), to: 34, overrideLink: true)
        XCTAssertEqual(store.channel(id(7)).gain, 34)
        XCTAssertEqual(store.channel(id(8)).gain, 32.5)
        store.nudge(id(7), by: 1)
        XCTAssertEqual(store.channel(id(7)).gain, 35)
        XCTAssertEqual(store.channel(id(8)).gain, 33.5)
        XCTAssertNotNil(store.link(for: id(7)))
    }

    func testBankIsolation() {
        let store = PreampStore()
        let bBefore = store.channels.filter { $0.id.port == .b }.map(\.gain)
        store.setGain(id(7), to: 40)
        XCTAssertEqual(store.channels.filter { $0.id.port == .b }.map(\.gain), bBefore)
        XCTAssertNil(LinkedPair(id(16, .a), id(1, .b)))
        XCTAssertFalse(store.canToggleLink(after: id(16, .a)))
        store.toggleLink(after: id(16, .b))
        XCTAssertEqual(store.links.count, 1)
    }

    func testLockedChannelRefusesChangesAndBlocksLinkedMove() {
        let store = makeStore(a: 30, b: 32.5)
        store.toggleChannelLock(id(8))
        XCTAssertNil(store.setGain(id(7), to: 40))
        XCTAssertEqual(store.channel(id(7)).gain, 30)
        store.isGloballyLocked = true
        XCTAssertNil(store.setGain(id(1), to: 40, overrideLink: true))
        store.setPhantom(id(1), true)
        XCTAssertFalse(store.channel(id(1)).phantom)
    }

    func testPhantomIsNeverLinked() {
        let store = PreampStore()
        let before = store.channel(id(8)).phantom
        store.setPhantom(id(7), !store.channel(id(7)).phantom)
        XCTAssertEqual(store.channel(id(8)).phantom, before)
    }

    func testMeterZonesAndPeakReset() {
        XCTAssertEqual(MeterZone(dBFS: -19), .green)
        XCTAssertEqual(MeterZone(dBFS: -10), .yellow)
        XCTAssertEqual(MeterZone(dBFS: -3), .orange)
        XCTAssertEqual(MeterZone(dBFS: 0), .red)
        let meters = MeterSimulator()
        for _ in 0..<40 { meters.advance(by: 0.05, gains: Array(repeating: 40, count: 32)) }
        XCTAssertGreaterThan(meters.peaks[0], MeterSimulator.floor)
        meters.resetPeaks()
        XCTAssertEqual(meters.peaks[0], min(meters.levels[0], 0))
    }
}
