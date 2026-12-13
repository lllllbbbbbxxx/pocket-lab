import SwiftUI
import Charts
import LabCore

struct ExperimentsView: View {
    let device: any DeviceAdapter
    let executor: BlockExecutor
    let creationRunner: CreationRunner
    @State private var text = "Hello"
    @State private var color: DisplayColor = .white
    @State private var screenStatus: String?
    @State private var screenBusy = false
    @State private var screenFailed = false
    @State private var buttonStatus: String?
    @State private var motionStatus: String?
    @State private var motionBusy = false
    @State private var targetHz = 10
    @State private var inputsConfigured = false
    @FocusState private var editingText: Bool

    private var ready: Bool { device.state == .ready }
    private var displayedText: String? {
        for event in device.events.reversed() where event.source.deviceID == device.descriptor.id {
            if case .displayRefreshed(let text) = event.event { return text }
        }
        return nil
    }
    private var buttonEvents: [(source: SourcedDeviceEvent, button: ButtonEvent)] {
        device.events.compactMap { event in
            guard event.source.deviceID == device.descriptor.id,
                  case .buttonPressed(let button) = event.event else { return nil }
            return (event, button)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TargetSummary(device: device)
            List {
                if !ready {
                    Section { Text("在设备页连接当前目标后，即可开始实验。").foregroundStyle(.secondary) }
                }
                if let display = device.capabilities.display { screenSection(display) }
                if let buttons = device.capabilities.buttons { buttonSection(buttons) }
                if let acceleration = device.capabilities.acceleration { motionSection(acceleration) }
            }
            .clipped()
        }
        .navigationTitle("实验")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { editingText = false }
            }
        }
        .onAppear { configureInputs() }
        .onChange(of: device.generation) { _, _ in
            screenBusy = false
            motionBusy = false
            screenFailed = false
            if screenStatus != nil { screenStatus = "连接已变化，请重新发送" }
            if motionStatus != nil { motionStatus = "连接已变化，采集不会自动恢复" }
        }
        .onChange(of: device.state) { old, new in
            if new == .ready { configureInputs() }
            if old == .ready && new != .ready {
                if motionStatus != nil { motionStatus = "连接已中断，采集不会自动恢复" }
                if screenStatus != nil { screenStatus = "连接已中断，请重新连接后发送" }
                screenBusy = false
                motionBusy = false
                screenFailed = false
            }
        }
    }

    private func configureInputs() {
        if let display = device.capabilities.display {
            if !inputsConfigured || !display.supportedColors.contains(color) {
                color = DisplayColor.allCases.first(where: { display.supportedColors.contains($0) }) ?? .white
            }
        }
        if let acceleration = device.capabilities.acceleration,
           !inputsConfigured || !(acceleration.minimumHz...acceleration.maximumHz).contains(targetHz) {
            targetHz = acceleration.defaultHz
        }
        inputsConfigured = device.capabilities.display != nil || device.capabilities.acceleration != nil
    }

    private func screenSection(_ display: DisplayCapability) -> some View {
        Section {
            TextField(display.textEncoding == .ascii ? "输入 ASCII 文字" : "输入 UTF-8 文字", text: $text)
                .frame(minHeight: 44)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($editingText)
                .accessibilityIdentifier("displayText")
            Menu {
                ForEach(DisplayColor.allCases.filter { display.supportedColors.contains($0) }, id: \.self) { option in
                    Button { color = option } label: {
                        if color == option { Label(option.title, systemImage: "checkmark") }
                        else { Text(option.title) }
                    }
                    .accessibilityIdentifier("textColorOption-\(option.rawValue)")
                }
            } label: {
                HStack {
                    Text("文字颜色").foregroundStyle(.primary)
                    Spacer()
                    Text(color.title)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .frame(minHeight: 32)
            }
            .accessibilityIdentifier("textColorPicker")
            HStack(spacing: 12) {
                Button {
                    editingText = false
                    performScreen(.displayText, input: .displayText(text: text, color: color), action: "文字")
                } label: {
                    Label("发送文字", systemImage: "paperplane.fill").frame(maxWidth: .infinity, minHeight: 32)
                }
                .disabled(!ready || screenBusy || text.isEmpty)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("sendText")
                if display.supportsClear {
                    Button {
                        editingText = false
                        performScreen(.clearDisplay, input: .none, action: "清屏")
                    } label: { Text("清屏").frame(minWidth: 50, minHeight: 32) }
                    .buttonStyle(.bordered)
                    .disabled(!ready || screenBusy)
                    .accessibilityIdentifier("clearDisplay")
                }
            }
            HStack(alignment: .top) {
                if screenBusy { ProgressView() }
                Text(screenStatus ?? "尚未发送").font(.footnote)
                    .foregroundStyle(screenFailed ? .red : .secondary)
                    .accessibilityIdentifier("screenStatus")
            }
            if device.descriptor.isMock, let displayedText {
                VStack(alignment: .leading, spacing: 6) {
                    Text("虚拟屏幕 · 设备最近确认的内容").font(.caption).foregroundStyle(.secondary)
                    Text(displayedText.isEmpty ? "（空屏）" : displayedText)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("设备已确认的虚拟屏幕内容")
                .accessibilityValue(displayedText)
                .accessibilityIdentifier("mockDisplayContent")
            }
        } header: { Text("屏幕") } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(display.textEncoding == .ascii ? "ASCII" : "UTF-8") · \(text.utf8.count) / \(display.maximumTextBytes) 字节")
                if display.refreshMode == .explicitRefresh {
                    Text("两次刷新至少间隔 \(display.minimumRefreshInterval.formatted()) 秒。")
                }
            }
        }
    }

    private func buttonSection(_ capability: ButtonCapability) -> some View {
        Section {
            LabeledContent("收到事件", value: "\(device.buttonCount) 次")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("收到按键事件数")
                .accessibilityValue("\(device.buttonCount)")
                .accessibilityIdentifier("buttonCount")
            if device.canSimulateButtons {
                HStack {
                    ForEach(capability.names, id: \.self) { name in
                        Button("模拟按 \(name)") {
                            do { try device.simulateButton(name) }
                            catch { buttonStatus = "失败：\(error.localizedDescription)" }
                        }
                        .accessibilityIdentifier("mockButton\(name)")
                        if name != capability.names.last { Spacer() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!ready)
            } else {
                Text("按下设备的 \(capability.names.joined(separator: " / ")) 按钮，手机会记录收到的事件。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let buttonStatus { Text(buttonStatus).foregroundStyle(.red) }
            if let last = buttonEvents.last {
                DisclosureGroup("最近按下 \(last.button.button)") {
                    ForEach(Array(buttonEvents.suffix(5).reversed()), id: \.source.id) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("按键 \(item.button.button) · #\(item.button.sequence)").font(.subheadline)
                            Text("手机收到：\(item.button.receivedAt.formatted(date: .omitted, time: .standard))")
                            Text("设备开机计时：\(item.button.deviceMilliseconds) ms")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { Text("按键").accessibilityIdentifier("buttonSection") }
        .task(id: ready) {
            guard ready else { return }
            _ = try? await executor.execute(.buttonEvents, targetID: device.descriptor.id)
        }
    }

    private func motionSection(_ capability: AccelerationCapability) -> some View {
        let motion = device.motion
        let ownedByCreation = (creationRunner.ownsMotionStream && creationRunner.definition?.targetID == device.descriptor.id)
            || creationRunner.motionStartPending
        return Section {
            Stepper("采样率  \(targetHz) Hz", value: $targetHz, in: capability.minimumHz...capability.maximumHz)
                .disabled(motion?.isStreaming == true || motionBusy || ownedByCreation)
            Button(motion?.isStreaming == true ? "停止采集" : "开始采集") { performMotion() }
                .disabled(!ready || motionBusy || ownedByCreation)
                .accessibilityIdentifier("toggleIMU")
            if ownedByCreation {
                Text("请先在作品页停止摇晃作品，再开始实验。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(ownedByCreation ? (motion?.isStreaming == true ? "作品采集中" : "作品正在请求采集…") : (motionStatus ?? "尚未采集")).font(.subheadline).accessibilityIdentifier("motionStatus")
            if (motion?.receivedCount ?? 0) > 0 {
                Chart {
                    ForEach(motion?.samples ?? []) { sample in
                        LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度", sample.ax), series: .value("轴", "X"))
                            .foregroundStyle(by: .value("轴", "X")).symbol(by: .value("轴", "X"))
                        LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度", sample.ay), series: .value("轴", "Y"))
                            .foregroundStyle(by: .value("轴", "Y")).symbol(by: .value("轴", "Y"))
                        LineMark(x: .value("手机接收时间", sample.receivedAt), y: .value("加速度", sample.az), series: .value("轴", "Z"))
                            .foregroundStyle(by: .value("轴", "Z")).symbol(by: .value("轴", "Z"))
                    }
                }
                .chartForegroundStyleScale(["X": Color.red, "Y": Color.green, "Z": Color.blue])
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.minute().second())
                    }
                }
                .chartYAxisLabel("加速度 (\(capability.unit))")
                .frame(minHeight: 154)
                .accessibilityLabel("三轴加速度实时曲线")
                .accessibilityValue("窗口内 \(motion?.samples.count ?? 0) 个样本")
                LabeledContent("当前窗口", value: "\(motion?.samples.count ?? 0) / 120 点")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("当前窗口样本数，上限120")
                    .accessibilityValue("\(motion?.samples.count ?? 0)")
                    .accessibilityIdentifier("sampleCount")
                LabeledContent("累计收到", value: "\(motion?.receivedCount ?? 0) 个样本")
                DisclosureGroup("采集详情") {
                    LabeledContent("序号缺口", value: "\(motion?.missingCount ?? 0) 个")
                    LabeledContent("重复或乱序", value: "\(motion?.duplicateOrOutOfOrderCount ?? 0) 个")
                    LabeledContent("采集时长", value: (motion?.elapsed ?? 0).formatted(.number.precision(.fractionLength(1))) + " s")
                    LabeledContent("实收频率（全程）", value: (motion?.actualHz ?? 0).formatted(.number.precision(.fractionLength(1))) + " Hz")
                    LabeledContent("实收频率（窗口）", value: windowRate(motion?.samples ?? []).formatted(.number.precision(.fractionLength(1))) + " Hz")
                    if let sample = motion?.samples.last {
                        Text("X \(sample.ax, specifier: "%.3f") · Y \(sample.ay, specifier: "%.3f") · Z \(sample.az, specifier: "%.3f") \(capability.unit)")
                            .font(.caption.monospacedDigit())
                        Text("设备时间：\(sample.deviceMilliseconds) ms · 序号：\(sample.sequence)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("手机收到：\(sample.receivedAt.formatted(date: .omitted, time: .standard))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if motion?.interrupted == true { Text("采集已中断，请重新连接后手动开始。").foregroundStyle(.red) }
        } header: { Text("运动").accessibilityIdentifier("motionSection") }
    }

    private func windowRate(_ samples: [IMUSample]) -> Double {
        guard let first = samples.first, let last = samples.last, samples.count > 1,
              last.receivedMonotonic > first.receivedMonotonic else { return 0 }
        return Double(samples.count - 1) / (last.receivedMonotonic - first.receivedMonotonic)
    }

    /// 每次调用固定目标、连接代号和输入；await 后不重新读取全局选择。
    private func performScreen(_ block: BlockID, input: BlockInput, action: String) {
        let target = device
        let targetID = target.descriptor.id
        let generation = target.generation
        screenBusy = true
        screenFailed = false
        screenStatus = "发送中，等待设备确认…"
        Task { @MainActor in
            defer { if target.generation == generation { screenBusy = false } }
            guard !Task.isCancelled, target.generation == generation else { return }
            do {
                let result = try await executor.execute(block, targetID: targetID, input: input)
                guard result.targetID == targetID, target.generation == generation else { return }
                screenStatus = "设备已确认：\(action)成功" + (target.descriptor.isMock ? "（模拟）" : "")
            } catch {
                guard target.generation == generation else { return }
                screenFailed = true
                screenStatus = "失败：\(error.localizedDescription)"
            }
        }
    }

    private func performMotion() {
        let target = device
        let targetID = target.descriptor.id
        let generation = target.generation
        let stopping = target.motion?.isStreaming == true
        let rate = targetHz
        motionBusy = true
        motionStatus = stopping ? "正在停止…" : "正在请求采集…"
        Task { @MainActor in
            defer { if target.generation == generation { motionBusy = false } }
            guard !Task.isCancelled, target.generation == generation else { return }
            do {
                let result = try await executor.execute(stopping ? .stopAcceleration : .startAcceleration,
                                                        targetID: targetID, input: stopping ? .none : .sampleRate(rate))
                guard result.targetID == targetID, target.generation == generation else { return }
                motionStatus = stopping ? "采集已停止" : "设备已确认开始采集"
            } catch {
                guard target.generation == generation else { return }
                motionStatus = "失败：\(error.localizedDescription)"
            }
        }
    }
}
