import SwiftUI
import LabCore

@main
struct PocketLabApp: App {
    @State private var model = LabAppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { DeviceView(model: model) }
                    .tabItem { Label("设备", systemImage: "iphone.radiowaves.left.and.right") }
                NavigationStack {
                    if let session = model.session {
                        ExperimentsView(session: session, mock: model.mock)
                            .id(ObjectIdentifier(session))
                    } else {
                        ContentUnavailableView("先选择设备", systemImage: "antenna.radiowaves.left.and.right", description: Text("前往设备页，选择真实蓝牙设备或模拟设备。"))
                    }
                }
                .tabItem { Label("实验", systemImage: "waveform.path") }
                NavigationStack {
                    if let session = model.session {
                        ConsoleView(session: session, isMock: model.mock != nil)
                            .id(ObjectIdentifier(session))
                    } else {
                        ContentUnavailableView("尚无通信日志", systemImage: "terminal", description: Text("在设备页选择模式后，日志会记录每次连接与通信。"))
                    }
                }
                .tabItem { Label("控制台", systemImage: "terminal") }
            }
            .tint(.blue)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.session?.setForeground(false) }
                else if phase == .active { model.session?.setForeground(true) }
            }
        }
    }
}
