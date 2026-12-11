import SwiftUI
import LabCore

/// 固定显示操作目标，滚动页面也不会丢失设备归属。
struct TargetSummary: View {
    let device: any DeviceAdapter

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(device.descriptor.name)
                .font(.headline)
                .accessibilityIdentifier("targetDevice")
            LabeledContent("状态", value: device.state.label)
                .font(.subheadline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("连接状态")
                .accessibilityValue(device.state.label)
                .accessibilityIdentifier("connectionState")
            if device.descriptor.isMock {
                Text("模拟数据 · 未连接真实硬件")
                    .font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("mockBanner")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
    }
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
