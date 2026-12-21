import SwiftUI
import AppKit

struct PreampsView: View {
    @State private var store = PreampStore()
    @State private var meters = MeterSimulator()

    init(previewSeed: Bool = false) {
        guard previewSeed else { return }
        let sim = MeterSimulator()
        for _ in 0..<40 { sim.advance(by: 0.05, gains: PreampStore().channels.map(\.gain)) }
        _meters = State(initialValue: sim)
    }
    @State private var showSettings = false
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 0) {
                ForEach(store.bank.ports, id: \.self) { port in
                    row(port)
                    if port != store.bank.ports.last { Divider() }
                }
            }
            .background(Color(white: 0.09))
            Divider()
            footer
        }
        .background(Color(white: 0.13))
        .frame(minWidth: 836, minHeight: store.bank == .both ? 780 : 470)
        .background(WindowLevelSetter(floating: alwaysOnTop))
        .task {
            let clock = ContinuousClock()
            var last = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                let now = clock.now
                let dt = (now - last).components.seconds.asDouble + (now - last).components.attoseconds.asDouble * 1e-18
                last = now
                meters.advance(by: dt, gains: store.channels.map(\.gain))
            }
        }
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                Circle().fill(.orange).frame(width: 12, height: 12)
                Text("Offline simulator").font(.system(size: 13, weight: .medium))
                Text("•").foregroundStyle(.secondary)
                Text("48 kHz").font(.system(size: 13))
                Spacer()
                Button("Reset Peaks") { meters.resetPeaks() }
                Button {
                    store.isGloballyLocked.toggle()
                } label: {
                    Label(store.isGloballyLocked ? "Locked" : "Lock",
                          systemImage: store.isGloballyLocked ? "lock.fill" : "lock.open")
                }
                .tint(store.isGloballyLocked ? .orange : nil)
                Button { showSettings.toggle() } label: { Image(systemName: "gearshape").font(.title3) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Settings")
                    .popover(isPresented: $showSettings) {
                        Toggle("Always on top", isOn: $alwaysOnTop).padding()
                    }
            }
            Picker("Stagebox", selection: $store.bank) {
                ForEach(BankSelection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(white: 0.13))
    }

    private func row(_ port: AES50Port) -> some View {
        let ids = ChannelID.all.filter { $0.port == port }
        return HStack(spacing: 0) {
            ForEach(ids, id: \.self) { id in
                ChannelStripView(store: store, meters: meters, id: id)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { Divider() }
            }
        }
        .overlay(alignment: .bottom) { linkRow(ids) }
        .padding(.bottom, 0)
    }

    /// Link controls straddle the boundary between adjacent strips.
    private func linkRow(_ ids: [ChannelID]) -> some View {
        HStack(spacing: 0) {
            ForEach(ids, id: \.self) { id in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 22)
                    .overlay(alignment: .trailing) {
                        if id.socket < ChannelID.socketsPerBox { linkButton(id).offset(x: 13) }
                    }
            }
        }
        .padding(.bottom, 3)
    }

    @ViewBuilder private func linkButton(_ id: ChannelID) -> some View {
        let linked = store.link(for: id)?.contains(ChannelID(port: id.port, socket: id.socket + 1)) == true
        Button { store.toggleLink(after: id) } label: {
            Image(systemName: "link")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 18)
                .background(Capsule().fill(linked ? Color.blue : Color(white: 0.2)))
                .foregroundStyle(linked ? .white : .secondary)
        }
        .buttonStyle(.plain)
        .opacity(linked || store.canToggleLink(after: id) ? 1 : 0.25)
        .disabled(!linked && !store.canToggleLink(after: id))
        .help(linked ? "Unlink inputs (gains unchanged)" : "Link inputs (gains unchanged)")
        .accessibilityLabel(linked ? "Unlink inputs \(id.socket) and \(id.socket + 1)" : "Link inputs \(id.socket) and \(id.socket + 1)")
    }

    private var footer: some View {
        HStack {
            let ports = store.bank.ports
            Text(ports.count == 2 ? "AES50 A + B  •  Inputs 1–32"
                 : "AES50 \(ports[0].label)  •  Inputs \(ports[0] == .a ? "1–16" : "17–32")")
            Spacer()
            Label("Drag to adjust one channel", systemImage: "option")
            Spacer()
            Text("Peak dBFS")
            Text("Gain dB")
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Color(white: 0.13))
    }
}

private extension Int64 { var asDouble: Double { Double(self) } }

struct WindowLevelSetter: NSViewRepresentable {
    let floating: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.level = floating ? .floating : .normal }
    }
}
