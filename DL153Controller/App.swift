import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.confirmQuit() ? .terminateNow : .terminateCancel
    }
}

struct WindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .windowArrangement) {
            Button("Meters Window") { openWindow(id: "meters") }.keyboardShortcut("m", modifiers: [.command, .option])
        }
    }
}

@main
struct ControllerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("DL153 Preamp Control") {
            MainView(model: appDelegate.model).preferredColorScheme(.dark)
        }
        .commands {
            WindowCommands()
            CommandGroup(replacing: .newItem) {
                Button("New") { appDelegate.model.newDocument() }.keyboardShortcut("n")
                Button("Open…") { appDelegate.model.openWithPanel() }.keyboardShortcut("o")
                Menu("Open Recent") {
                    ForEach(appDelegate.model.files.recentFiles, id: \.self) { url in
                        Button(url.lastPathComponent) { appDelegate.model.open(url) }
                    }
                    Divider()
                    Button("Clear Menu") { appDelegate.model.files.clearRecents() }
                        .disabled(appDelegate.model.files.recentFiles.isEmpty)
                }
                Divider()
                Button("Save") { appDelegate.model.save() }.keyboardShortcut("s")
                Button("Save As…") { appDelegate.model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
        }
        Window("DL153 Meters", id: "meters") {
            MetersView(model: appDelegate.model)
                .frame(minWidth: 836, minHeight: 330)
                .preferredColorScheme(.dark)
        }
    }
}
