import SwiftUI

/// Connection state, shared by every header. "Connected" only means the mixer answers; it says
/// nothing about stagebox health.
struct ConnectionStatusLabel: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 12, height: 12)
            Text(model.statusText).font(.system(size: 13, weight: .medium))
            Text("•").foregroundStyle(.secondary)
            Text(model.isLive ? "Clock —" : "48 kHz").font(.system(size: 13))
        }
    }

    private var color: Color {
        switch model.link {
        case .offline: .orange
        case .connecting: .yellow
        case .live: .green
        case .noResponse, .stale: .red
        }
    }
}

struct SettingsPopover: View {
    @Bindable var model: AppModel
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Always on top", isOn: $alwaysOnTop)
            Divider()
            Text("X32 Core (read-only)").font(.headline)
            HStack {
                TextField("IP address", text: $model.host)
                    .textFieldStyle(.roundedBorder).frame(width: 150)
                    .disabled(model.isLive)
                if model.isLive {
                    Button("Disconnect") { model.disconnect() }
                } else {
                    Button("Connect") { model.connect() }.disabled(model.host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack {
                Button(model.isScanning ? "Searching…" : "Discover") { Task { await model.scan() } }
                    .disabled(model.isScanning || model.isLive)
                ForEach(model.discovered, id: \.address) { info in
                    Button("\(info.name) \(info.address)") { model.host = info.address }
                }
            }
            if let error = model.connectionError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Divider()
            health
            Text("Connecting only reads. Nothing is written to the mixer or stagebox, and local edits are disabled while connected.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 330)
    }

    private var health: some View {
        let r = model.readings
        return VStack(alignment: .leading, spacing: 3) {
            row("Mixer", r.info.map { "\($0.model) \($0.firmware)" } ?? "—")
            row("Clock", "Unknown")
            row("AES50 state", r.aes50State.map { "Reported \($0) (meaning unverified)" } ?? "—")
            row("AES50 A", r.aes50Ports[.a].map { "Reported \($0) (meaning unverified)" } ?? "—")
            row("AES50 B", r.aes50Ports[.b].map { "Reported \($0) (meaning unverified)" } ?? "—")
        }
        .font(.system(size: 12))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(value)
        }
    }
}

/// Reviewed import of mixer names and colors. Ambiguous and blank rows are never applied.
struct NameImportSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var preview: NameImportPreview?

    var body: some View {
        let preview = preview ?? model.importPreview()
        VStack(alignment: .leading, spacing: 10) {
            Text("Import names and colors from X32").font(.headline)
            Text("\(preview.importable.count) ready · \(preview.ambiguousCount) ambiguous · blanks and non-DL153 sources are skipped")
                .font(.caption).foregroundStyle(.secondary)
            List(preview.rows) { row in
                HStack {
                    Text("Ch \(row.mixerChannel)").frame(width: 44, alignment: .leading)
                    Text(row.target.map { "\($0.port.label)\($0.socket)" } ?? "—").frame(width: 36, alignment: .leading)
                    Text(row.name.isEmpty ? "—" : row.name).frame(width: 110, alignment: .leading)
                    Text(row.color?.rawValue ?? "—").frame(width: 70, alignment: .leading)
                    Text(label(row.status)).foregroundStyle(row.status == .ready ? Color.primary : .secondary)
                }
                .font(.system(size: 12))
            }
            .frame(height: 340)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Import") {
                    model.store.applyImport(preview)
                    dismiss()
                }
                .disabled(preview.importable.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560)
        .onAppear { self.preview = model.importPreview() }
    }

    private func label(_ status: NameImportPreview.Status) -> String {
        switch status {
        case .ready: "Ready"
        case .skippedBlank: "Blank, skipped"
        case .skippedNotOnStagebox: "Not on DL153, skipped"
        case .ambiguous(let reason): "Ambiguous: \(reason)"
        }
    }
}
