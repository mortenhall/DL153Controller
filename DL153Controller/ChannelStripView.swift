import SwiftUI
import AppKit

extension ChannelColor {
    var swiftUIColor: Color {
        switch self {
        case .blue: Color(red: 0.25, green: 0.6, blue: 1)
        case .cyan: Color(red: 0.3, green: 0.8, blue: 1)
        case .purple: Color(red: 0.7, green: 0.45, blue: 1)
        case .green: Color(red: 0.25, green: 0.85, blue: 0.35)
        case .yellow: Color(red: 1, green: 0.8, blue: 0.25)
        case .orange: Color(red: 1, green: 0.55, blue: 0.2)
        case .magenta: Color(red: 1, green: 0.4, blue: 0.85)
        case .red: Color(red: 1, green: 0.3, blue: 0.3)
        case .white: Color(white: 0.8)
        }
    }
}

extension MeterZone {
    var color: Color {
        switch self {
        case .green: Color(red: 0.1, green: 0.95, blue: 0.1)
        case .yellow: Color(red: 1, green: 0.95, blue: 0.05)
        case .orange: .orange
        case .red: Color(red: 1, green: 0.15, blue: 0.15)
        }
    }
}

enum MeterScale {
    private static let marks: [(db: Double, unit: Double)] =
        [(0, 0), (-6, 1), (-12, 2), (-18, 3), (-24, 4), (-36, 5), (-48, 6), (-60, 7), (-72, 8)]
    static let labels: [Double] = [0, -6, -12, -18, -24, -36, -48, -60]

    /// Fraction from the top (0 = 0 dBFS, 1 = bottom of the scale).
    static func fraction(_ dB: Double) -> Double {
        let value = min(max(dB, -72), 0)
        for (upper, lower) in zip(marks, marks.dropFirst()) where value >= lower.db {
            let t = (upper.db - value) / (upper.db - lower.db)
            return (upper.unit + t * (lower.unit - upper.unit)) / 8
        }
        return 1
    }
}

struct MeterBar: View {
    let meters: MeterSimulator
    let index: Int
    var showsPeak = false

    var body: some View {
        let level = meters.levels[index]
        let peak = meters.peaks[index]
        GeometryReader { geo in
            let height = geo.size.height
            // Each zone is drawn only where the level overlaps it.
            let bands: [(MeterZone, Double, Double)] = [
                (.green, -72, -18), (.yellow, -18, -6), (.orange, -6, -1), (.red, -1, 0)]
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.black)
                ForEach(0..<bands.count, id: \.self) { i in
                    let (zone, low, high) = bands[i]
                    if level > low {
                        let top = height * MeterScale.fraction(min(level, high))
                        let bottom = height * MeterScale.fraction(low)
                        Rectangle().fill(zone.color)
                            .frame(height: max(bottom - top, 0))
                            .offset(y: top)
                    }
                }
                if showsPeak, peak > -72 {
                    Rectangle().fill(MeterZone(dBFS: peak).color)
                        .frame(height: 2)
                        .offset(y: min(height * MeterScale.fraction(peak), height - 2))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
    }
}

struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, NSEvent.ModifierFlags) -> Void

    final class CatcherView: NSView {
        var onScroll: ((CGFloat, NSEvent.ModifierFlags) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
        override func scrollWheel(with event: NSEvent) {
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 8 : event.scrollingDeltaY
            onScroll?(dy, event.modifierFlags)
        }
    }

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.onScroll = onScroll }
}

struct GainFader: View {
    let store: PreampStore
    let id: ChannelID
    let meters: MeterSimulator
    @State private var dragStartGain: Double?
    private let thumbHeight: CGFloat = 14

    var body: some View {
        let channel = store.channel(id)
        let editable = store.isEditable(id)
        let linked = store.link(for: id) != nil
        GeometryReader { geo in
            let usable = max(geo.size.height - thumbHeight, 1)
            let fraction = (channel.gain - GainRange.minimum) / (GainRange.maximum - GainRange.minimum)
            let thumbY = (1 - fraction) * usable + thumbHeight / 2
            HStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Capsule().fill(Color(white: 0.04)).frame(width: 3).frame(maxWidth: .infinity, alignment: .center)
                    ForEach(Array(stride(from: -12, through: 60, by: 6)), id: \.self) { g in
                        let y = (1 - (Double(g) - GainRange.minimum) / 72) * usable + thumbHeight / 2
                        Rectangle().fill(.gray.opacity(0.6)).frame(width: 4, height: 1)
                            .position(x: 3, y: y)
                    }
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: linked ? [.cyan, .blue] : [Color(white: 0.9), Color(white: 0.5)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(Rectangle().fill(.black.opacity(0.5)).frame(height: 1))
                        .frame(width: 22, height: thumbHeight)
                        .opacity(editable ? 1 : 0.45)
                        .position(x: 12, y: thumbY)
                }
                .frame(width: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let start = dragStartGain ?? channel.gain
                    dragStartGain = start
                    let delta = -value.translation.height / usable * (GainRange.maximum - GainRange.minimum)
                    store.setGain(id, to: start + delta, overrideLink: NSEvent.modifierFlags.contains(.option))
                }.onEnded { _ in dragStartGain = nil })
                .overlay(ScrollCatcher { dy, flags in
                    store.nudge(id, by: Double(dy) * GainRange.step, overrideLink: flags.contains(.option))
                })

                MeterBar(meters: meters, index: id.index)
                    .frame(width: 12)
                    .padding(.vertical, thumbHeight / 2)

                ZStack(alignment: .topLeading) {
                    ForEach(MeterScale.labels, id: \.self) { db in
                        Text(db == 0 ? "-0" : String(format: "%.0f", db))
                            .font(.system(size: 8.5)).foregroundStyle(.secondary)
                            .position(x: 9, y: thumbHeight / 2 + MeterScale.fraction(db) * usable)
                    }
                }.frame(width: 16)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Gain input \(id.socket)")
        .accessibilityValue(String(format: "%+.1f dB", channel.gain))
        .accessibilityAdjustableAction { direction in
            store.nudge(id, by: direction == .increment ? GainRange.step : -GainRange.step)
        }
    }
}

