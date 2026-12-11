import SwiftUI
import LabCore

struct ConsoleView: View {
    let device: any DeviceAdapter
    @State private var pingStatus = "尚未测量"
    @State private var pingBusy = false
    @State private var command: DeviceDiagnosticAction = .pixel
    @State private var commandBusy = false
    @State private var commandResult = "尚未执行"

    private var examples: [DeviceDiagnosticAction] { device.diagnosticActions.filter { $0 != .ping } }
    private var selectedExample: DeviceDiagnosticAction? {
        examples.contains(command) ? command : examples.first
    }

    var body: some View {
        VStack(spacing: 0) {
            TargetSummary(device: device)
            List {
                if device.diagnosticActions.contains(.ping) {
                    Section("连接与延迟") {
                        if device.descriptor.isMock { Text("模拟设备日志 · 不代表真实 BLE 性能").foregroundStyle(.orange) }
                        Button("发送 Ping", action: performPing)
                            .disabled(device.state != .ready || pingBusy)
                            .accessibilityIdentifier("ping")
                        Text(pingStatus).accessibilityIdentifier("pingStatus")
                    }
                }
                if let action = selectedExample {
                    Section("基础指令示例") {
                        Picker("操作", selection: $command) {
                            ForEach(examples, id: \.self) { Text($0.title).tag($0) }
                        }
                        Text(exampleDescription(action)).font(.caption).foregroundStyle(.secondary)
                        Button("执行基础指令") { performDiagnostic(action) }
                            .disabled(device.state != .ready || commandBusy)
                            .accessibilityIdentifier("primitiveCommand")
                        Text(commandResult).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                Section {
                    ShareLink(item: device.exportLogs()) {
                        Label("分享日志", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("shareLogs")
                    Button("清空日志", role: .destructive, action: device.clearLogs)
                        .accessibilityIdentifier("clearLogs")
                } footer: {
                    Text("最多保留 300 条。日志带有设备来源、连接代号、时间、方向、消息 ID 与执行结果；可能包含你的实验输入。")
                }
                Section("设备日志（\(device.logs.count) / 300）") {
                    ForEach(Array(device.logs.reversed())) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(record.entry.timestamp.formatted(date: .omitted, time: .standard))  \(record.entry.direction)  \(record.entry.type)")
                                .font(.caption.bold())
                            Text("\(record.source.isMock ? "模拟" : "真实") · \(record.source.deviceID.uuidString) · 连接 \(record.source.generation)")
                                .foregroundStyle(.secondary)
                            Text("ID: \(record.entry.messageID ?? "—")").foregroundStyle(.secondary)
                            Text(record.entry.message)
                        }
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .clipped()
        }
        .navigationTitle("控制台")
        .onAppear { if let first = examples.first, !examples.contains(command) { command = first } }
        .onChange(of: device.generation) { _, _ in
            pingBusy = false
            commandBusy = false
            pingStatus = "连接已变化，请重新测量"
            commandResult = "连接已变化，请重新执行"
        }
        .onChange(of: device.state) { old, new in
            if old == .ready && new != .ready {
                pingBusy = false
                commandBusy = false
                pingStatus = "连接已中断，请重新测量"
                commandResult = "连接已中断，请重新执行"
            }
        }
    }

    private func performPing() {
        let target = device
        let generation = target.generation
        pingBusy = true
        pingStatus = "等待设备响应…"
        Task { @MainActor in
            defer { if target.generation == generation { pingBusy = false } }
            guard !Task.isCancelled, target.generation == generation else { return }
            do {
                _ = try await target.runDiagnostic(.ping)
                guard target.generation == generation else { return }
                if let milliseconds = target.lastPingMilliseconds {
                    pingStatus = "往返 \(milliseconds.formatted(.number.precision(.fractionLength(1)))) ms" + (target.descriptor.isMock ? "（模拟）" : "")
                } else { pingStatus = "已响应，未提供往返时间" }
            } catch {
                guard target.generation == generation else { return }
                pingStatus = "失败：\(error.localizedDescription)"
            }
        }
    }

    private func performDiagnostic(_ action: DeviceDiagnosticAction) {
        let target = device
        let generation = target.generation
        let request = exampleRequest(action)
        commandBusy = true
        commandResult = "等待设备执行确认…"
        Task { @MainActor in
            defer { if target.generation == generation { commandBusy = false } }
            guard !Task.isCancelled, target.generation == generation else { return }
            do {
                let result = try await target.runDiagnostic(request)
                guard target.generation == generation else { return }
                commandResult = "设备已确认：" + result.text
            } catch {
                guard target.generation == generation else { return }
                commandResult = "失败：\(error.localizedDescription)"
            }
        }
    }

    /// 示例只使用通用诊断输入与设备声明的尺寸；协议编码由 Adapter 负责。
    private func exampleRequest(_ action: DeviceDiagnosticAction) -> DeviceDiagnosticRequest {
        let width = max(1, device.capabilities.display?.width ?? 1)
        let height = max(1, device.capabilities.display?.height ?? 1)
        let colors = device.capabilities.display?.supportedColors ?? []
        let color = colors.contains(.white) ? DisplayColor.white : DisplayColor.allCases.first(where: colors.contains) ?? .black
        switch action {
        case .ping: return .ping
        case .memory: return .memory
        case .pixel: return .pixel(x: width / 2, y: height / 2, color: color)
        case .line: return .line(x: 0, y: 0, x2: width - 1, y2: height - 1, color: color)
        case .rectangle: return .rectangle(x: 0, y: 0, width: max(1, width / 3), height: max(1, height / 3), color: color, filled: true)
        case .brightness: return .brightness(128)
        }
    }

    private func exampleDescription(_ action: DeviceDiagnosticAction) -> String {
        switch action {
        case .ping: return "等待当前设备返回响应，测量手机端往返时间。"
        case .memory: return "读取设备此刻实际测得的运行时内存。"
        case .pixel: return "在屏幕中心绘制一个像素。"
        case .line: return "从屏幕左上角到右下角绘制线条。"
        case .rectangle: return "在左上角绘制约三分之一屏幕大小的实心矩形。"
        case .brightness: return "将屏幕亮度设为 128（0…255）。"
        }
    }
}
