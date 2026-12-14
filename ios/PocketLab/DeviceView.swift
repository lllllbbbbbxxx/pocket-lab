import SwiftUI
import LabCore

struct DeviceView: View {
    let model: LabAppModel

    @State private var showingDetails = false

    var body: some View {
        VStack(spacing: 0) {
            if let device = model.selectedDevice { TargetSummary(device: device) }
            List {
                if let device = model.selectedDevice {
                    connectionSection(device)
                    registeredDevicesSection
                }
                if model.discoveryMode != .mock, let recent = model.recentDevice,
                   !model.devices.contains(where: { $0.descriptor.id == recent.id }),
                   !model.discoveredDevices.contains(where: { $0.id == recent.id }) {
                    Section("上次连接") {
                        Button { model.connectDiscovered(recent) } label: {
                            option("\(recent.name) · \(recent.id.uuidString.suffix(4))",
                                   "尝试重新连接 · 尚未确认在线", icon: "arrow.clockwise", tint: .blue)
                        }
                        .accessibilityIdentifier("connectRecent")
                    }
                }
                if model.discoveryMode != nil {
                    discoverySection
                } else {
                    addDeviceSections
                }
                if let error = model.discoveryError {
                    Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("connectionError") }
                }
            }
            .clipped()
        }
        .navigationTitle(model.selectedDevice == nil ? "Pocket Lab" : "设备")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingDetails) {
            if let device = model.selectedDevice {
                List { deviceDetails(device) }
                    .navigationTitle(device.descriptor.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    @ViewBuilder
    private var addDeviceSections: some View {
        if model.selectedDevice == nil {
            welcome
        } else {
            Section("添加设备") {
                Button(action: findBluetooth) {
                    Label("扫描蓝牙设备", systemImage: "antenna.radiowaves.left.and.right")
                }.accessibilityIdentifier("chooseReal")
            }
        }
        Section("模拟设备") {
            Button(action: model.chooseMock) {
                option("模拟 StickS3", "试用彩屏、按键和运动采集", icon: "cpu", tint: .indigo)
            }
            .accessibilityIdentifier("chooseMock")
            Button(action: model.addMockEInk) {
                option("添加虚拟墨水屏", "体验黑白文字与延迟刷新", icon: "rectangle.portrait", tint: .teal)
            }
            .accessibilityIdentifier("addMockEInk")
        }
    }

    private func findBluetooth() {
        model.chooseBluetooth()
        model.scan()
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "iphone")
                Image(systemName: "wave.3.right").font(.title2).foregroundStyle(.blue)
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(Color.indigo.gradient)
                        .frame(width: 72, height: 49)
                    HStack(spacing: 10) {
                        ForEach(0..<2, id: \.self) { _ in
                            Capsule().fill(.white).frame(width: 6, height: 13)
                        }
                    }
                }
            }
            .font(.system(size: 54, weight: .medium))
            .padding(.vertical, 14)
            .accessibilityHidden(true)
            Text("连接你的设备").font(.title2.bold())
            Text("打开设备电源，靠近手机。").foregroundStyle(.secondary).font(.subheadline)
            Button(action: findBluetooth) {
                Label("扫描蓝牙设备", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .padding(.top, 10)
            .accessibilityIdentifier("chooseReal")
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 14)
    }

    private func option(_ title: String, _ detail: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            LabSymbol(name: icon, color: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(Color.primary)
                Text(detail).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            Spacer()
            Image(systemName: "plus.circle").accessibilityHidden(true)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    private var discoverySection: some View {
        Section(model.discoveryName) {
            if model.discoveryState == .scanning {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("扫描中…").foregroundStyle(.secondary)
                    Spacer()
                    Button("停止扫描", action: model.stopScan).accessibilityIdentifier("stopScan")
                }
            } else {
                if let hint = model.scanHint {
                    Text(hint).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("emptyScanHint")
                }
                Button(model.scanHint == nil ? "扫描设备" : "重新扫描", action: model.scan)
                    .accessibilityIdentifier("scan")
            }
            ForEach(model.discoveredDevices) { descriptor in
                Button { model.connectDiscovered(descriptor) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(descriptor.name)
                        Text(discoveryDetail(descriptor))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 40)
                }
                .accessibilityIdentifier("connectDevice")
            }
            Button("返回设备列表", action: model.finishDiscovery)
                .accessibilityIdentifier("cancelDiscovery")
        }
    }

    private func discoveryDetail(_ descriptor: DeviceDescriptor) -> String {
        if descriptor.isMock { return "模拟设备 · 轻点连接" }
        let suffix = descriptor.id.uuidString.suffix(4)
        if let device = model.devices.first(where: { $0.descriptor.id == descriptor.id }),
           device.state == .ready || isConnecting(device.state) {
            return "\(device.state.label) · \(suffix) · 轻点选择"
        }
        let source = model.systemDeviceIDs.contains(descriptor.id) ? "扫描时本机已连接" : "附近广播"
        return "\(source) · \(suffix) · 轻点连接"
    }

    private var registeredDevicesSection: some View {
        Section("我的设备") {
            ForEach(model.devices, id: \.descriptor.id) { device in
                Button { model.selectDevice(device.descriptor.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.descriptor.name)
                            Text(device.state.label).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                        }
                        Spacer()
                        if model.selectedDeviceID == device.descriptor.id {
                            Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 40)
                }
                .accessibilityLabel(device.descriptor.name)
                .accessibilityValue((model.selectedDeviceID == device.descriptor.id ? "当前目标，" : "") + device.state.label)
                .accessibilityIdentifier("selectDevice-\(device.descriptor.id.uuidString)")
            }
        }
    }

    @ViewBuilder
    private func connectionSection(_ device: any DeviceAdapter) -> some View {
        Section("当前设备") {
            Button { showingDetails = true } label: {
                HStack {
                    Label("设备能力与可用积木", systemImage: "square.grid.2x2")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("deviceDetails")
            if let error = device.lastError ?? model.connectionErrors[device.descriptor.id] {
                Text(error).foregroundStyle(.red).accessibilityIdentifier("connectionError")
                Text("检查设备状态后，可以在此重新连接。").font(.footnote).foregroundStyle(.secondary)
            }
            if device.state != .ready && !isConnecting(device.state) {
                Button("重新连接") { model.connectTarget(device.descriptor.id) }
                    .accessibilityIdentifier("reconnectDevice")
            }
            if device.state != .idle {
                Button(isConnecting(device.state) ? "取消连接" : "断开连接", role: .destructive) { model.disconnectTarget(device.descriptor.id) }
                    .accessibilityIdentifier("disconnect")
            }
        }
    }

    @ViewBuilder
    private func deviceDetails(_ device: any DeviceAdapter) -> some View {
        Section("设备能力") {
            if let display = device.capabilities.display {
                LabeledContent("显示尺寸", value: "\(display.width) × \(display.height)")
                LabeledContent("文字编码", value: display.textEncoding == .ascii ? "ASCII" : "UTF-8 · 多字节文字")
                LabeledContent("文字上限", value: "\(display.maximumTextBytes) 字节")
                LabeledContent("颜色", value: DisplayColor.allCases.filter { display.supportedColors.contains($0) }.map(\.title).joined(separator: "、"))
                LabeledContent("清屏", value: display.supportsClear ? "支持" : "不支持")
                LabeledContent("刷新", value: display.refreshMode == .explicitRefresh ? "提交后等待刷新确认" : "立即执行")
            }
            if let buttons = device.capabilities.buttons {
                LabeledContent("按键", value: buttons.names.joined(separator: "、"))
            }
            if let acceleration = device.capabilities.acceleration {
                LabeledContent("加速度", value: "\(acceleration.minimumHz)…\(acceleration.maximumHz) Hz · \(acceleration.unit)")
            }
            if device.state == .ready && device.capabilities.battery {
                LabeledContent("设备电量（估算）", value: device.batteryPercent.map { "\($0)%" } ?? "暂无读数")
                Text("连接时读取，前台每分钟更新。").font(.footnote).foregroundStyle(.secondary)
            }
            if device.capabilities.display == nil && device.capabilities.buttons == nil && device.capabilities.acceleration == nil && !device.capabilities.battery {
                Text("连接完成后显示设备声明的能力。").foregroundStyle(.secondary)
            }
        }
        let available = BlockCatalog.standard.filter { definition in
            guard definition.requiredCapabilities.allSatisfy({ device.capabilities.supports($0) }) else { return false }
            if definition.id == .clearDisplay { return device.capabilities.display?.supportsClear == true }
            if let tool = DisplayTool.allCases.first(where: { $0.blockID == definition.id }) {
                return device.capabilities.display?.availableTools.contains(tool) == true
            }
            return true
        }
        if !available.isEmpty {
            Section("可用积木") {
                ForEach(available) { block in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(block.name)
                        Text(block.description).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
