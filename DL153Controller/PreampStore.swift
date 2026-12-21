import Foundation
import Observation

/// Offline simulation state. Nothing here talks to hardware or the network.
@MainActor @Observable final class PreampStore {
    private(set) var channels: [PreampChannel]
    private(set) var links: [LinkedPair]
    var isGloballyLocked = false
    var bank: BankSelection = .a

    init() {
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
            channels[id.index].gain = GainRange.snap(target)
            return channels[id.index].gain
        }
        guard isEditable(partner) else { return nil }
        let partnerGain = channels[partner.index].gain
        let delta = LinkedGainMath.allowedDelta(requested: GainRange.snap(target) - current,
                                                gains: (current, partnerGain))
        channels[id.index].gain = current + delta
        channels[partner.index].gain = partnerGain + delta
        return channels[id.index].gain
    }

    func nudge(_ id: ChannelID, by delta: Double, overrideLink: Bool = false) {
        setGain(id, to: channels[id.index].gain + delta, overrideLink: overrideLink)
    }

    // MARK: Phantom, locks, names

    /// Phantom is never linked.
    func setPhantom(_ id: ChannelID, _ on: Bool) {
        guard isEditable(id) else { return }
        channels[id.index].phantom = on
    }

    func toggleChannelLock(_ id: ChannelID) { channels[id.index].isLocked.toggle() }
}
