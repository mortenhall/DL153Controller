import Foundation
import Observation

/// Tracks the current production file. Opening a file only replaces names, colors and
/// links in the store; it never changes gains or phantom and never sends anything.
@MainActor @Observable final class ProductionFileController {
    static let recentsKey = "recentProductionFiles"
    static let maxRecents = 8

    @ObservationIgnored private let store: PreampStore
    @ObservationIgnored private let defaults: UserDefaults
    private(set) var fileURL: URL?
    private(set) var savedDocument: ProductionDocument
    private(set) var recentFiles: [URL] = []

    init(store: PreampStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        savedDocument = store.makeDocument()
        recentFiles = (defaults.stringArray(forKey: Self.recentsKey) ?? []).map { URL(fileURLWithPath: $0) }
    }

    var isDirty: Bool { store.makeDocument() != savedDocument }
    var displayName: String { fileURL?.lastPathComponent ?? "Untitled" }

    func newDocument() throws {
        try store.apply(.blank)
        fileURL = nil
        savedDocument = store.makeDocument()
    }

    func open(_ url: URL) throws {
        let document = try ProductionFile.decode(try Data(contentsOf: url))
        try store.apply(document)
        fileURL = url
        savedDocument = store.makeDocument()
        noteRecent(url)
    }

    func save() throws {
        guard let fileURL else { throw ProductionFileError.noFileSelected }
        try save(to: fileURL)
    }

    func save(to url: URL) throws {
        let document = store.makeDocument()
        try ProductionFile.encode(document).write(to: url, options: .atomic)
        fileURL = url
        savedDocument = document
        noteRecent(url)
    }

    func clearRecents() {
        recentFiles = []
        defaults.removeObject(forKey: Self.recentsKey)
    }

    private func noteRecent(_ url: URL) {
        recentFiles = Array(([url] + recentFiles.filter { $0 != url }).prefix(Self.maxRecents))
        defaults.set(recentFiles.map(\.path), forKey: Self.recentsKey)
    }
}
