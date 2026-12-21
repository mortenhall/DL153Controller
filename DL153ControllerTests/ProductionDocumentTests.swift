import XCTest
@testable import DL153Controller

@MainActor
final class ProductionDocumentTests: XCTestCase {
    private func id(_ socket: Int, _ port: AES50Port = .a) -> ChannelID { ChannelID(port: port, socket: socket) }

    private func json(_ document: ProductionDocument) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: ProductionFile.encode(document)) as? [String: Any])
    }

    private func expect(_ document: ProductionDocument, _ error: ProductionFileError,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try document.validate(), file: file, line: line) {
            XCTAssertEqual($0 as? ProductionFileError, error, file: file, line: line)
        }
    }

    // MARK: Round trip

    func testRoundTripPreservesNamesColorsAndLinks() throws {
        let store = PreampStore()
        store.setName(id(1), "Kick In")
        store.setColor(id(1), .red)
        store.setName(OutputID(port: .b, socket: 3), "Delay")
        store.toggleLink(after: id(3, .b))
        let original = store.makeDocument()

        let decoded = try ProductionFile.decode(ProductionFile.encode(original))
        XCTAssertEqual(decoded, original)

        let fresh = PreampStore()
        try fresh.apply(decoded)
        XCTAssertEqual(fresh.makeDocument(), original)
        XCTAssertEqual(fresh.channel(id(1)).name, "Kick In")
        XCTAssertNotNil(fresh.link(for: id(4, .b)))
    }

    func testEncodingIsDeterministicAndCarriesSchemaVersion() throws {
        let document = PreampStore().makeDocument()
        XCTAssertEqual(try ProductionFile.encode(document), try ProductionFile.encode(document))
        XCTAssertEqual(try json(document)["schemaVersion"] as? Int, ProductionDocument.currentSchemaVersion)
    }

    func testDocumentContainsNoLiveReadings() throws {
        let text = String(decoding: try ProductionFile.encode(PreampStore().makeDocument()), as: UTF8.self)
        XCTAssertFalse(text.contains("gain"))
        XCTAssertFalse(text.contains("phantom"))
    }

    // MARK: Malformed files

    func testMalformedDataIsRejected() {
        for text in ["", "not json", "{", "[]", "{\"schemaVersion\":1}", "{\"schemaVersion\":\"1\",\"boxes\":[],\"links\":[]}"] {
            XCTAssertThrowsError(try ProductionFile.decode(Data(text.utf8)), text) {
                guard case .malformed = $0 as? ProductionFileError else { return XCTFail("\(text): \($0)") }
            }
        }
    }

    func testUnknownColorAndPortAreRejected() throws {
        let text = String(decoding: try ProductionFile.encode(.blank), as: UTF8.self)
        let badColor = text.replacingOccurrences(of: "\"blue\"", with: "\"ultraviolet\"")
        let badPort = text.replacingOccurrences(of: "\"A\"", with: "\"C\"")
        for broken in [badColor, badPort] {
            XCTAssertThrowsError(try ProductionFile.decode(Data(broken.utf8)))
        }
    }

    func testUnsupportedSchemaVersionIsRejectedBeforeDecodingBody() {
        let future = Data("{\"schemaVersion\":99,\"somethingNew\":true}".utf8)
        XCTAssertThrowsError(try ProductionFile.decode(future)) {
            XCTAssertEqual($0 as? ProductionFileError, .unsupportedSchemaVersion(99))
        }
    }

    func testStructuralValidation() {
        var doc = ProductionDocument.blank
        doc.boxes.removeLast()
        expect(doc, .missingBox(.b))

        doc = .blank
        doc.boxes.append(doc.boxes[0])
        expect(doc, .duplicateBox(.a))

        doc = .blank
        doc.boxes[0].inputs.removeLast()
        expect(doc, .wrongEntryCount(port: .a, kind: "input", expected: 16, found: 15))

        doc = .blank
        doc.boxes[1].outputs[2].socket = 9
        expect(doc, .socketOutOfRange(port: .b, kind: "output", socket: 9))

        doc = .blank
        doc.boxes[0].inputs[4].socket = 0
        expect(doc, .socketOutOfRange(port: .a, kind: "input", socket: 0))

        doc = .blank
        doc.boxes[0].inputs[5].socket = 1
        expect(doc, .duplicateSocket(port: .a, kind: "input", socket: 1))
    }

    // MARK: Links

    func testDuplicateAndOverlappingLinksAreRejected() {
        var doc = ProductionDocument.blank
        doc.links = [.init(port: .a, first: 7, second: 8), .init(port: .a, first: 7, second: 8)]
        expect(doc, .duplicateLink(port: .a, socket: 7))

        doc.links = [.init(port: .a, first: 7, second: 8), .init(port: .a, first: 8, second: 9)]
        expect(doc, .duplicateLink(port: .a, socket: 8))

        doc.links = [.init(port: .a, first: 7, second: 8), .init(port: .b, first: 7, second: 8)]
        XCTAssertNoThrow(try doc.validate())
    }

    func testInvalidLinkMembershipIsRejected() {
        var doc = ProductionDocument.blank
        for (a, b) in [(1, 3), (4, 4), (8, 7), (16, 17), (0, 1)] {
            doc.links = [.init(port: .a, first: a, second: b)]
            expect(doc, .invalidLink(port: .a, first: a, second: b))
        }
    }

    // MARK: Failed loads and zero sends

    func testRejectedDocumentLeavesStateUntouched() throws {
        let store = PreampStore()
        let before = store.makeDocument()
        var bad = ProductionDocument.blank
        bad.links = [.init(port: .a, first: 2, second: 3), .init(port: .a, first: 3, second: 4)]
        XCTAssertThrowsError(try store.apply(bad))
        XCTAssertEqual(store.makeDocument(), before)
    }

    func testApplyNeverSendsAndNeverChangesPreamps() throws {
        let device = SimulatedDevice()
        let store = PreampStore(sink: device)
        let gains = store.channels.map(\.gain)
        let phantom = store.channels.map(\.phantom)
        var doc = ProductionDocument.blank
        doc.links = [.init(port: .b, first: 1, second: 2)]
        try store.apply(doc)
        XCTAssertEqual(device.sentCount, 0)
        XCTAssertEqual(store.channels.map(\.gain), gains)
        XCTAssertEqual(store.channels.map(\.phantom), phantom)
        // Newly linked pair keeps its existing gains.
        XCTAssertNotNil(store.link(for: id(1, .b)))
    }

    func testOpeningAFileSendsNothing() throws {
        let device = SimulatedDevice()
        let store = PreampStore(sink: device)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try ProductionFile.encode(.blank).write(to: url)
        let controller = ProductionFileController(store: store, defaults: freshDefaults())
        try controller.open(url)
        XCTAssertEqual(device.sentCount, 0)
        try controller.newDocument()
        XCTAssertEqual(device.sentCount, 0)
    }

    func testUserEditsStillGoThroughTheSink() {
        let device = SimulatedDevice()
        let store = PreampStore(sink: device)
        store.setGain(id(1), to: 40)
        store.setPhantom(id(1), true)
        XCTAssertEqual(device.recentCommands, [.gain(id(1), 40), .phantom(id(1), true)])
    }

    // MARK: File controller

    private func freshDefaults() -> UserDefaults {
        let suite = "test-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testSaveOpenAndDirtyTracking() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = PreampStore()
        let controller = ProductionFileController(store: store, defaults: freshDefaults())
        XCTAssertThrowsError(try controller.save()) {
            XCTAssertEqual($0 as? ProductionFileError, .noFileSelected)
        }
        store.setName(id(2), "Snare")
        XCTAssertTrue(controller.isDirty)
        try controller.save(to: url)
        XCTAssertFalse(controller.isDirty)
        store.setName(id(2), "Snare 2")
        XCTAssertTrue(controller.isDirty)

        let other = PreampStore()
        let reopened = ProductionFileController(store: other, defaults: freshDefaults())
        try reopened.open(url)
        XCTAssertEqual(other.channel(id(2)).name, "Snare")
        XCTAssertFalse(reopened.isDirty)
    }

    func testTerminationWithoutChangesDoesNotPromptOrSave() {
        let model = AppModel()
        XCTAssertTrue(model.shouldTerminate(confirm: {
            XCTFail("Unexpected confirmation")
            return .alertSecondButtonReturn
        }, save: {
            XCTFail("Unexpected save")
            return false
        }))
    }

    func testTerminationChoicesAndSaveResults() throws {
        let model = AppModel()
        model.store.setName(id(1), "Changed")
        var saveCount = 0
        let save = { (result: Bool) in
            saveCount += 1
            return result
        }

        XCTAssertFalse(model.shouldTerminate(confirm: { .alertSecondButtonReturn }, save: { save(true) }))
        XCTAssertTrue(model.shouldTerminate(confirm: { .alertThirdButtonReturn }, save: { save(true) }))
        XCTAssertEqual(saveCount, 0)
        XCTAssertFalse(model.shouldTerminate(confirm: { .alertFirstButtonReturn }, save: { save(false) }))
        XCTAssertTrue(model.files.isDirty)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(model.shouldTerminate(confirm: { .alertFirstButtonReturn }, save: {
            saveCount += 1
            return (try? model.files.save(to: url)) != nil
        }))
        XCTAssertEqual(saveCount, 2)
        XCTAssertFalse(model.files.isDirty)
        XCTAssertEqual(try ProductionFile.decode(Data(contentsOf: url)), model.store.makeDocument())
    }

    func testOpeningMalformedFileKeepsCurrentDocument() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{ broken".utf8).write(to: url)
        let store = PreampStore()
        let controller = ProductionFileController(store: store, defaults: freshDefaults())
        let before = store.makeDocument()
        XCTAssertThrowsError(try controller.open(url))
        XCTAssertEqual(store.makeDocument(), before)
        XCTAssertNil(controller.fileURL)
        XCTAssertTrue(controller.recentFiles.isEmpty)
    }

    func testRecentsAreDeduplicatedAndCapped() throws {
        let defaults = freshDefaults()
        let controller = ProductionFileController(store: PreampStore(), defaults: defaults)
        let dir = FileManager.default.temporaryDirectory
        var urls: [URL] = []
        for _ in 0..<10 {
            let url = dir.appendingPathComponent("\(UUID()).json")
            try controller.save(to: url)
            urls.append(url)
        }
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        try controller.save(to: urls[5])
        XCTAssertEqual(controller.recentFiles.count, ProductionFileController.maxRecents)
        XCTAssertEqual(controller.recentFiles.first, urls[5])
        XCTAssertEqual(Set(controller.recentFiles).count, controller.recentFiles.count)
        XCTAssertEqual(ProductionFileController(store: PreampStore(), defaults: defaults).recentFiles, controller.recentFiles)
    }

    // MARK: Paste

    func testSpreadsheetPasteParsing() {
        let rows = SpreadsheetPaste.parse("Kick\tred\r\n\nSnare Top \tnope\nHat\n", limit: 16)
        XCTAssertEqual(rows, [.init(name: "Kick", color: .red), .init(name: nil, color: nil),
                              .init(name: "Snare Top", color: nil), .init(name: "Hat", color: nil)])
        XCTAssertEqual(SpreadsheetPaste.parse((1...20).map(String.init).joined(separator: "\n"), limit: 16).count, 16)
    }

    func testPasteKeepsBlanksAndStaysInsideTheSelectedBox() {
        let store = PreampStore()
        let bGain = store.channel(id(1, .b)).gain
        store.applyPaste([.init(name: "One", color: .red), .init(name: nil, color: nil), .init(name: "Three", color: nil)], port: .b)
        XCTAssertEqual(store.channel(id(1, .b)).name, "One")
        XCTAssertEqual(store.channel(id(1, .b)).color, .red)
        XCTAssertEqual(store.channel(id(2, .b)).name, "B2")
        XCTAssertEqual(store.channel(id(3, .b)).name, "Three")
        XCTAssertEqual(store.channel(id(1, .a)).name, "Kick")
        XCTAssertEqual(store.channel(id(1, .b)).gain, bGain)
    }
}
