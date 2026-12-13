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

    private enum Filter: String, CaseIterable {
        case all = "全部", connection = "连接", errors = "错误"

        func includes(_ entry: LogEntry) -> Bool {
            switch self {
            case .all: return true
            case .connection: return entry.direction == "STATE"
            case .errors: return entry.isFailure
            }
        }
    }

    @State private var filter = Filter.all
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            TargetSummary(device: device)
            List {
                if device.diagnosticActions.contains(.ping) || selectedExample != nil {
                    Section("设备诊断") {
                        if device.diagnosticActions.contains(.ping) {
                            HStack {
                                Text(pingStatus).font(.subheadline).accessibilityIdentifier("pingStatus")
                                Spacer()
                                Button("发送 Ping", action: performPing)
                                    .buttonStyle(.bordered)
                                    .disabled(device.state != .ready || pingBusy)
                                    .accessibilityIdentifier("ping")
                            }
                        }
                        if let action = selectedExample {
                            DisclosureGroup("基础指令示例") {
                                Picker("操作", selection: $command) {
                                    ForEach(examples, id: \.self) { Text($0.title).tag($0) }
                                }
                                Text(exampleDescription(action)).font(.footnote).foregroundStyle(.secondary)
                                Button("执行基础指令") { performDiagnostic(action) }
                                    .disabled(device.state != .ready || commandBusy)
                                    .accessibilityIdentifier("primitiveCommand")
                                Text(commandResult).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                }
                logSection
            }
            .clipped()
        }
        .navigationTitle("控制台")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    let export = device.exportLogs()
                    ShareLink(item: export.split(separator: "\n").prefix(2).joined(separator: "\n")) {
                        Label("分享摘要", systemImage: "doc.plaintext")
                    }
                    ShareLink(item: export) {
                        Label("分享完整日志", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("shareLogs")
                    Button("清空日志", role: .destructive) { confirmClear = true }
                        .accessibilityIdentifier("clearLogs")
                } label: { Label("日志操作", systemImage: "ellipsis.circle") }
                .confirmationDialog("清空当前设备的全部日志？", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("清空全部日志", role: .destructive, action: device.clearLogs)
                }
            }
        }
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

    private var logSection: some View {
        let logs = device.logs.reversed().filter { filter.includes($0.entry) }
        return Section {
            Picker("日志筛选", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("logFilter")
            if logs.isEmpty {
                Text("暂无\(filter == .all ? "" : filter.rawValue)记录").foregroundStyle(.secondary)
            }
            ForEach(logs) { record in
                NavigationLink {
                    List {
                        Section("来源") {
                            LabeledContent("类型", value: record.source.isMock ? "模拟" : "真实")
                            LabeledContent("连接代号", value: "\(record.source.generation)")
                            Text(record.source.deviceID.uuidString)
                        }
                        Section("原始记录") { Text(record.entry.line).font(.footnote.monospaced()) }
                    }
                    .textSelection(.enabled)
                    .navigationTitle("日志详情")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(record.entry.direction).bold()
                                .foregroundStyle(Filter.errors.includes(record.entry) ? Color.red : .blue)
                            Text(record.entry.type)
                            Spacer()
                            Text(record.entry.timestamp.formatted(date: .omitted, time: .standard))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(record.entry.summary).font(.subheadline).lineLimit(2)
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: { Text("设备日志 · \(logs.count) 条") } footer: {
            Text("保留最近 300 条。完整日志包含所有分类，可能含有设备标识和输入内容。")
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
