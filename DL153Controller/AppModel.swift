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
    private static let hostKey = "x32Host"

    private(set) var readings = DeviceReadings()
    private(set) var clock = Date()
    @ObservationIgnored private var connectStarted = Date()
    private(set) var discovered: [X32Info] = []
    private(set) var isScanning = false
    private(set) var connectionError: String?
    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: Self.hostKey) }
    }
    var meterTaps = MeterTapMap.verified
    @ObservationIgnored private let client = X32UDPClient()
    @ObservationIgnored private var session: Task<Void, Never>?

    init() {
        let hold = UserDefaults.standard.string(forKey: Self.peakHoldKey).flatMap(PeakHold.init(rawValue:)) ?? .three
        peakHold = hold
        meters.peakHold = hold
        host = UserDefaults.standard.string(forKey: Self.hostKey) ?? ""
        let store = PreampStore()
        self.store = store
        files = ProductionFileController(store: store)
    }

    func setPeakHold(_ hold: PeakHold) {
        peakHold = hold
        meters.peakHold = hold
        UserDefaults.standard.set(hold.rawValue, forKey: Self.peakHoldKey)
    }

    enum Link { case offline, connecting, noResponse, live, stale }

    var link: Link {
        switch readings.connection {
        case .disconnected: .offline
        case .connecting:
            clock.timeIntervalSince(connectStarted) > DeviceReadings.staleAfter ? .noResponse : .connecting
        case .connected: readings.isStale(at: clock) ? .stale : .live
        }
    }

    var statusText: String {
        switch link {
        case .offline: "Offline simulator"
        case .connecting: "Connecting…"
        case .noResponse: "No response"
        case .live: "Connected · read-only"
        case .stale: "Stale · no data"
        }
    }

    var isLive: Bool { readings.connection != .disconnected }
    var isStale: Bool { readings.isStale(at: clock) }

    /// Drives the meters: the offline simulator when disconnected, otherwise only what the
    /// mixer reports. Nothing is sent from here.
    func runSimulation() async {
        let timer = ContinuousClock()
        var last = timer.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            let now = timer.now
            let elapsed = now - last
            last = now
            let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            if isLive {
                clock = Date()
                let fresh = readings.metersAreFresh(at: clock)
                let levels: [Double?] = fresh
                    ? readings.meterFrame.map(meterTaps.levels) ?? []
                    : []
                meters.ingest(levels: levels, dt: dt)
            } else {
                meters.advance(by: dt, gains: store.channels.map(\.gain))
            }
        }
    }

    // MARK: Read-only connection

    func connect() {
        let address = host.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, !isLive else { return }
        connectionError = nil
        readings.beginConnecting()
        connectStarted = Date()
        clock = connectStarted
        store.isReadOnly = true
        session = Task { [client] in
            let stream = await client.start(host: address)
            for await output in stream {
                if Task.isCancelled { break }
                handle(output)
            }
            finishSession()
        }
    }

    func disconnect() {
        session?.cancel()
        session = nil
        Task { await client.stop() }
        finishSession()
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        discovered = await X32Discovery.scan()
        isScanning = false
    }

    func importPreview() -> NameImportPreview { NameImportPreview(readings: readings) }

    private func handle(_ output: X32ClientOutput) {
        switch output {
        case .ready: break
        case .closed(let reason):
            if let reason { connectionError = reason }
        case .event(let event):
            readings.apply(event, at: Date())
            switch event {
            case .gain(let id, let value): store.adoptConfirmed(id, gain: value)
            case .phantom(let id, let value): store.adoptConfirmed(id, phantom: value)
            default: break
            }
        }
    }

    /// Leaves live mode: readings become unknown, nothing queued is replayed and
    /// the local simulator takes over again.
    private func finishSession() {
        guard isLive else { return }
        readings.markDisconnected()
        store.isReadOnly = false
        meters.restoreSimulated()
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
