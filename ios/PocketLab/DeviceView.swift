import SwiftUI
import LabCore

struct DeviceView: View {
    let model: LabAppModel

    var body: some View {
        VStack(spacing: 0) {
            if let device = model.selectedDevice { TargetSummary(device: device) }
            List {
                Section {
                    Text("把手机里的想法，变成硬件上的反馈。")
                        .font(.headline)
                    Text("每台设备声明自己的能力。选择目标后，实验页只显示它支持的功能。")
                        .foregroundStyle(.secondary)
                }
                Section("添加与发现设备") {
                    Button(action: model.chooseBluetooth) {
                        Label("使用真实蓝牙设备", systemImage: "antenna.radiowaves.left.and.right")
                            .frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("chooseReal")
                    Button(action: model.chooseMock) {
                        Label("使用模拟设备", systemImage: "desktopcomputer")
                            .frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("chooseMock")
                    Button(action: model.addMockEInk) {
                        Label("添加虚拟墨水屏", systemImage: "rectangle.portrait")
                            .frame(minHeight: 32)
                    }
                    .accessibilityIdentifier("addMockEInk")
                    Text("切换目标不会断开其他设备。每次操作只发送给顶部显示的目标。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if model.discoveryMode != nil { discoverySection }
                if !model.devices.isEmpty { registeredDevicesSection }
                if let device = model.selectedDevice { selectedDeviceSections(device) }
                if let error = model.discoveryError {
                    Section {
                        Text(error).foregroundStyle(.red).accessibilityIdentifier("connectionError")
                    }
                }
                Section {
                    Text("虚拟设备用于软件测试。真实 BLE、实体屏幕和传感器仍须用真实硬件单独验收。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .clipped()
        }
        .navigationTitle("Pocket Lab")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var discoverySection: some View {
        Section("发现设备 · \(model.discoveryName)") {
            if model.discoveryState == .scanning {
                Button("停止扫描", action: model.stopScan).accessibilityIdentifier("stopScan")
                HStack { ProgressView(); Text("正在扫描兼容设备，最多 10 秒…") }
            } else {
                Button("扫描设备", action: model.scan).accessibilityIdentifier("scan")
            }
            ForEach(model.discoveredDevices) { descriptor in
                Button { model.connectDiscovered(descriptor) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(descriptor.name)
                        Text(descriptor.isMock ? "模拟设备 · 本机协议回路" : "BLE · 点击连接这台设备")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 40)
                }
                .accessibilityIdentifier("connectDevice")
            }
        }
    }

    private var registeredDevicesSection: some View {
        Section("选择操作目标") {
            ForEach(model.devices, id: \.descriptor.id) { device in
                Button { model.selectDevice(device.descriptor.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.descriptor.name)
                            Text(device.state.label).font(.caption).foregroundStyle(.secondary)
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
    private func selectedDeviceSections(_ device: any DeviceAdapter) -> some View {
        Section("当前目标连接") {
            if let error = device.lastError ?? model.connectionErrors[device.descriptor.id] {
                Text(error).foregroundStyle(.red).accessibilityIdentifier("connectionError")
                Text("检查设备状态后，可以在此重新连接。").font(.footnote).foregroundStyle(.secondary)
            }
            if device.state != .ready && !isConnecting(device.state) {
                Button("重新连接") { model.connectTarget(device.descriptor.id) }
                    .accessibilityIdentifier("reconnectDevice")
            }
            if device.state != .idle {
                Button("断开 / 取消连接", role: .destructive) { model.disconnectTarget(device.descriptor.id) }
                    .accessibilityIdentifier("disconnect")
            }
        }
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
            if device.capabilities.display == nil && device.capabilities.buttons == nil && device.capabilities.acceleration == nil {
                Text("连接完成后显示设备声明的能力。").foregroundStyle(.secondary)
            }
        }
        let available = BlockCatalog.standard.filter { definition in
            definition.requiredCapabilities.allSatisfy { device.capabilities.supports($0) }
                && (definition.id != .clearDisplay || device.capabilities.display?.supportsClear == true)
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
