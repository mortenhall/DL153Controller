import SwiftUI

/// Compare the saved snapshot with current values, choose what to recall, and set safes.
struct SnapshotRecallSheet: View {
    @Bindable var store: PreampStore
    let port: AES50Port
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<ChannelID> = []
    @State private var includeGain = true
    @State private var includePhantom = false
    @State private var confirming = false
    @State private var report: RecallReport?

    var body: some View {
        let rows = store.differences(port: port)
        VStack(spacing: 0) {
            header
            Divider()
            columnHeader
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { row in line(row) }
                }
            }
            Divider()
            footer(rows)
        }
        .frame(width: 640, height: 560)
        .background(Color(white: 0.13))
        .onAppear { selected = Set(rows.filter(\.differs).map(\.id)) }
        .confirmationDialog("Recall \(summary) on DL153 \(port.label)?", isPresented: $confirming) {
            Button("Recall") { report = store.recall(port: port, selection: selection) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(includePhantom ? "48 V changes affect connected microphones and equipment." : "Gain changes take effect immediately.")
        }
        .alert(reportTitle, isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            Button("OK") { dismiss() }
        } message: {
            Text(reportMessage)
        }
    }

    private var selection: RecallSelection {
        RecallSelection(channels: selected, includeGain: includeGain, includePhantom: includePhantom)
    }

    private var summary: String {
        let fields = [includeGain ? "gain" : nil, includePhantom ? "48 V" : nil].compactMap { $0 }.joined(separator: " and ")
        return "\(fields) for \(selected.count) channel\(selected.count == 1 ? "" : "s")"
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recall snapshot — DL153 \(port.label)").font(.headline)
                if let date = store.snapshots[port]?.capturedAt {
                    Text("Captured \(date.formatted(date: .abbreviated, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Gain", isOn: $includeGain).toggleStyle(.checkbox)
            Toggle("48 V", isOn: $includePhantom).toggleStyle(.checkbox)
        }
        .padding(12)
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            Text("").frame(width: 28)
            Text("#").frame(width: 30, alignment: .leading)
            Text("Name").frame(maxWidth: .infinity, alignment: .leading)
            Text("Gain saved → now").frame(width: 130, alignment: .trailing)
            Text("48 V saved → now").frame(width: 120, alignment: .trailing)
            Text("Gain safe").frame(width: 70)
            Text("48 V safe").frame(width: 70)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }

    private func line(_ row: SnapshotDifference) -> some View {
        let channel = store.channel(row.id)
        return HStack(spacing: 0) {
            Toggle("", isOn: Binding(
                get: { selected.contains(row.id) },
                set: { if $0 { selected.insert(row.id) } else { selected.remove(row.id) } }))
                .toggleStyle(.checkbox).labelsHidden().frame(width: 28)
                .accessibilityLabel("Select input \(row.id.socket)")
            Text(String(format: "%02d", row.id.socket)).frame(width: 30, alignment: .leading)
            Text(channel.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%+.1f → %+.1f", row.savedGain, row.currentGain))
                .monospacedDigit().foregroundStyle(row.gainDiffers ? Color.orange : .secondary)
                .frame(width: 130, alignment: .trailing)
            Text("\(row.savedPhantom ? "On" : "Off") → \(row.currentPhantom ? "On" : "Off")")
                .foregroundStyle(row.phantomDiffers ? Color.orange : .secondary)
                .frame(width: 120, alignment: .trailing)
            Toggle("", isOn: Binding(get: { channel.gainSafe }, set: { store.setSafe(row.id, gain: $0) }))
                .toggleStyle(.checkbox).labelsHidden().frame(width: 70)
                .accessibilityLabel("Gain safe input \(row.id.socket)")
            Toggle("", isOn: Binding(get: { channel.phantomSafe }, set: { store.setSafe(row.id, phantom: $0) }))
                .toggleStyle(.checkbox).labelsHidden().frame(width: 70)
                .accessibilityLabel("48 V safe input \(row.id.socket)")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).frame(height: 24)
        .background(row.differs ? Color.orange.opacity(0.06) : .clear)
    }

    private func footer(_ rows: [SnapshotDifference]) -> some View {
        HStack {
            Button("Select differing") { selected = Set(rows.filter(\.differs).map(\.id)) }
            Button("Select all") { selected = Set(rows.map(\.id)) }
            Button("Select none") { selected = [] }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Recall…") { confirming = true }
                .disabled(selected.isEmpty || !(includeGain || includePhantom))
        }
        .padding(12)
    }

    private var reportTitle: String {
        guard let report else { return "" }
        return report.isPartial ? "Recall partly completed" : "Recall completed"
    }

    private var reportMessage: String {
        guard let report else { return "" }
        var lines = ["Applied: \(report.appliedCount)", "Already matching: \(report.count(.unchanged))"]
        let safe = report.count(.skippedSafe), locked = report.count(.skippedLocked)
        if safe > 0 { lines.append("Skipped (safe): \(safe)") }
        if locked > 0 { lines.append("Skipped (locked): \(locked)") }
        return lines.joined(separator: "\n")
    }
}
