import AppKit
import Observation
import UniformTypeIdentifiers

enum AppTab: String, CaseIterable {
    case preamps = "Preamps"
    case meters = "Meters"
    case ioSetup = "I/O Setup"
}

@MainActor @Observable final class AppModel {
    let store: PreampStore
    let meters = MeterSimulator()
    let files: ProductionFileController
    var tab: AppTab = .preamps
    /// Meters view shows only this box when set.
    var expandedPort: AES50Port?
    private(set) var peakHold: PeakHold
    private static let peakHoldKey = "peakHold"

    init() {
        let hold = UserDefaults.standard.string(forKey: Self.peakHoldKey).flatMap(PeakHold.init(rawValue:)) ?? .three
        peakHold = hold
        meters.peakHold = hold
        let store = PreampStore()
        self.store = store
        files = ProductionFileController(store: store)
    }

    func setPeakHold(_ hold: PeakHold) {
        peakHold = hold
        meters.peakHold = hold
        UserDefaults.standard.set(hold.rawValue, forKey: Self.peakHoldKey)
    }

    /// Drives the simulated meters. Offline only; nothing is read from or sent to a device.
    func runSimulation() async {
        let clock = ContinuousClock()
        var last = clock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            let now = clock.now
            let elapsed = now - last
            last = now
            let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            meters.advance(by: dt, gains: store.channels.map(\.gain))
        }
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

    @discardableResult
    func save() -> Bool {
        if files.fileURL == nil { return saveAs() }
        return run { try files.save() }
    }

    @discardableResult
    func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = files.fileURL?.lastPathComponent ?? "Production.json"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return run { try files.save(to: url) }
    }

    func confirmQuit() -> Bool {
        shouldTerminate(confirm: {
            let alert = NSAlert()
            alert.messageText = "Save changes before quitting?"
            alert.informativeText = "\(files.displayName) has changes that have not been saved."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            return alert.runModal()
        }, save: { save() })
    }

    func shouldTerminate(confirm: () -> NSApplication.ModalResponse, save: () -> Bool) -> Bool {
        guard files.isDirty else { return true }
        switch confirm() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func pasteNames(port: AES50Port) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        store.applyPaste(SpreadsheetPaste.parse(text, limit: ChannelID.socketsPerBox), port: port)
    }

    @discardableResult
    private func run(_ action: () throws -> Void) -> Bool {
        do {
            try action()
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not complete the file operation"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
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
