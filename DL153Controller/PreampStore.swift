import Foundation
import Observation

/// Offline simulation state. Nothing here talks to hardware or the network.
@MainActor @Observable final class PreampStore {
    private(set) var channels: [PreampChannel]
    private(set) var outputs: [OutputChannel]
    private(set) var links: [LinkedPair]
    private(set) var snapshots: [AES50Port: PreampSnapshot] = [:]
    /// Where outbound changes go. Offline simulation only.
    @ObservationIgnored let sink: any DeviceCommandSink
    var isGloballyLocked = false
    /// True while connected to a real device. Writes stay disabled until live control exists.
    var isReadOnly = false
    var bank: BankSelection = .a

    init(sink: any DeviceCommandSink = SimulatedDevice()) {
        self.sink = sink
        let names = ["Kick", "Sn Top", "Sn Bot", "Hat", "Tom 1", "Tom 2", "OH L", "OH R",
                     "Bass", "Ac Gtr", "E Gtr", "Keys L", "Keys R", "Vox 1", "Vox 2", "Talk"]
        let colors: [ChannelColor] = [.blue, .blue, .blue, .cyan, .cyan, .cyan, .purple, .purple,
                                      .green, .green, .green, .yellow, .yellow, .magenta, .magenta, .magenta]
        let gainsA = [25.0, 32.5, 28, 36.5, 30, 27.5, 30, 32.5, 26, 22, 29.5, 20, 20.5, 33, 31.5, 24]
        channels = ChannelID.all.map { id in
            let i = id.socket - 1
            let isA = id.port == .a
            return PreampChannel(id: id,
                                 name: isA ? names[i] : "B\(id.socket)",
                                 color: isA ? colors[i] : .white,
                                 gain: isA ? gainsA[i] : 20,
                                 phantom: isA && [4, 7, 8].contains(id.socket))
        }
        let outputNames = ["Main L", "Main R", "Sub", "Frontfill", "Monitor 1", "Monitor 2", "Monitor 3", "Monitor 4"]
        outputs = OutputID.all.map { id in
            let isA = id.port == .a
            return OutputChannel(id: id,
                                 name: isA ? outputNames[id.socket - 1] : "B Out \(id.socket)",
                                 color: isA && id.socket > 4 ? .orange : .green)
        }
        links = [LinkedPair(ChannelID(port: .a, socket: 7), ChannelID(port: .a, socket: 8))!]
    }

    func channel(_ id: ChannelID) -> PreampChannel { channels[id.index] }
    func link(for id: ChannelID) -> LinkedPair? { links.first { $0.contains(id) } }

    func isEditable(_ id: ChannelID) -> Bool { !isReadOnly && !isGloballyLocked && !channels[id.index].isLocked }

    // MARK: Links

    func canToggleLink(after id: ChannelID) -> Bool {
        guard id.socket < ChannelID.socketsPerBox else { return false }
        let next = ChannelID(port: id.port, socket: id.socket + 1)
        if let existing = link(for: id) { return existing.contains(next) }
        return link(for: next) == nil
    }

    /// Linking or unlinking never changes gains.
    func toggleLink(after id: ChannelID) {
        guard canToggleLink(after: id) else { return }
        let next = ChannelID(port: id.port, socket: id.socket + 1)
        if let existing = link(for: id) {
            links.removeAll { $0 == existing }
        } else if let pair = LinkedPair(id, next) {
            links.append(pair)
        }
    }

    // MARK: Gain

    /// Sets the gain of `id`. A linked partner moves by the same dB delta, limited by both
    /// channels' headroom, unless `overrideLink` is set (Option), which moves only `id`.
    /// A locked partner blocks the linked move. Returns the applied gain, or nil if refused.
    @discardableResult
    func setGain(_ id: ChannelID, to target: Double, overrideLink: Bool = false) -> Double? {
        guard isEditable(id) else { return nil }
        let current = channels[id.index].gain
        guard let partner = link(for: id)?.partner(of: id), !overrideLink else {
            let value = GainRange.snap(target)
            commit(id, gain: value)
            return value
        }
        guard isEditable(partner) else { return nil }
        let partnerGain = channels[partner.index].gain
        let delta = LinkedGainMath.allowedDelta(requested: GainRange.snap(target) - current,
                                                gains: (current, partnerGain))
        commit(id, gain: current + delta)
        commit(partner, gain: partnerGain + delta)
        return channels[id.index].gain
    }

