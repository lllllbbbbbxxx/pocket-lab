import SwiftUI
import LabCore

struct LabSymbol: View {
    let name: String
    var color: Color = .blue

    var body: some View {
        Image(systemName: name)
            .font(.body.weight(.medium))
            .foregroundStyle(color)
            .frame(width: 36, height: 36)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

/// 目标始终可见，模拟身份与连接状态分别呈现。
struct TargetSummary: View {
    let device: any DeviceAdapter
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            HStack(spacing: 8) {
                Image(systemName: device.descriptor.isMock ? "desktopcomputer" : "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.tint).accessibilityHidden(true)
                Text(device.descriptor.isMock ? device.descriptor.name.replacingOccurrences(of: " 模拟设备", with: "") : device.descriptor.name)
                    .font(.subheadline.bold())
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .accessibilityLabel(device.descriptor.name)
                    .accessibilityIdentifier("targetDevice")
                if device.descriptor.isMock {
                    Text("模拟").font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .accessibilityIdentifier("mockBanner")
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            if device.state == .ready && device.capabilities.battery {
                let level = device.batteryPercent
                let icon = min(100, ((level ?? 0) + 12) / 25 * 25)
                HStack(spacing: 3) {
                    Image(systemName: level == nil ? "battery.0percent" : "battery.\(icon)percent")
                    Text(level.map { "≈\($0)%" } ?? "—")
                }
                .font(.caption.monospacedDigit())
                .fixedSize()
                .foregroundStyle((level ?? 100) <= 20 ? Color.red : Color.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("设备估算电量")
                .accessibilityValue(level.map { "\($0)%" } ?? "暂无读数")
                .accessibilityIdentifier("deviceBattery")
            }
            HStack(spacing: 6) {
                Circle().fill(device.state == .ready ? Color.green : isConnecting(device.state) ? .orange : .secondary)
                    .frame(width: 7, height: 7)
                Text(device.state.label).font(.footnote)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("连接状态")
            .accessibilityValue(device.state.label)
            .accessibilityIdentifier("connectionState")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.background)
    }
}

extension DisplayCapability {
    var availableTools: [DisplayTool] { DisplayTool.allCases.filter { tools.contains($0) } }
}

extension DisplayColor {
    var title: String {
        switch self {
        case .black: return "黑色"
        case .white: return "白色"
        case .red: return "红色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .yellow: return "黄色"
        }
    }
}

extension DeviceDiagnosticAction {
    var title: String {
        switch self {
        case .ping: return "Ping 往返时间"
        case .memory: return "运行时内存"
        case .pixel: return "绘制像素"
        case .line: return "绘制线条"
        case .rectangle: return "绘制矩形"
        case .brightness: return "屏幕亮度"
        }
    }
}

func isConnecting(_ state: ConnectionState) -> Bool {
    switch state {
    case .connecting, .discovering, .reconnecting: return true
    default: return false
    }
}
