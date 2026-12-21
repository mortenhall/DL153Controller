import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.confirmQuit() ? .terminateNow : .terminateCancel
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
    }
}
