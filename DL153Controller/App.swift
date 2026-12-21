import SwiftUI

@main
struct ControllerApp: App {
    var body: some Scene {
        WindowGroup("DL153 Preamp Control") {
            PreampsView().preferredColorScheme(.dark)
        }
    }
}
