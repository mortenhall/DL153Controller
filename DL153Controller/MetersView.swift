import SwiftUI

/// Read-only meters for both boxes: 16 inputs and 8 outputs per box.
struct MetersView: View {
    @Bindable var model: AppModel
    @State private var showSettings = false

    private var meters: MeterSimulator { model.meters }
    private var store: PreampStore { model.store }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 10) {
                ForEach(visiblePorts, id: \.self) { box($0) }
            }
            .padding(10)
            .background(Color(white: 0.09))
            Divider()
            footer
        }
        .background(Color(white: 0.13))
    }

    private var visiblePorts: [AES50Port] { model.expandedPort.map { [$0] } ?? AES50Port.allCases }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(.orange).frame(width: 12, height: 12)
            Text("Offline simulator").font(.system(size: 13, weight: .medium))
            Text("•").foregroundStyle(.secondary)
            Text("48 kHz").font(.system(size: 13))
            Spacer()
            Button("Reset Peaks") { meters.resetPeaks() }
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape").font(.title3) }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .popover(isPresented: $showSettings) { SettingsPopover() }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func box(_ port: AES50Port) -> some View {
        VStack(spacing: 0) {
            Button {
                model.expandedPort = model.expandedPort == port ? nil : port
            } label: {
                HStack {
                    Text("DL153 \(port.label) · AES50 \(port.label)").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: model.expandedPort == port
                          ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.expandedPort == port ? "Show both boxes" : "Show only this box")
            .background(Color(white: 0.16))
            WeightedRow(weights: [2, 1]) {
                group("INPUTS", showScale: true) {
                    ForEach(ChannelID.all.filter { $0.port == port }, id: \.self) { id in
                        MeterColumn(meters: meters, index: id.index, number: id.socket, name: store.channel(id).name)
                    }
                }
                group("OUTPUTS", showScale: false) {
                    ForEach(OutputID.all.filter { $0.port == port }, id: \.self) { id in
                        MeterColumn(meters: meters, index: MeterSimulator.index(of: id), number: id.socket,
                                    name: store.outputs[id.index].name)
                    }
                }
                .overlay(alignment: .leading) { Rectangle().fill(Color(white: 0.25)).frame(width: 1) }
            }
            .background(Color(white: 0.11))
        }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(white: 0.25)))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    private func group<Content: View>(_ title: String, showScale: Bool,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12, weight: .bold)).padding(.leading, showScale ? 34 : 6)
            HStack(spacing: 0) {
                if showScale { MeterScaleLabels().frame(width: 30).padding(.top, 14).padding(.bottom, 30) }
                content()
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 4)
    }

    private var footer: some View {
        HStack {
            Text("32 inputs  /  16 outputs")
            Spacer()
            Text("Click a meter to reset its peak").foregroundStyle(.tertiary)
            Spacer()
            Menu {
                ForEach(PeakHold.allCases, id: \.self) { hold in
                    Button { model.setPeakHold(hold) } label: {
                        Text(model.peakHold == hold ? "✓ \(hold.rawValue)" : hold.rawValue)
                    }
                }
            } label: {
                Text("Peak hold \(model.peakHold.rawValue)")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Text("•")
            Text("dBFS")
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }
}

private struct MeterScaleLabels: View {
    var body: some View {
        GeometryReader { geo in
            ForEach(MeterScale.labels, id: \.self) { db in
                Text(db == 0 ? "0" : String(Int(db)))
                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: geo.size.width, alignment: .trailing)
                    .position(x: geo.size.width / 2, y: geo.size.height * MeterScale.fraction(db))
            }
        }
    }
}

struct MeterColumn: View {
    let meters: MeterSimulator
    let index: Int
    let number: Int
    let name: String

    var body: some View {
        let known = meters.known[index]
        let peak = meters.peaks[index]
        VStack(spacing: 3) {
            Text(!known ? "—" : peak <= MeterSimulator.floor ? "-∞" : String(format: "%.1f", peak))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Rectangle()
                .fill(meters.clipped[index] ? MeterZone.red.color : Color(white: 0.25))
                .frame(width: 14, height: 3)
            ZStack {
                MeterBar(meters: meters, index: index, showsPeak: true)
                    .opacity(known ? 1 : 0)
                if !known { Rectangle().fill(Color(white: 0.2)) }
            }
            .frame(minWidth: 10, maxWidth: 22, minHeight: 100)
            VStack(spacing: 0) {
                Text(String(format: "%02d", number)).font(.system(size: 12))
                Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .frame(height: 26)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { meters.resetPeak(at: index) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number) \(name)")
        .accessibilityValue(!known ? "No reading" : peak <= MeterSimulator.floor ? "Silent" : String(format: "Peak %.1f dBFS", peak))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Resets this peak")
    }
}

/// Lays out children side by side with widths in proportion to `weights`.
private struct WeightedRow: Layout {
    let weights: [CGFloat]

    private func widths(_ total: CGFloat) -> [CGFloat] {
        let sum = weights.reduce(0, +)
        return weights.map { total * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 600
        let height = zip(subviews, widths(total)).map {
            $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height
        }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}