struct PhantomButton: View {
    let store: PreampStore
    let id: ChannelID
    @State private var progress = 0.0
    @State private var holding = false

    var body: some View {
        let on = store.channel(id).phantom
        let editable = store.isEditable(id)
        Text("48V")
            .font(.system(size: 11, weight: .medium))
            .frame(maxWidth: .infinity).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color(red: 1, green: 0.22, blue: 0.2) : Color(white: 0.22)))
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Rectangle().fill(.white.opacity(0.6)).frame(width: geo.size.width * progress, height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(editable ? 1 : 0.5)
            .onLongPressGesture(minimumDuration: 1.0, maximumDistance: 20, perform: {
                progress = 0
                store.setPhantom(id, !on)
            }, onPressingChanged: { pressing in
                guard editable else { return }
                if pressing {
                    progress = 0
                    withAnimation(.linear(duration: 1.0)) { progress = 1 }
                } else {
                    withAnimation(.easeOut(duration: 0.15)) { progress = 0 }
                }
            })
            .help("Hold for one second to switch 48 V")
            .accessibilityLabel("Phantom power input \(id.socket)")
            .accessibilityValue(on ? "On" : "Off")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { store.setPhantom(id, !on) }
    }
}

struct ChannelStripView: View {
    let store: PreampStore
    let meters: MeterSimulator
    let id: ChannelID
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        let channel = store.channel(id)
        let linked = store.link(for: id) != nil
        let editable = store.isEditable(id)
        let peak = meters.peaks[id.index]
        VStack(spacing: 4) {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Text(String(format: "%02d", id.socket)).font(.system(size: 14, weight: .medium))
                    if channel.isLocked { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(.orange) }
                }
                Text(channel.name).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.7)
            }
            Capsule().fill(channel.color.swiftUIColor).frame(height: 3)
            PhantomButton(store: store, id: id)
            Capsule()
                .fill(meters.clipped[id.index] ? MeterZone.red.color : MeterZone(dBFS: peak).color.opacity(peak > -60 ? 1 : 0.3))
                .frame(width: 14, height: 3)
            Text(peak <= -72 ? "—" : String(format: "%.1f", peak))
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            GainFader(store: store, id: id, meters: meters)
                .frame(minHeight: 90)
            TextField("", text: $text)
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(.system(size: 14, weight: .medium)).monospacedDigit()
                .focused($editing)
                .disabled(!editable)
                .onAppear { text = format(channel.gain) }
                .onChange(of: channel.gain) { _, new in if !editing { text = format(new) } }
                .onChange(of: editing) { _, now in if !now { text = format(store.channel(id).gain) } }
                .onSubmit {
                    if let value = Double(text.replacingOccurrences(of: ",", with: ".")) {
                        store.setGain(id, to: value, overrideLink: NSEvent.modifierFlags.contains(.option))
                    }
                    text = format(store.channel(id).gain)
                }
                .accessibilityLabel("Gain value input \(id.socket)")
            HStack(spacing: 3) {
                stepButton("minus", -GainRange.step)
                stepButton("plus", GainRange.step)
            }
        }
        .padding(.horizontal, 2).padding(.top, 6).padding(.bottom, 26)
        .background(linked ? Color.blue.opacity(0.14) : .clear)
        .contextMenu {
            Button(channel.isLocked ? "Unlock channel" : "Lock channel") { store.toggleChannelLock(id) }
        }
    }

    private func format(_ gain: Double) -> String { String(format: "%+.1f", gain) }

    private func stepButton(_ symbol: String, _ delta: Double) -> some View {
        Button {
            store.nudge(id, by: delta, overrideLink: NSEvent.modifierFlags.contains(.option))
        } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).frame(maxWidth: .infinity).frame(height: 20)
        }
        .buttonStyle(.bordered)
        .disabled(!store.isEditable(id))
        .accessibilityLabel(delta > 0 ? "Increase gain input \(id.socket)" : "Decrease gain input \(id.socket)")
    }
}
