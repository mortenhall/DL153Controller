import SwiftUI
import AppKit

struct IOSetupView: View {
    let model: AppModel
    @State private var port: AES50Port = .a
    @State private var showSettings = false
    @State private var showRecall = false
    @State private var showImport = false

    private var store: PreampStore { model.store }
    private var files: ProductionFileController { model.files }

    var body: some View {
        VStack(spacing: 0) {
            statusRow
            Divider()
            fileRow
            Divider()
            HStack(alignment: .top, spacing: 14) {
                inputsPanel
                VStack(spacing: 14) {
                    outputsPanel
                    snapshotPanel
                }
                .frame(width: 330)
            }
            .padding(14)
            Divider()
            footer
        }
        .background(Color(white: 0.13))
        .sheet(isPresented: $showImport) { NameImportSheet(model: model) }
        .sheet(isPresented: $showRecall) { SnapshotRecallSheet(store: store, port: port) }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            ConnectionStatusLabel(model: model)
            Spacer()
            Button { showSettings.toggle() } label: { Image(systemName: "gearshape").font(.title3) }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .popover(isPresented: $showSettings) { SettingsPopover(model: model) }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var fileRow: some View {
        HStack(spacing: 8) {
            Picker("Stagebox", selection: $port) {
                Text("DL153 A").tag(AES50Port.a)
                Text("DL153 B").tag(AES50Port.b)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            Spacer()
            Button("Import from X32…") { showImport = true }
                .disabled(model.link != .live)
                .help("Preview names and colors read from the mixer")
            Image(systemName: "doc")
            Text(files.displayName).font(.system(size: 13, weight: .medium))
            Button("Open…") { model.openWithPanel() }
            Button("Save") { model.save() }
            Button("Save As…") { model.saveAs() }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: Panels

    private func panel<Content: View, Accessory: View>(
        _ title: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() },
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 17, weight: .semibold))
                Spacer()
                accessory()
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            content()
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.1)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(white: 0.28)))
    }

    private func columnHeader(_ titles: [(String, CGFloat?)]) -> some View {
        HStack(spacing: 8) {
            ForEach(titles.indices, id: \.self) { i in
                Text(titles[i].0).font(.system(size: 12)).frame(width: titles[i].1)
                    .frame(maxWidth: titles[i].1 == nil ? .infinity : nil, alignment: titles[i].1 == nil ? .leading : .center)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }

    private var inputsPanel: some View {
        panel("Inputs", accessory: {
            Button { model.pasteNames(port: port) } label: { Label("Paste names", systemImage: "doc.on.clipboard") }
                .help("Paste names (and optional color names) from a spreadsheet column, starting at input 01")
        }) {
            columnHeader([("#", 28), ("Name", nil), ("Color", 56), ("Link", 36)])
            Divider()
            ForEach(1...ChannelID.socketsPerBox, id: \.self) { socket in
                inputRow(ChannelID(port: port, socket: socket))
                Divider().opacity(0.4)
            }
            Spacer(minLength: 0)
        }
    }

    private func inputRow(_ id: ChannelID) -> some View {
        let channel = store.channel(id)
        let pair = store.link(for: id)
        return HStack(spacing: 8) {
            Text(String(format: "%02d", id.socket)).frame(width: 28)
            nameField(channel.name, label: "Name input \(id.socket)") { store.setName(id, $0) }
            ColorMenu(color: channel.color, label: "Color input \(id.socket)") { store.setColor(id, $0) }
                .frame(width: 56)
            Button {
                store.toggleLink(after: pair?.first ?? id)
            } label: {
                if pair != nil {
                    Image(systemName: "link").foregroundStyle(.blue)
                } else {
                    Text("–").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain).frame(width: 36)
            .disabled(pair == nil && !store.canToggleLink(after: id))
            .help(pair == nil ? "Link with next input (gains unchanged)" : "Unlink (gains unchanged)")
            .accessibilityLabel(pair == nil ? "Link input \(id.socket) with next" : "Unlink input \(id.socket)")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).frame(height: 24)
    }

    private var outputsPanel: some View {
        panel("Outputs") {
            columnHeader([("#", 28), ("Name", nil), ("Color", 56)])
            Divider()
            ForEach(1...OutputID.socketsPerBox, id: \.self) { socket in
                let id = OutputID(port: port, socket: socket)
                let output = store.outputs[id.index]
                HStack(spacing: 8) {
                    Text(String(format: "%02d", socket)).frame(width: 28)
                    nameField(output.name, label: "Name output \(socket)") { store.setName(id, $0) }
                    ColorMenu(color: output.color, label: "Color output \(socket)") { store.setColor(id, $0) }
                        .frame(width: 56)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12).frame(height: 24)
                Divider().opacity(0.4)
            }
        }
    }

    private var snapshotPanel: some View {
        panel("Preamp snapshot") {
            VStack(spacing: 10) {
                Text("Gain and 48 V  •  DL153 \(port.label)").frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Button("Capture") { capture() }.frame(maxWidth: .infinity)
                    Button("Recall…") { showRecall = true }.frame(maxWidth: .infinity)
                        .disabled(store.snapshots[port] == nil)
                }
                if let date = store.snapshots[port]?.capturedAt {
                    Text("Saved \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text("Opening a setup leaves preamps unchanged.")
                    .italic().font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    private func capture() {
        if store.snapshots[port] != nil {
            let alert = NSAlert()
            alert.messageText = "Replace the saved snapshot for DL153 \(port.label)?"
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        store.captureSnapshot(port: port)
    }

    private func nameField(_ name: String, label: String, set: @escaping (String) -> Void) -> some View {
        TextField("", text: Binding(get: { name }, set: set))
            .textFieldStyle(.plain)
            .padding(.horizontal, 6).frame(height: 20)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(white: 0.4)))
            .accessibilityLabel(label)
    }

    private var footer: some View {
        HStack {
            Text("AES50 \(port.label)  •  \(ChannelID.socketsPerBox) inputs / \(OutputID.socketsPerBox) outputs")
            Spacer()
            if files.fileURL == nil {
                Label("Not saved", systemImage: "circle.dashed")
            } else if files.isDirty {
                Label("Unsaved changes", systemImage: "circle.fill").foregroundStyle(.orange)
            } else {
                Label("Saved", systemImage: "checkmark").foregroundStyle(.green)
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }
}

struct ColorMenu: View {
    let color: ChannelColor
    let label: String
    let onChange: (ChannelColor) -> Void

    var body: some View {
        Menu {
            ForEach(ChannelColor.allCases, id: \.self) { option in
                Button { onChange(option) } label: {
                    Label(option.rawValue.capitalized, systemImage: option == color ? "checkmark" : "")
                }
            }
        } label: {
            Capsule().fill(color.swiftUIColor).frame(width: 40, height: 14)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .accessibilityLabel(label)
        .accessibilityValue(color.rawValue)
    }
}