    private func commit(_ id: ChannelID, gain: Double) {
        guard channels[id.index].gain != gain else { return }
        channels[id.index].gain = gain
        sink.send(.gain(id, gain))
    }

    func nudge(_ id: ChannelID, by delta: Double, overrideLink: Bool = false) {
        setGain(id, to: channels[id.index].gain + delta, overrideLink: overrideLink)
    }

    // MARK: Phantom, locks, names

    /// Phantom is never linked.
    func setPhantom(_ id: ChannelID, _ on: Bool) {
        guard isEditable(id) else { return }
        guard channels[id.index].phantom != on else { return }
        channels[id.index].phantom = on
        sink.send(.phantom(id, on))
    }

    /// Takes a value confirmed by the device. This is a read, so it never reaches the sink.
    func adoptConfirmed(_ id: ChannelID, gain: Double? = nil, phantom: Bool? = nil) {
        if let gain { channels[id.index].gain = gain }
        if let phantom { channels[id.index].phantom = phantom }
    }

    func toggleChannelLock(_ id: ChannelID) { channels[id.index].isLocked.toggle() }

    // MARK: Snapshots

    func setSafe(_ id: ChannelID, gain: Bool? = nil, phantom: Bool? = nil) {
        if let gain { channels[id.index].gainSafe = gain }
        if let phantom { channels[id.index].phantomSafe = phantom }
    }

    /// Stores the current gain and phantom of one box. Whole seconds keep the file round trip exact.
    func captureSnapshot(port: AES50Port, at date: Date = Date()) {
        let entries = channels.filter { $0.id.port == port }
            .map { PreampSnapshot.Entry(socket: $0.id.socket, gain: $0.gain, phantom: $0.phantom) }
        let whole = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        snapshots[port] = PreampSnapshot(port: port, capturedAt: whole, entries: entries)
    }

    func differences(port: AES50Port) -> [SnapshotDifference] {
        guard let snapshot = snapshots[port] else { return [] }
        return channels.filter { $0.id.port == port }.compactMap { channel in
            guard let saved = snapshot.entry(for: channel.id) else { return nil }
            return SnapshotDifference(id: channel.id, savedGain: saved.gain, currentGain: channel.gain,
                                      savedPhantom: saved.phantom, currentPhantom: channel.phantom)
        }
    }

    /// Restores the selected fields of the selected channels. Safes and locks are respected
    /// per field, links are ignored (each channel gets its own saved value), and unselected
    /// channels or fields are never touched. The report lists what was applied and skipped.
    @discardableResult
    func recall(port: AES50Port, selection: RecallSelection) -> RecallReport {
        guard let snapshot = snapshots[port] else { return RecallReport(outcomes: []) }
        var outcomes: [RecallOutcome] = []
        for id in selection.channels.sorted() where id.port == port {
            guard let saved = snapshot.entry(for: id) else { continue }
            let channel = channels[id.index]
            let blocked: RecallResult? = isEditable(id) ? nil : .skippedLocked
            if selection.includeGain {
                if let blocked {
                    outcomes.append(.init(id: id, field: .gain, result: blocked))
                } else if channel.gainSafe {
                    outcomes.append(.init(id: id, field: .gain, result: .skippedSafe))
                } else if channel.gain == saved.gain {
                    outcomes.append(.init(id: id, field: .gain, result: .unchanged))
                } else {
                    commit(id, gain: saved.gain)
                    outcomes.append(.init(id: id, field: .gain, result: .applied))
                }
            }
            if selection.includePhantom {
                if let blocked {
                    outcomes.append(.init(id: id, field: .phantom, result: blocked))
                } else if channel.phantomSafe {
                    outcomes.append(.init(id: id, field: .phantom, result: .skippedSafe))
                } else if channel.phantom == saved.phantom {
                    outcomes.append(.init(id: id, field: .phantom, result: .unchanged))
                } else {
                    channels[id.index].phantom = saved.phantom
                    sink.send(.phantom(id, saved.phantom))
                    outcomes.append(.init(id: id, field: .phantom, result: .applied))
                }
            }
        }
        return RecallReport(outcomes: outcomes)
    }

