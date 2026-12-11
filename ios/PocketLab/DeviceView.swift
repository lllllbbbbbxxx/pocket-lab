import SwiftUI
import LabCore

struct DeviceView: View {
    let model: LabAppModel

    var body: some View {
        List {
            Section {
                Text("把手机里的想法，变成硬件上的反馈。")
                    .font(.headline)
                Text("连接 StickS3 后，可以控制屏幕、接收按键和观察运动数据。")
                    .foregroundStyle(.secondary)
            }
            Section("选择连接方式") {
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
                Text("切换连接方式会断开当前连接，并停止实验。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let session = model.session {
                sessionSections(session)
            }
            Section {
                Text("v0.1 · 真实 BLE 双向通信仍需 iPhone 与 StickS3 联合验收。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Pocket Lab")
    }

    @ViewBuilder
    private func sessionSections(_ session: DeviceSession) -> some View {
        Section("当前连接") {
            LabeledContent("模式", value: model.modeName)
            if model.mock != nil {
                Label("模拟数据 · 未连接真实硬件", systemImage: "testtube.2")
                    .font(.subheadline).foregroundStyle(.orange)
                    .accessibilityIdentifier("mockBanner")
            }
            LabeledContent("状态", value: session.state.label)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("连接状态")
                .accessibilityValue(session.state.label)
                .accessibilityIdentifier("connectionState")
            if let error = session.lastError {
                Text(error).foregroundStyle(.red)
                    .accessibilityIdentifier("connectionError")
                Text("检查蓝牙和设备电源后，重新扫描并选择设备。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if session.state == .scanning {
                Button("停止扫描", action: session.stopScan)
                    .accessibilityIdentifier("stopScan")
            } else {
                Button("扫描设备", action: session.scan)
                    .disabled(isBusy(session.state) || session.state == .ready)
                    .accessibilityIdentifier("scan")
            }
            if session.state != .idle && session.state != .scanning {
                Button("断开 / 取消连接", role: .destructive, action: session.disconnect)
                    .accessibilityIdentifier("disconnect")
            }
        }
        if !session.devices.isEmpty {
            Section("发现的兼容设备") {
                ForEach(session.devices) { device in
                    Button {
                        session.connect(to: device)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.name)
                            Text(device.isMock ? "模拟设备 · 本机协议回路" : "BLE · 点击连接这台设备")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 40)
                    }
                    .disabled(isBusy(session.state) || session.state == .ready)
                    .accessibilityIdentifier("connectDevice")
                }
            }
        } else if session.state == .scanning {
            Section {
                HStack { ProgressView(); Text("正在扫描兼容设备，最多 10 秒…") }
            }
        }
        if let info = session.info {
            Section("设备能力") {
                LabeledContent("型号", value: info.model)
                LabeledContent("固件", value: info.firmware)
                DisclosureGroup("支持 \(info.capabilities.count) 项操作与事件") {
                    ForEach(info.capabilities, id: \.self) { capability in
                        Text(capability).font(.caption.monospaced())
                    }
                }
            }
        }
    }

    private func isBusy(_ state: ConnectionState) -> Bool {
        switch state {
        case .connecting, .discovering, .reconnecting: return true
        default: return false
        }
    }
}
