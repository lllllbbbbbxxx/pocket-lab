import SwiftUI
import Charts
import LabCore

struct ExperimentsView: View {
    let session: DeviceSession
    let mock: MockTransport?
    @State private var text = "Hello"
    @State private var color = "white"
    @State private var screenStatus = "尚未发送"
    @State private var screenBusy = false
    @State private var screenFailed = false
    @State private var motionStatus = "尚未采集"
    @State private var motionBusy = false
    @State private var targetHz = 10
    @FocusState private var editingText: Bool

    private let colors = [("white", "白色"), ("red", "红色"), ("green", "绿色"), ("blue", "蓝色"), ("yellow", "黄色")]
    private var ready: Bool { session.state == .ready }


    var body: some View {
        List {
            Section {
                if mock != nil {
                    Label("模拟实验 · 所有数据来自模拟设备", systemImage: "testtube.2")
                        .foregroundStyle(.orange)
                }
                Text(session.state.label).font(.subheadline)
                if !ready { Text("在设备页连接并完成握手后，即可开始实验。").foregroundStyle(.secondary) }
            }
            screenSection
            buttonSection
            motionSection
        }
        .navigationTitle("硬件实验")
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editingText = false }
            }
        }
        .onChange(of: session.state) { old, new in
            if old == .ready && new != .ready {
                motionStatus = "连接已中断，采集不会自动恢复"
                if screenBusy { screenStatus = "连接中断，等待操作结束" }
                else {
                    screenStatus = "连接已中断，请重新连接后发送"
                    screenFailed = false
                }
            }
        }
    }

    private var screenSection: some View {
        Section {
            TextField("输入 ASCII 文字", text: $text, axis: .vertical)
                .lineLimit(2...5)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($editingText)
                .accessibilityIdentifier("displayText")
            Picker("文字颜色", selection: $color) {
                ForEach(colors, id: \.0) { value, title in Text(title).tag(value) }
            }
            Button {
                editingText = false
                performScreen("文字") { try await session.sendText(text, color: color) }
            } label: {
                Label("发送文字", systemImage: "paperplane")
            }
            .disabled(!ready || screenBusy || text.isEmpty)
            .accessibilityIdentifier("sendText")
            Button("清屏") {
                editingText = false
                performScreen("清屏") { try await session.clearDisplay() }
            }
            .disabled(!ready || screenBusy)
            .accessibilityIdentifier("clearDisplay")
            HStack(alignment: .top) {
                if screenBusy { ProgressView() }
                Text(screenStatus)
                    .foregroundStyle(screenFailed ? .red : .secondary)
                    .accessibilityIdentifier("screenStatus")
            }
        } header: { Text("屏幕") } footer: {
            Text("最多 160 个 ASCII 字节。第一版不保证中文显示；只有设备执行并回复，才显示确认成功。")
        }
    }

    private var buttonSection: some View {
        Section("按键") {
            LabeledContent("收到事件", value: "\(session.buttonCount) 次")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("收到按键事件数")
                .accessibilityValue("\(session.buttonCount)")
                .accessibilityIdentifier("buttonCount")
            if let mock {
                HStack {
                    Button("模拟按 A") { mock.emitButton("A") }
                        .accessibilityIdentifier("mockButtonA")
                    Spacer()
                    Button("模拟按 B") { mock.emitButton("B") }
                        .accessibilityIdentifier("mockButtonB")
                }
                .buttonStyle(.bordered)
                .disabled(!ready)
            } else {
                Text("按下 StickS3 实体 A / B 按钮，手机会记录收到的事件。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(session.buttonEvents.suffix(5).reversed())) { event in
                VStack(alignment: .leading, spacing: 3) {
                    Text("按键 \(event.button) · #\(event.sequence)").font(.subheadline)
                    Text("手机收到：\(event.receivedAt.formatted(date: .omitted, time: .standard))")
                    Text("设备开机计时：\(event.deviceMilliseconds) ms")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var motionSection: some View {
        Section {
            Stepper("目标采样率：\(targetHz) Hz", value: $targetHz, in: 1...20)
                .disabled(session.isStreaming || motionBusy)
            Button(session.isStreaming ? "停止采集" : "开始采集") {
                motionBusy = true
                motionStatus = session.isStreaming ? "正在停止…" : "正在请求采集…"
                Task { @MainActor in
                    defer { motionBusy = false }
                    do {
                        if session.isStreaming {
                            try await session.stopIMU()
                            motionStatus = "采集已停止"
                        } else {
                            try await session.startIMU(hz: targetHz)
                            motionStatus = "设备已确认开始采集"
                        }
                    } catch { motionStatus = "失败：\(error.localizedDescription)" }
                }
            }
            .disabled(!ready || motionBusy || session.info?.supports("imu.start") != true)
            .accessibilityIdentifier("toggleIMU")
            Text(motionStatus).font(.subheadline)
                .accessibilityIdentifier("motionStatus")
            Chart {
                ForEach(session.samples) { sample in
                    LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度 (g)", sample.ax), series: .value("轴", "X"))
                        .foregroundStyle(by: .value("轴", "X"))
                        .symbol(by: .value("轴", "X"))
                    LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度 (g)", sample.ay), series: .value("轴", "Y"))
                        .foregroundStyle(by: .value("轴", "Y"))
                        .symbol(by: .value("轴", "Y"))
                    LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度 (g)", sample.az), series: .value("轴", "Z"))
                        .foregroundStyle(by: .value("轴", "Z"))
                        .symbol(by: .value("轴", "Z"))
                }
            }
            .chartForegroundStyleScale(["X": Color.red, "Y": Color.green, "Z": Color.blue])
            .chartYAxisLabel("加速度 (g)")
            .frame(minHeight: 200)
            .accessibilityLabel("三轴加速度实时曲线")
            .accessibilityValue("窗口内 \(session.samples.count) 个样本")
            LabeledContent("当前窗口", value: "\(session.samples.count) / 120 点")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("当前窗口样本数，上限120")
                .accessibilityValue("\(session.samples.count)")
                .accessibilityIdentifier("sampleCount")
            LabeledContent("累计收到", value: "\(session.totalSampleCount) 个样本")
            LabeledContent("序号缺口", value: "\(session.missingSampleCount) 个")
            LabeledContent("重复或乱序", value: "\(session.duplicateOrOutOfOrderSampleCount) 个")
            LabeledContent("采集时长", value: session.samplingElapsed.formatted(.number.precision(.fractionLength(1))) + " s")
            LabeledContent("实收频率（全程）", value: session.totalReceivedSampleRate.formatted(.number.precision(.fractionLength(1))) + " Hz")
            LabeledContent("实收频率（窗口）", value: session.receivedSampleRate.formatted(.number.precision(.fractionLength(1))) + " Hz")
            if session.experimentInterrupted {
                Text("实验已中断，请连接设备后手动重新开始。 ").foregroundStyle(.red)
            }
            if let sample = session.samples.last {
                Text("X \(sample.ax, specifier: "%.3f") · Y \(sample.ay, specifier: "%.3f") · Z \(sample.az, specifier: "%.3f") g")
                    .font(.caption.monospacedDigit())
                Text("设备时间：\(sample.deviceMilliseconds) ms · 序号：\(sample.sequence)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("手机收到：\(sample.receivedAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("运动") } footer: {
            Text("曲线只使用实际收到的样本，最多保留 120 点。设备时间是开机后的计时，与手机接收时刻不同；g 为重力加速度单位。")
        }
    }

    /// UI 成功状态必须等待 Session 按请求 ID 匹配设备 response。
    private func performScreen(_ action: String, operation: @escaping @MainActor () async throws -> Void) {
        screenBusy = true
        screenFailed = false
        screenStatus = "发送中，等待设备确认…"
        Task { @MainActor in
            defer { screenBusy = false }
            do {
                try await operation()
                screenStatus = "设备已确认：\(action)成功" + (mock != nil ? "（模拟）" : "")
            } catch {
                screenFailed = true
                screenStatus = "失败：\(error.localizedDescription)"
            }
        }
    }
}
