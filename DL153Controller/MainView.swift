import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        Group {
            switch model.tab {
            case .preamps: PreampsView(store: model.store, meters: model.meters)
            case .meters: MetersView(model: model)
            case .ioSetup: IOSetupView(model: model)
            }
        }
        .frame(minWidth: 836, minHeight: minHeight)
        .background(WindowLevelSetter(floating: alwaysOnTop))
        .task { await model.runSimulation() }
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $model.tab) {
                    ForEach(AppTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300)
            }
        }
    }

    private var minHeight: CGFloat {
        switch model.tab {
        case .preamps: model.store.bank == .both ? 780 : 470
        case .meters: model.expandedPort == nil ? 560 : 330
        case .ioSetup: 560
        }
    }
}

struct SettingsPopover: View {
    @AppStorage("alwaysOnTop") private var alwaysOnTop = false
    var body: some View { Toggle("Always on top", isOn: $alwaysOnTop).padding() }
}