    // MARK: Production document

    /// Applies a reviewed name import. Returns the number of channels changed.
    @discardableResult
    func applyImport(_ preview: NameImportPreview) -> Int {
        var count = 0
        for row in preview.importable {
            guard let id = row.target else { continue }
            if !row.name.isEmpty { setName(id, String(row.name.prefix(12))) }
            if let color = row.color { setColor(id, color) }
            count += 1
        }
        return count
    }

    func setName(_ id: ChannelID, _ name: String) { channels[id.index].name = name }
    func setColor(_ id: ChannelID, _ color: ChannelColor) { channels[id.index].color = color }
    func setName(_ id: OutputID, _ name: String) { outputs[id.index].name = name }
    func setColor(_ id: OutputID, _ color: ChannelColor) { outputs[id.index].color = color }

    /// Applies pasted rows from the first input of `port`. Blank cells keep the existing value.
    @discardableResult
    func applyPaste(_ rows: [SpreadsheetPaste.Row], port: AES50Port) -> Int {
        for (offset, row) in rows.prefix(ChannelID.socketsPerBox).enumerated() {
            let id = ChannelID(port: port, socket: offset + 1)
            if let name = row.name { setName(id, name) }
            if let color = row.color { setColor(id, color) }
        }
        return min(rows.count, ChannelID.socketsPerBox)
    }

    func makeDocument() -> ProductionDocument {
        let boxes = AES50Port.allCases.map { port in
            ProductionDocument.Box(
                port: port,
                inputs: channels.filter { $0.id.port == port }
                    .map { .init(socket: $0.id.socket, name: $0.name, color: $0.color) },
                outputs: outputs.filter { $0.id.port == port }
                    .map { .init(socket: $0.id.socket, name: $0.name, color: $0.color) })
        }
        let sorted = links.sorted { $0.first < $1.first }
            .map { ProductionDocument.Link(port: $0.first.port, first: $0.first.socket, second: $0.second.socket) }
        let safes = channels.filter { $0.gainSafe || $0.phantomSafe }.map {
            ProductionDocument.Safe(port: $0.id.port, socket: $0.id.socket, gain: $0.gainSafe, phantom: $0.phantomSafe)
        }
        return ProductionDocument(boxes: boxes, links: sorted, safes: safes,
                                  snapshots: snapshots.values.sorted { $0.port < $1.port })
    }

    /// Replaces names, colors, links, safes and snapshots after validation. Gain, phantom and locks are
    /// never touched and nothing is sent to the device.
    func apply(_ document: ProductionDocument) throws {
        try document.validate()
        for box in document.boxes {
            for entry in box.inputs {
                let id = ChannelID(port: box.port, socket: entry.socket)
                channels[id.index].name = entry.name
                channels[id.index].color = entry.color
            }
            for entry in box.outputs {
                let id = OutputID(port: box.port, socket: entry.socket)
                outputs[id.index].name = entry.name
                outputs[id.index].color = entry.color
            }
        }
        for index in channels.indices {
            channels[index].gainSafe = false
            channels[index].phantomSafe = false
        }
        for safe in document.safes {
            let id = ChannelID(port: safe.port, socket: safe.socket)
            channels[id.index].gainSafe = safe.gain
            channels[id.index].phantomSafe = safe.phantom
        }
        snapshots = Dictionary(uniqueKeysWithValues: document.snapshots.map { ($0.port, $0) })
        links = document.links.compactMap {
            LinkedPair(ChannelID(port: $0.port, socket: $0.first), ChannelID(port: $0.port, socket: $0.second))
        }
    }
}
