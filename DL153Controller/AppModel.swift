import AppKit
import Observation
import UniformTypeIdentifiers

enum AppTab: String, CaseIterable {
    case preamps = "Preamps"
    case ioSetup = "I/O Setup"
}

@MainActor @Observable final class AppModel {
    let store: PreampStore
    let meters = MeterSimulator()
    let files: ProductionFileController
    var tab: AppTab = .preamps

    init() {
        let store = PreampStore()
        self.store = store
        files = ProductionFileController(store: store)
    }

    func newDocument() {
        guard confirmDiscard() else { return }
        run { try files.newDocument() }
    }

    func openWithPanel() {
        guard confirmDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run { try files.open(url) }
    }

    func open(_ url: URL) {
        guard confirmDiscard() else { return }
        run { try files.open(url) }
    }

    func save() {
        if files.fileURL == nil { saveAs() } else { run { try files.save() } }
    }

    func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = files.fileURL?.lastPathComponent ?? "Production.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run { try files.save(to: url) }
    }

    func pasteNames(port: AES50Port) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        store.applyPaste(SpreadsheetPaste.parse(text, limit: ChannelID.socketsPerBox), port: port)
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not complete the file operation"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func confirmDiscard() -> Bool {
        guard files.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = "\(files.displayName) has changes that have not been saved."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
