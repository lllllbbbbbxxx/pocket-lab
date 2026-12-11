import SwiftUI
import LabCore

struct ConsoleView: View {
    let session: DeviceSession
    let isMock: Bool
    @State private var pingStatus = "尚未测量"
    @State private var pingBusy = false
    @State private var command = "display.pixel"
    @State private var commandBusy = false
    @State private var commandResult = "尚未执行"
    private let commands = ["display.pixel", "display.line", "display.rect", "display.brightness", "device.memory"]
    private var commandPayload: [String: JSONValue] {
        switch command {
        case "display.pixel": return ["x": .number(120), "y": .number(67), "color": .string("white")]
        case "display.line": return ["x": .number(10), "y": .number(10), "x2": .number(200), "y2": .number(100), "color": .string("blue")]
        case "display.rect": return ["x": .number(20), "y": .number(20), "width": .number(80), "height": .number(40), "color": .string("green"), "filled": .bool(true)]
        case "display.brightness": return ["value": .number(128)]
        default: return [:]
        }
    }
    private var payloadDescription: String {
        guard let data = try? JSONEncoder().encode(commandPayload) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    var body: some View {
        List {
            Section("连接与延迟") {
                if isMock { Text("模拟设备日志 · 不代表真实 BLE 性能").foregroundStyle(.orange) }
                LabeledContent("状态", value: session.state.label)
                Button("发送 Ping") {
                    pingBusy = true
                    pingStatus = "等待设备响应…"
                    Task { @MainActor in
                        defer { pingBusy = false }
                        do {
                            let milliseconds = try await session.ping()
                            pingStatus = "往返 \(milliseconds.formatted(.number.precision(.fractionLength(1)))) ms" + (isMock ? "（模拟）" : "")
                        } catch { pingStatus = "失败：\(error.localizedDescription)" }
                    }
                }
                .disabled(session.state != .ready || pingBusy)
                .accessibilityIdentifier("ping")
                Text(pingStatus).accessibilityIdentifier("pingStatus")
            }
            Section("基础指令示例") {
                Picker("指令", selection: $command) {
                    ForEach(commands, id: \.self) { Text($0).tag($0) }
                }
                Text(payloadDescription).font(.caption.monospaced()).textSelection(.enabled)
                Button("执行基础指令") {
                    let selectedCommand = command
                    let payload = commandPayload
                    commandBusy = true
                    commandResult = "等待设备执行确认…"
                    Task { @MainActor in
                        defer { commandBusy = false }
                        do {
                            let response = try await session.request(selectedCommand, payload: payload)
                            let encoded = try JSONEncoder().encode(response.payload)
                            commandResult = "设备已确认：" + String(decoding: encoded, as: UTF8.self)
                        } catch { commandResult = "失败：\(error.localizedDescription)" }
                    }
                }
                .disabled(session.state != .ready || commandBusy || session.info?.supports(command) != true)
                .accessibilityIdentifier("primitiveCommand")
                Text(commandResult).font(.caption.monospaced()).textSelection(.enabled)
                if session.info?.supports(command) != true {
                    Text("当前设备未声明此能力。运行时内存只由真实设备测量。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                ShareLink(item: session.exportLogs()) {
                    Label("分享日志", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("shareLogs")
                Button("清空日志", role: .destructive, action: session.clearLogs)
                    .accessibilityIdentifier("clearLogs")
            } footer: {
                Text("最多保留 300 条。包含发送/接收时间、方向、消息 ID、类型、状态及错误。日志中的文字可能包含你的实验输入。")
            }
            Section("通信日志（\(session.logs.count) / 300）") {
                ForEach(Array(session.logs.reversed())) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(entry.timestamp.formatted(date: .omitted, time: .standard))  \(entry.direction)  \(entry.type)")
                            .font(.caption.bold())
                        Text("ID: \(entry.messageID ?? "—")").foregroundStyle(.secondary)
                        Text(entry.message)
                    }
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .navigationTitle("控制台")
    }
}
