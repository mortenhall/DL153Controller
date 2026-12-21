import Foundation
import Observation

/// Offline simulation state. Nothing here talks to hardware or the network.
@MainActor @Observable final class PreampStore {
    private(set) var channels: [PreampChannel]
    private(set) var outputs: [OutputChannel]
    private(set) var links: [LinkedPair]
    /// Where outbound changes go. Offline simulation only.
    @ObservationIgnored let sink: any DeviceCommandSink
    var isGloballyLocked = false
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

    func isEditable(_ id: ChannelID) -> Bool { !isGloballyLocked && !channels[id.index].isLocked }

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

    func toggleChannelLock(_ id: ChannelID) { channels[id.index].isLocked.toggle() }

    // MARK: Production document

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
        return ProductionDocument(boxes: boxes, links: sorted)
    }

    /// Replaces names, colors and links after validation. Gain, phantom and locks are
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
        links = document.links.compactMap {
            LinkedPair(ChannelID(port: $0.port, socket: $0.first), ChannelID(port: $0.port, socket: $0.second))
        }
    }
}
