import SwiftUI

@main
struct ControllerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("DL153 Preamp Control") {
            MainView(model: model).preferredColorScheme(.dark)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New") { model.newDocument() }.keyboardShortcut("n")
                Button("Open…") { model.openWithPanel() }.keyboardShortcut("o")
                Menu("Open Recent") {
                    ForEach(model.files.recentFiles, id: \.self) { url in
                        Button(url.lastPathComponent) { model.open(url) }
                    }
                    Divider()
                    Button("Clear Menu") { model.files.clearRecents() }
                        .disabled(model.files.recentFiles.isEmpty)
                }
                Divider()
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
        }
    }
}
