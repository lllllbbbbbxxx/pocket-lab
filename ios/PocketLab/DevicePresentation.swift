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
