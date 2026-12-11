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
                    if let device = model.selectedDevice {
                        ExperimentsView(device: device, executor: model.executor)
                            .id(device.descriptor.id)
                    } else {
                        ContentUnavailableView("先选择设备", systemImage: "antenna.radiowaves.left.and.right", description: Text("前往设备页连接设备，或添加一台虚拟墨水屏。"))
                    }
                }
                .tabItem { Label("实验", systemImage: "waveform.path") }
                NavigationStack {
                    if let device = model.selectedDevice {
                        ConsoleView(device: device).id(device.descriptor.id)
                    } else {
                        ContentUnavailableView("尚无设备日志", systemImage: "terminal", description: Text("选择目标后，查看该设备自己的执行结果与日志。"))
                    }
                }
                .tabItem { Label("控制台", systemImage: "terminal") }
            }
            .tint(.blue)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.setForeground(false) }
                else if phase == .active { model.setForeground(true) }
            }
        }
    }
}
