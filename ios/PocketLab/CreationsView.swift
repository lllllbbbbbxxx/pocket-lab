import SwiftUI
import LabCore

/// 编辑的是作品数据；事件监听、串行执行和设备确认全部由唯一的 CreationRunner 负责。
struct CreationsView: View {
    let device: any DeviceAdapter
    let model: LabAppModel
    @State private var draftID = UUID().uuidString
    @State private var name = "我的作品"
    @State private var nameFieldID = UUID()
    @State private var trigger: CreationWhen = .manual
    @State private var actions: [CreationActionDraft] = []
    @State private var editorError: String?
    @State private var startToken: UUID?
    @State private var startTask: Task<Void, Never>?
    @FocusState private var focusedTextID: UUID?

    private var runner: CreationRunner { model.creationRunner }
    private var hasCurrentRun: Bool {
        runner.definition?.targetID == device.descriptor.id && runner.definition?.id == draftID
    }
    private var running: Bool { hasCurrentRun && runner.state == .running }
    private var starting: Bool { startToken != nil }
    private var editingLocked: Bool { running || starting }
    private var buttonNames: [String] { device.capabilities.buttons?.names ?? [] }
    private var allowedColors: [DisplayColor] {
        DisplayColor.allCases.filter { device.capabilities.display?.supportedColors.contains($0) == true }
    }
    private var defaultColor: DisplayColor { allowedColors.contains(.white) ? .white : allowedColors.first ?? .white }
    private var stateLabel: String {
        if editorError != nil { return "失败" }
        guard hasCurrentRun else { return "已停止" }
        switch runner.state {
        case .idle, .stopped: return "已停止"
        case .running: return "运行中"
        case .failed: return "失败"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TargetSummary(device: device)
            List {
                executionSection
                draftSection
                triggerSection
                ForEach($actions) { action in
                    actionSection(action, index: actions.firstIndex(where: { $0.id == action.wrappedValue.id }) ?? 0)
                }
                Section {
                    metric("动作数量", value: "\(actions.count)", id: "creationActionCount")
                } footer: {
                    Text("每个触发按顺序执行 1…8 个动作。显示当前计数时，先添加“手机计数 +1”，再添加“显示文字”。")
                }
            }
            .clipped()
        }
        .navigationTitle("作品")
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { addActionMenu }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focusedTextID = nil }
            }
        }
        .onChange(of: device.generation) { _, _ in cancelPendingStart() }
        .onChange(of: model.selectionRevision) { _, _ in cancelPendingStart() }
        .onChange(of: model.isForeground) { _, foreground in
            if !foreground { cancelPendingStart() }
        }
        // 不在 onDisappear 停止：前往实验页或控制台时，作品应继续监听这个目标。
    }

    private var addActionMenu: some View {
        Menu {
            if device.capabilities.display != nil {
                Button("显示文字") { actions.append(CreationActionDraft(kind: .displayText, color: defaultColor)) }
                    .accessibilityIdentifier("creationAddAction-displayText")
            }
            Button("手机计数 +1") { actions.append(CreationActionDraft(kind: .incrementCounter)) }
                .accessibilityIdentifier("creationAddAction-incrementCounter")
        } label: { Label("添加动作", systemImage: "plus") }
        .disabled(editingLocked || actions.count >= 8)
        .accessibilityIdentifier("creationAddAction")
    }

    private var executionSection: some View {
        Section {
            metric("作品状态", value: stateLabel, id: "creationState")
            HStack(spacing: 12) {
                Button(action: startCreation) {
                    Label(starting ? "正在启动…" : "运行", systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(device.state != .ready || editingLocked || actions.isEmpty)
                .accessibilityIdentifier("creationRun")
                Button(action: stopCreation) {
                    Label("停止", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(!editingLocked)
                .accessibilityIdentifier("creationStop")
            }
            if trigger == .manual {
                Button {
                    do { try runner.manualTrigger() }
                    catch { editorError = error.localizedDescription }
                } label: { Label("手动触发一次", systemImage: "hand.tap").frame(minHeight: 32) }
                .disabled(!running)
                .accessibilityIdentifier("creationManualTrigger")
            }
            if running {
                HStack {
                    if runner.isExecuting { ProgressView() }
                    Text(runner.isExecuting ? "正在依次执行，等待动作完成…" : "等待\(triggerTitle(trigger))")
                        .foregroundStyle(.secondary)
                }
                if runner.pendingTriggerCount > 1 {
                    Text("执行中及等待：\(runner.pendingTriggerCount) / \(CreationRunner.maximumPendingTriggers)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if hasCurrentRun, let reason = runner.stopReason {
                Text(stopDescription(reason)).font(.footnote).foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                metric("开始执行", value: "\(hasCurrentRun ? runner.startedExecutionCount : 0)", id: "creationStartedCount")
                metric("完整完成", value: "\(hasCurrentRun ? runner.completedExecutionCount : 0)", id: "creationCompletedCount")
                metric("手机计数", value: "\(hasCurrentRun ? runner.context.counter : 0)", id: "creationCounter")
                if hasCurrentRun, runner.startedExecutionCount > 0 {
                    LabeledContent("最近一轮已完成动作", value: "\(runner.lastCompletedActionCount) / \(runner.lastActionCount)")
                }
            }
            .font(.subheadline)
            metric("最近设备确认", value: hasCurrentRun ? runner.lastConfirmedText ?? "尚无设备确认" : "尚无设备确认",
                   id: "creationLastConfirmation")
            if let error = editorError ?? (hasCurrentRun ? runner.lastError : nil) {
                Text("失败：\(error)").foregroundStyle(.red).accessibilityIdentifier("creationError")
            }
        } header: { Text("运行与结果") } footer: {
            Text("只在手机前台运行。切换目标、断开连接或进入后台会停止；重连后需手动运行。每次运行从 0 重新计数，失败不重试，只有整组动作完成才增加完成次数。")
        }
    }

    private var draftSection: some View {
        Section("作品草稿") {
            TextField("作品名称", text: $name)
                .frame(minHeight: 44)
                .focused($focusedTextID, equals: nameFieldID)
                .disabled(editingLocked)
                .accessibilityIdentifier("creationName")
            Button("新建空白草稿", action: newDraft)
                .disabled(editingLocked)
                .accessibilityIdentifier("creationNewDraft")
            if device.capabilities.display != nil {
                Menu("填入示例") {
                    Button("Hello：触发后显示文字") { fillExample(counter: false) }
                    Button("计数器：计数 +1，然后显示") { fillExample(counter: true) }
                }
                .disabled(editingLocked)
            }
            Text("先选择何时触发，再添加要执行的动作。草稿仅保留在当前页面，不保存作品库。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var triggerSection: some View {
        Section("当 · 触发事件") {
            Menu {
                Button("手机手动触发") { trigger = .manual }
                    .accessibilityIdentifier("creationTriggerOption-manual")
                ForEach(buttonNames, id: \.self) { name in
                    Button("设备按键 \(name)") { trigger = .buttonPressed(name: name) }
                        .accessibilityIdentifier("creationTriggerOption-button-\(name)")
                }
            } label: {
                LabeledContent("触发方式", value: triggerTitle(trigger)).frame(minHeight: 32)
            }
            .disabled(editingLocked)
            .accessibilityIdentifier("creationTriggerPicker")
            Text(trigger == .manual ? "手机手动触发不会伪造设备按键事件。" : "只接收运行后、当前设备当前连接的新按键事件。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func actionSection(_ binding: Binding<CreationActionDraft>, index: Int) -> some View {
        let action = binding.wrappedValue
        return Section {
            if action.kind == .displayText {
                Menu {
                    Button("固定文字") { binding.wrappedValue.source = .literal }
                        .accessibilityIdentifier("creationTextSourceOption-\(index)-literal")
                    Button("当前计数") { binding.wrappedValue.source = .counter }
                        .accessibilityIdentifier("creationTextSourceOption-\(index)-counter")
                } label: {
                    LabeledContent("文字来源", value: action.source == .literal ? "固定文字" : "当前计数")
                        .frame(minHeight: 32)
                }
                .disabled(editingLocked)
                .accessibilityIdentifier("creationTextSource-\(index)")
                if action.source == .literal {
                    TextField("输入要显示的文字", text: binding.text)
                        .frame(minHeight: 44)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedTextID, equals: action.id)
                        .disabled(editingLocked)
                        .accessibilityIdentifier("creationText-\(index)")
                } else {
                    Text("读取当前作品的手机计数，直接显示为数字，无需输入变量名。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Menu {
                    ForEach(allowedColors, id: \.self) { color in
                        Button(color.title) { binding.wrappedValue.color = color }
                    }
                } label: { LabeledContent("文字颜色", value: action.color.title).frame(minHeight: 32) }
                .disabled(editingLocked)
                if let display = device.capabilities.display {
                    Text("\(display.textEncoding == .ascii ? "ASCII" : "UTF-8") · 最多 \(display.maximumTextBytes) 字节；显示动作等待设备执行确认。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("在手机端将当前作品计数增加 1，再继续下一个动作。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button { moveAction(action.id, offset: -1) } label: {
                    Label("上移", systemImage: "arrow.up").frame(minHeight: 32)
                }
                .disabled(editingLocked || index == 0)
                Button { moveAction(action.id, offset: 1) } label: {
                    Label("下移", systemImage: "arrow.down").frame(minHeight: 32)
                }
                .disabled(editingLocked || index == actions.count - 1)
                Spacer()
                Button("移除", role: .destructive) { actions.removeAll { $0.id == action.id } }
                    .disabled(editingLocked)
            }
            .buttonStyle(.bordered)
        } header: {
            Text("做 · \(index + 1). \(action.kind == .displayText ? "显示文字" : "手机计数 +1")")
                .accessibilityIdentifier("creationAction-\(index)")
        }
    }

    private func metric(_ title: String, value: String, id: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityIdentifier(id)
    }

    private func startCreation() {
        focusedTextID = nil
        editorError = nil
        let definition = CreationDefinition(id: draftID, name: name, targetID: device.descriptor.id,
                                            when: trigger, actions: actions.map(\.definition))
        let targetID = device.descriptor.id
        let generation = device.generation
        let revision = model.selectionRevision
        let token = UUID()
        startToken = token
        startTask = Task { @MainActor in
            defer {
                if startToken == token { startToken = nil; startTask = nil }
            }
            guard !Task.isCancelled, startToken == token, draftID == definition.id,
                  model.selectedDeviceID == targetID, model.selectionRevision == revision,
                  model.isForeground, device.generation == generation else { return }
            do { try await runner.start(definition) }
            catch {
                guard !Task.isCancelled, startToken == token,
                      model.selectedDeviceID == targetID, model.selectionRevision == revision,
                      device.generation == generation else { return }
                editorError = error.localizedDescription
            }
        }
    }

    private func stopCreation() {
        cancelPendingStart()
        runner.stop(reason: .user)
    }

    private func cancelPendingStart() {
        startTask?.cancel()
        startTask = nil
        startToken = nil
    }

    private func newDraft() {
        guard !editingLocked else { return }
        focusedTextID = nil
        cancelPendingStart()
        runner.stop(reason: .replaced)
        draftID = UUID().uuidString
        name = "我的作品"
        trigger = .manual
        actions = []
        editorError = nil
    }

    private func fillExample(counter: Bool) {
        newDraft()
        let when: CreationWhen = buttonNames.contains("A") ? .buttonPressed(name: "A") : .manual
        let example = counter
            ? CreationTemplates.counter(targetID: device.descriptor.id, when: when, color: defaultColor)
            : CreationTemplates.hello(targetID: device.descriptor.id, when: when, color: defaultColor)
        name = example.name
        trigger = example.when
        actions = example.actions.map(CreationActionDraft.init)
    }

    private func moveAction(_ id: UUID, offset: Int) {
        guard !editingLocked, let index = actions.firstIndex(where: { $0.id == id }),
              actions.indices.contains(index + offset) else { return }
        actions.swapAt(index, index + offset)
    }

    private func triggerTitle(_ trigger: CreationWhen) -> String {
        switch trigger {
        case .manual: return "手机手动触发"
        case .buttonPressed(let name): return "设备按键 \(name)"
        }
    }

    private func stopDescription(_ reason: CreationStopReason) -> String {
        switch reason {
        case .user: return "已手动停止。再次运行会建立新的计数与事件监听。"
        case .connectionChanged: return "设备连接已变化。重连后请手动运行，未完成动作不会重放。"
        case .background: return "进入后台后已停止。回到前台不会自动恢复。"
        case .targetChanged: return "切换目标后已停止。"
        case .replaced: return "已建立新草稿。"
        }
    }
}

private struct CreationActionDraft: Identifiable {
    enum Kind { case displayText, incrementCounter }
    enum Source { case literal, counter }
    let id = UUID()
    var kind: Kind
    var source: Source = .literal
    var text = ""
    var color: DisplayColor = .white

    init(kind: Kind, color: DisplayColor = .white) {
        self.kind = kind
        self.color = color
    }

    init(_ action: CreationAction) {
        kind = action.blockID == .incrementCounter ? .incrementCounter : .displayText
        if case .text(let binding, let color) = action.input {
            self.color = color
            switch binding {
            case .literal(let text): self.text = text
            case .number: source = .counter
            }
        }
    }

    var definition: CreationAction {
        switch kind {
        case .incrementCounter: return CreationAction(blockID: .incrementCounter)
        case .displayText:
            return CreationAction(blockID: .displayText,
                                  input: .text(source == .literal ? .literal(text) : .number(prefix: ""), color: color))
        }
    }
}
