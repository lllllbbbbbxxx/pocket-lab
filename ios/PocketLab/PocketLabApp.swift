import SwiftUI
import LabCore

@main
struct PocketLabApp: App {
    @State private var model = LabAppModel()
    @Environment(\.scenePhase) private var scenePhase

    private enum Tab { case devices, experiments, creations, console }
    @State private var selectedTab = Tab.devices

    private func chooseTarget(_ title: String, _ hint: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text(hint)
        } actions: {
            Button("选择设备") { selectedTab = .devices }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("goToDevices")
        }
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                NavigationStack { DeviceView(model: model) }
                    .tabItem { Label("设备", systemImage: "iphone.radiowaves.left.and.right") }
                    .tag(Tab.devices)
                NavigationStack {
                    if let device = model.selectedDevice {
                        ExperimentsView(device: device, executor: model.executor, creationRunner: model.creationRunner)
                            .id(device.descriptor.id)
                    } else {
                        chooseTarget("先选择实验设备", "连接硬件或使用模拟设备，试试屏幕、按键和运动采集。")
                    }
                }
                .tabItem { Label("实验", systemImage: "waveform.path") }
                .tag(Tab.experiments)
                NavigationStack {
                    if let device = model.selectedDevice {
                        CreationsView(device: device, model: model)
                            .id(device.descriptor.id)
                    } else {
                        chooseTarget("选择作品的目标", "根据设备支持的功能组合触发条件和动作。")
                    }
                }
                .tabItem { Label("作品", systemImage: "square.stack.3d.up") }
                .tag(Tab.creations)
                NavigationStack {
                    if let device = model.selectedDevice {
                        ConsoleView(device: device).id(device.descriptor.id)
                    } else {
                        chooseTarget("还没有设备日志", "选择设备后，在这里查看连接和执行记录。")
                    }
                }
                .tabItem { Label("控制台", systemImage: "terminal") }
                .tag(Tab.console)
            }
            .tint(.blue)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.setForeground(false) }
                else if phase == .active { model.setForeground(true) }
            }
        }
    }
}
