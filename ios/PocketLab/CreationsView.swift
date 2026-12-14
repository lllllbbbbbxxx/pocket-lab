import SwiftUI
import LabCore

/// 编辑的是作品数据；事件监听、串行执行和设备确认全部由唯一的 CreationRunner 负责。
struct CreationsView: View {
    let device: any DeviceAdapter
    let model: LabAppModel
    @State private var draftID = UUID().uuidString
    @State private var name = "我的作品"
    @State private var nameFieldID = UUID()
    @State private var shakeCooldown = CreationDefinition.defaultShakeCooldown
    @State private var trigger: CreationWhen = .manual
    @State private var actions: [CreationActionDraft] = []
    @State private var expandedID: UUID?
    @State private var editorError: String?
    @State private var saveMessage: String?
    @State private var scrollTarget = "draft"
    @State private var scrollRevision = UUID()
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
    private var supportsShake: Bool {
        guard let motion = device.capabilities.acceleration else { return false }
        return motion.unit == "g" && (motion.minimumHz...motion.maximumHz).contains(10)
    }
    private var stepCount: Int { actions.reduce(0) { $0 + $1.cost } }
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
            controlPanel
            if let saveMessage {
                Label(saveMessage, systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(.green)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            ScrollViewReader { scroll in
                List {
                    if hasCurrentRun { executionSection.id("execution") }
                    draftSection.id("draft")
                    triggerSection
                    Section {
                        if actions.isEmpty {
                            Label("添加动作，或从左上角填入示例。", systemImage: "square.stack.3d.up")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .frame(minHeight: 48)
                        }
                        ForEach(actions) { action in
                            actionRow(binding(for: action), index: actions.firstIndex(where: { $0.id == action.id }) ?? 0)
                                .id(action.id.uuidString)
                        }
                    } header: {
                        Text("依次执行")
                    } footer: {
                        if !hasCurrentRun {
                            Text("运行后查看设备确认。").accessibilityLabel("最近设备确认")
                                .accessibilityValue("尚无设备确认")
                                .accessibilityIdentifier("creationLastConfirmation")
                        }
                    }
                    if !editingLocked { librarySection }
                }
                .onChange(of: scrollRevision) { _, _ in
                    withAnimation { scroll.scrollTo(scrollTarget, anchor: .top) }
                }
                .clipped()
            }
        }
        .navigationTitle("作品")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu("填入示例") {
                    if allowedColors.contains(.white) {
                        if supportsShake {
                            Button("电子骰子") { fill(CreationTemplates.dice(targetID: device.descriptor.id)) }
                                .accessibilityIdentifier("creationDice")
                            Button("运动挑战") { fill(CreationTemplates.exercise(targetID: device.descriptor.id)) }
                                .accessibilityIdentifier("creationExercise")
                        }
                        if buttonNames.contains("A"), device.capabilities.display?.refreshMode == .immediate {
                            Button("反应力挑战") { fill(CreationTemplates.reaction(targetID: device.descriptor.id)) }
                                .accessibilityIdentifier("creationReaction")
                        }
                    }
                    if let display = device.capabilities.display, display.supportsClear,
                       display.tools.isSuperset(of: DisplayTool.allCases),
                       display.width >= 120, display.height >= 80,
                       display.supportedColors.isSuperset(of: [.blue, .yellow, .white, .red]) {
                        Button("像素机器人") { fillRobot(display) }
                            .accessibilityIdentifier("creationRobot")
                    }
                    if supportsShake {
                        Button("摇晃计时") {
                            let example = CreationTemplates.shakeStopwatch(targetID: device.descriptor.id, color: defaultColor)
                            newDraft()
                            name = example.name
                            trigger = example.when
                            shakeCooldown = example.shakeCooldown
                            actions = example.actions.map(CreationActionDraft.init)
                        }
                        .accessibilityIdentifier("creationShakeStopwatch")
                        Button("摇晃计数") { fillShake() }
                    }
                    Button("Hello：触发后显示文字") { fillExample(counter: false) }
                    Button("计数器：计数 +1，然后显示") { fillExample(counter: true) }
                }
                .disabled(editingLocked || device.capabilities.display == nil)
                .accessibilityIdentifier("填入示例")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: newDraft) { Label("新建空白草稿", systemImage: "square.and.pencil") }
                    .disabled(editingLocked)
                    .accessibilityIdentifier("creationNewDraft")
                Button(action: saveDraft) { Label("保存到本机作品库", systemImage: "square.and.arrow.down") }
                    .disabled(editingLocked || actions.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.creationLibrary == nil)
                    .accessibilityIdentifier("creationSave")
            }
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
            if let display = device.capabilities.display {
                Section("屏幕") {
                    Button("显示文字") { appendAction(.displayText) }
                        .accessibilityIdentifier("creationAddAction-displayText")
                    ForEach(display.availableTools, id: \.self) { tool in
                        Button(tool.title) { appendAction(.display(tool)) }
                            .accessibilityIdentifier("creationAddAction-\(tool.blockID.rawValue)")
                    }
                    if display.supportsClear {
                        Button("清屏") { appendAction(.clearDisplay) }
                            .accessibilityIdentifier("creationAddAction-clearDisplay")
                    }
                }
            }
            Section("数字与判断") {
                if device.capabilities.battery {
                    Button("读取电量") { appendAction(.battery) }
                        .accessibilityIdentifier("addBattery")
                }
                Button("生成随机数") { appendAction(.random) }
                    .accessibilityIdentifier("addRandom")
                Button("如果满足，否则") { appendAction(.branch) }
                    .disabled(stepCount + 3 > CreationRunner.maximumSteps)
                    .accessibilityIdentifier("addBranch")
                if !buttonNames.isEmpty {
                    Button("等待按键") { appendAction(.response) }
                        .accessibilityIdentifier("addResponse")
                }
            }
            Section("手机") {
                Button("手机计数 +1") { appendAction(.incrementCounter) }
                    .accessibilityIdentifier("creationAddAction-incrementCounter")
                Button("秒表") { appendAction(.stopwatch) }
                    .accessibilityIdentifier("creationAddAction-stopwatch")
                Button("等待") { appendAction(.wait) }
                    .accessibilityIdentifier("creationAddAction-wait")
                Button("计数至少") { appendAction(.counterAtLeast) }
                    .accessibilityIdentifier("creationAddAction-counterAtLeast")
            }
        } label: {
            Label("添加动作", systemImage: "plus").frame(minHeight: 44)
        }
        .disabled(editingLocked || stepCount >= CreationRunner.maximumSteps)
        .accessibilityIdentifier("creationAddAction")
    }

    private var usesStopwatch: Bool {
        actions.contains { $0.kind == .stopwatch || ($0.kind == .displayText && $0.source == .elapsedTime) }
    }

    private var stopwatchReadout: some View {
        let context = runner.context
        let status = context.isTiming ? "计时中" : (context.elapsedTime > 0 ? "已暂停" : "待开始")
        return HStack {
            Label(status, systemImage: context.isTiming ? "stopwatch.fill" : "stopwatch")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(context.isTiming ? Color.green : Color.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("秒表状态")
                .accessibilityValue(status)
                .accessibilityIdentifier("stopwatchState")
            Spacer()
            TimelineView(.periodic(from: .now, by: context.isTiming ? 0.1 : 3600)) { _ in
                Text(context.stopwatchText)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel("手机秒表")
                    .accessibilityValue(context.stopwatchText)
            }
        }
    }

    private var executionSection: some View {
        Section {
            if usesStopwatch { stopwatchReadout }
            HStack(spacing: 8) {
                compactMetric("执行", value: "\(runner.startedExecutionCount)", id: "creationStartedCount")
                compactMetric("完成", value: "\(runner.completedExecutionCount)", id: "creationCompletedCount")
                compactMetric("跳过", value: "\(runner.skippedExecutionCount)", id: "creationSkippedCount")
                compactMetric("计数", value: "\(runner.context.counter)", id: "creationCounter")
            }
            metric("设备确认", value: runner.lastConfirmedDisplayAction ?? "尚无设备确认",
                   id: "creationLastConfirmation")
            if running {
                HStack {
                    if runner.isExecuting { ProgressView() }
                    Text(runner.currentLabel ?? (runner.timerFinished ? "定时已完成" : "等待\(triggerTitle(trigger))"))
                        .accessibilityIdentifier("activeCreationStep")
                        .foregroundStyle(.secondary)
                }
                if runner.missedTimerTicks > 0 {
                    Text("忙时已跳过 \(runner.missedTimerTicks) 次定时触发").font(.caption).foregroundStyle(.secondary)
                }
                if runner.pendingTriggerCount > 1 {
                    Text("执行中及等待：\(runner.pendingTriggerCount) / \(CreationRunner.maximumPendingTriggers)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if hasCurrentRun, let reason = runner.stopReason {
                Text(stopDescription(reason)).font(.footnote).foregroundStyle(.secondary)
            }
            if hasCurrentRun, runner.startedExecutionCount > 0 {
                if !runner.trace.isEmpty {
                    DisclosureGroup("本轮执行记录") {
                        ForEach(Array(runner.trace.enumerated()), id: \.offset) { _, entry in
                            Text(entry).font(.footnote).monospacedDigit()
                        }
                    }
                }
                if let display = device.capabilities.display {
                    let confirmed = runner.confirmedActions
                    let visible = confirmed.suffix(from: confirmed.lastIndex {
                        $0.blockID == .clearDisplay || $0.blockID == .displayText
                    } ?? confirmed.startIndex)
                    let shapes = visible.compactMap { step -> DisplayAction? in
                        guard case .display(let drawing) = step.input, drawing.tool != .brightness else { return nil }
                        return drawing
                    }
                    if !shapes.isEmpty {
                        ConfirmedDrawing(display: display, shapes: shapes)
                        Text("本轮已确认图形预览，不计背光和文字。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("本轮进度", value: "\(runner.lastCompletedActionCount) / \(runner.lastActionCount)")
            }
        } header: { Text("运行结果") } footer: {
            Text("仅在前台运行。断开、切换设备或进入后台后，请重新运行。")
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var controlPanel: some View {
        VStack(spacing: 4) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(starting ? "启动中" : (hasCurrentRun || editorError != nil ? stateLabel : "草稿"))
                        .font(.subheadline.bold())
                        .accessibilityLabel("作品状态")
                        .accessibilityValue(stateLabel)
                        .accessibilityIdentifier("creationState")
                    Text("\(stepCount) / \(CreationRunner.maximumSteps) 块")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("动作数量")
                        .accessibilityValue("\(stepCount)")
                        .accessibilityIdentifier("creationActionCount")
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                addActionMenu
                if editingLocked {
                    Button(action: stopCreation) {
                        Label("停止", systemImage: "stop.fill").frame(minHeight: 32)
                    }
                    .buttonStyle(.bordered).tint(.red)
                    .accessibilityIdentifier("creationStop")
                } else {
                    Button(action: startCreation) {
                        Label("运行", systemImage: "play.fill").frame(minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(device.state != .ready || actions.isEmpty)
                    .accessibilityIdentifier("creationRun")
                }
            }
            if running, case .shake = trigger, device.descriptor.isMock,
               let simulate = model.simulatedShakes[device.descriptor.id] {
                Button(action: simulate) {
                    Label("模拟摇晃", systemImage: "waveform").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("simulateShake")
            }
            if running, actions.contains(where: { $0.kind == .response }),
               let message = runner.lastConfirmedText, !message.isEmpty, runner.lastConfirmedDisplayAction == message {
                Text(message).font(.largeTitle.bold().monospacedDigit()).lineLimit(1)
                    .minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    .accessibilityIdentifier("creationPrompt")
            }
            if running, let key = runner.waitingButton {
                if device.descriptor.isMock && device.canSimulateButtons {
                    Button("模拟按键 \(key)") {
                        do { try device.simulateButton(key) }
                        catch { editorError = error.localizedDescription }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("simulateResponse")
                } else {
                    Label("现在按下设备的 \(key) 键", systemImage: "hand.tap").font(.headline)
                }
            } else if running && trigger == .manual {
                Button {
                    do { try runner.manualTrigger() }
                    catch { editorError = error.localizedDescription }
                } label: {
                    Label("手动触发一次", systemImage: "hand.tap").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .disabled(runner.isExecuting && actions.contains { $0.kind == .response })
                .accessibilityIdentifier("creationManualTrigger")
            }
            if let error = editorError ?? (hasCurrentRun ? runner.lastError : nil) {
                Text("失败：\(error)").foregroundStyle(.red).accessibilityIdentifier("creationError")
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .background(.background)
    }

    private var draftSection: some View {
        Section {
            HStack(spacing: 12) {
                LabSymbol(name: "square.stack.3d.up.fill", color: .indigo)
                TextField("作品名称", text: $name)
                    .font(.headline)
                    .frame(minHeight: 44)
                    .focused($focusedTextID, equals: nameFieldID)
                    .disabled(editingLocked)
                    .accessibilityIdentifier("creationName")
            }
        }
    }

    private var librarySection: some View {
        Section {
            if actions.isEmpty || model.creationLibraryError != nil {
                savedWorks
            } else {
                DisclosureGroup("本机作品库") { savedWorks }
            }
        } header: {
            if actions.isEmpty { Text("本机作品库") }
        }
    }

    @ViewBuilder
    private var savedWorks: some View {
        if let error = model.creationLibraryError {
            Text(error).foregroundStyle(.red)
        } else if let works = model.creationLibrary?.works, !works.isEmpty {
            ForEach(works.reversed()) { work in
                Button {
                    openWork(work)
                } label: {
                    Label(work.name, systemImage: "square.stack")
                        .frame(minHeight: 36, alignment: .leading)
                }
                .disabled(editingLocked)
                .accessibilityIdentifier("creationLibraryWork-\(work.name)")
                .swipeActions {
                    Button("删除", role: .destructive) { deleteWork(work.id) }
                        .disabled(editingLocked)
                }
            }
        } else {
            Text("尚无已保存作品").foregroundStyle(.secondary)
        }
    }

    private var triggerSection: some View {
        Section("触发条件") {
            Menu {
                Button("手机手动触发") { trigger = .manual }
                    .accessibilityIdentifier("creationTriggerOption-manual")
                ForEach(buttonNames, id: \.self) { name in
                    Button("设备按键 \(name)") { trigger = .buttonPressed(name: name) }
                        .accessibilityIdentifier("creationTriggerOption-button-\(name)")
                }
                Button("延时触发一次") { trigger = .timer(seconds: 3, repeats: false) }
                    .accessibilityIdentifier("triggerOnce")
                Button("每隔一段时间") { trigger = .timer(seconds: 2, repeats: true) }
                    .accessibilityIdentifier("triggerInterval")
                if supportsShake {
                    Button("摇晃设备") { trigger = .shake(threshold: 0.35) }
                        .accessibilityIdentifier("creationTriggerOption-shake")
                }
            } label: {
                HStack {
                    Label(triggerTitle(trigger), systemImage: "bolt.fill")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                }.frame(minHeight: 36)
            }
            .disabled(editingLocked)
            .accessibilityIdentifier("creationTriggerPicker")
            if case .timer(let seconds, let repeats) = trigger {
                Stepper(value: Binding(get: { seconds }, set: { trigger = .timer(seconds: $0, repeats: repeats) }),
                        in: 0.5...3600, step: 0.5) {
                    Text("\(repeats ? "每隔" : "运行后") \(seconds.formatted()) 秒触发")
                }
                .disabled(editingLocked)
                Text(repeats ? "上轮未完成时跳过本次，不积压动作。" : "只触发一次。停止后可以重新运行。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if case .shake(let threshold) = trigger {
                Stepper(value: Binding(get: { threshold }, set: { trigger = .shake(threshold: $0) }), in: 0.2...2, step: 0.05) {
                    Text("摇晃阈值：\(threshold.formatted(.number.precision(.fractionLength(2)))) g")
                }
                .disabled(editingLocked)
                .accessibilityIdentifier("creationShakeThreshold")
                Stepper(value: $shakeCooldown, in: 0...2, step: 0.1) {
                    Text("防抖间隔 \(shakeCooldown.formatted(.number.precision(.fractionLength(1)))) 秒")
                }
                .disabled(editingLocked)
                .accessibilityIdentifier("creationShakeCooldown")
                Text(actions.first?.kind == .stopwatch && actions.first?.operation == .toggle
                     ? "晃一下开始，再晃一下定格，第三次从零开始。两次之间请放稳，间隔内的晃动会忽略。"
                     : "达到阈值时触发。放稳并等防抖间隔结束后，才能再次触发。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // SwiftUI may read a control while its row is being removed or moved.
    // A stale control can read its snapshot but must never edit a replacement.
    private func binding(for snapshot: CreationActionDraft) -> Binding<CreationActionDraft> {
        Binding(get: { actions.first(where: { $0.id == snapshot.id }) ?? snapshot },
                set: { updated in
                    guard let index = actions.firstIndex(where: { $0.id == snapshot.id }) else { return }
                    actions[index] = updated
                })
    }

    @ViewBuilder
    private func actionRow(_ binding: Binding<CreationActionDraft>, index: Int) -> some View {
        let action = binding.wrappedValue
        let expanded = expandedID == action.id
        Button {
            focusedTextID = nil
            withAnimation { expandedID = expanded ? nil : action.id }
        } label: {
            HStack(spacing: 12) {
                let active = running && runner.currentStep == index + 1
                let failed = hasCurrentRun && runner.state == .failed && runner.failedStep == index + 1
                Text("\(index + 1)").font(.subheadline.bold()).foregroundStyle(failed ? Color.red : active ? .green : .indigo)
                    .frame(width: 28, height: 28).background(.indigo.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.kind.title).font(.body.weight(.medium))
                    if active { Text("正在执行").font(.caption.bold()).foregroundStyle(.green) }
                    if failed { Text("此步失败").font(.caption.bold()).foregroundStyle(.red) }
                    if let detail = action.summary {
                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? "已展开" : "已折叠")
        .accessibilityIdentifier("creationAction-\(index)")
        if expanded { actionFields(binding, index: index) }
    }

    @ViewBuilder
    private func actionFields(_ binding: Binding<CreationActionDraft>, index: Int) -> some View {
        let action = binding.wrappedValue
        if action.kind == .branch {
            branchFields(binding, index: index).disabled(editingLocked)
        } else {
            primitiveFields(binding, index: index).disabled(editingLocked)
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
    }

    private func sources(before index: Int, delay: Bool = false) -> [NumberSource] {
        actions.prefix(index).compactMap { row in
            guard row.givesNumber else { return nil }
            if delay && (row.kind != .random || row.low < 1 || row.high > 10 || row.low > row.high) { return nil }
            return .step(row.id)
        }
    }

    private func sourceTitle(_ value: NumberSource, before index: Int) -> String {
        switch value {
        case .counter: return "当前计数"
        case .step(let id):
            guard let i = actions.prefix(index).firstIndex(where: { $0.id == id && $0.givesNumber }) else {
                return "来源已变化，请重新选择"
            }
            return "第 \(i + 1) 步 · \(actions[i].kind.title)"
        }
    }

    @ViewBuilder
    private func branchFields(_ draft: Binding<CreationActionDraft>, index: Int) -> some View {
        Menu {
            Button("当前计数") { draft.wrappedValue.number = .counter }
            ForEach(sources(before: index), id: \.self) { source in
                Button(sourceTitle(source, before: index)) { draft.wrappedValue.number = source }
            }
        } label: { LabeledContent("如果", value: sourceTitle(draft.wrappedValue.number, before: index)) }
        Picker("比较方式", selection: draft.comparison) {
            ForEach(NumericComparison.allCases, id: \.self) { op in Text(op.title).tag(op) }
        }
        numberField("比较数字", draft.threshold)
        ForEach(0..<2, id: \.self) { i in
            if draft.wrappedValue.choices.indices.contains(i) {
                let snapshot = draft.wrappedValue.choices[i]
                let choice = Binding(get: {
                    let rows = draft.wrappedValue.choices
                    return rows.indices.contains(i) && rows[i].id == snapshot.id ? rows[i] : snapshot
                }, set: { newValue in
                    guard draft.wrappedValue.choices.indices.contains(i),
                          draft.wrappedValue.choices[i].id == snapshot.id else { return }
                    draft.wrappedValue.choices[i] = newValue
                })
                VStack(alignment: .leading, spacing: 12) {
                    Menu {
                        ForEach(branchKinds, id: \.title) { kind in
                            Button(kind.title) { choice.wrappedValue = CreationActionDraft(kind: kind, color: defaultColor) }
                        }
                    } label: {
                        LabeledContent(i == 0 ? "满足时" : "否则", value: snapshot.kind.title)
                            .font(.headline).frame(minHeight: 36)
                    }
                    primitiveFields(choice, index: index)
                }
                .id(snapshot.id)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(i == 0 ? Color.green : .orange).frame(width: 3) }
            }
        }
    }

    private var branchKinds: [CreationActionDraft.Kind] {
        var kinds: [CreationActionDraft.Kind] = [.incrementCounter, .stopwatch, .wait]
        if let display = device.capabilities.display {
            kinds.insert(.displayText, at: 0)
            if display.supportsClear { kinds.append(.clearDisplay) }
            kinds += display.availableTools.map { .display($0) }
        }
        return kinds
    }

    private func numberField(_ label: String, _ value: Binding<Int>) -> some View {
        HStack {
            Text(label)
            TextField(label, value: value, format: .number.grouping(.never))
                .multilineTextAlignment(.trailing).monospacedDigit()
                .keyboardType(.numbersAndPunctuation).frame(minHeight: 36)
            Stepper(label, value: value, in: -9999...9999).labelsHidden()
        }
    }

    @ViewBuilder
    private func primitiveFields(_ binding: Binding<CreationActionDraft>, index: Int) -> some View {
        let action = binding.wrappedValue
        if action.kind == .battery {
            Text(device.capabilities.battery ? "读取设备的估算电量（0 到 100）。下一步可显示这个数字，或判断电量是否过低。" : "当前设备未提供电量。")
                .font(.footnote).foregroundStyle(.secondary)
        } else if action.kind == .random {
            numberField("最小值", binding.low)
            numberField("最大值", binding.high)
            if action.low > action.high || action.low < -9999 || action.high > 9999 {
                Text("请输入 -9999 到 9999 之间的整数，最小值不能大于最大值。").foregroundStyle(.red)
            } else {
                Text("每次触发抽一次。下一步可用「显示文字」展示这个数字。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if action.kind == .response {
            Picker("等哪个按键", selection: binding.button) {
                ForEach(buttonNames, id: \.self) { Text($0).tag($0) }
            }
            Stepper("最多等待 \(action.timeout.formatted()) 秒", value: binding.timeout, in: 1...30, step: 1)
            Text("从本步开始到手机收到按键为止。后面的步骤可使用这个毫秒数。")
                .font(.footnote).foregroundStyle(.secondary)
        } else if action.kind == .displayText {
            Menu {
                Button("固定文字") { binding.wrappedValue.source = .literal }
                    .accessibilityIdentifier("creationTextSourceOption-\(index)-literal")
                Button("秒表时间") { binding.wrappedValue.source = .elapsedTime }
                    .accessibilityIdentifier("creationTextSourceOption-\(index)-elapsedTime")
                Button("当前计数") { binding.wrappedValue.source = .counter }
                    .accessibilityIdentifier("creationTextSourceOption-\(index)-counter")
                ForEach(sources(before: index), id: \.self) { source in
                    Button(sourceTitle(source, before: index)) {
                        binding.wrappedValue.number = source
                        binding.wrappedValue.source = .result
                    }
                }
            } label: {
                LabeledContent("文字来源", value: action.source == .result
                    ? sourceTitle(action.number, before: index) : action.source.rawValue)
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
            } else if action.source == .result {
                TextField("数字前的文字（可选）", text: binding.prefix).frame(minHeight: 40)
                TextField("数字后的文字，例如 ms 或 /5", text: binding.suffix).frame(minHeight: 40)
            } else if action.source == .elapsedTime {
                Text(device.capabilities.display?.refreshMode == .immediate
                     ? "计时中自动刷新，暂停时定格。显示精度为两位小数，例如 5.32s。"
                     : "每次执行时显示当前秒数，慢刷屏不连续刷新。")
                    .font(.footnote).foregroundStyle(.secondary)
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
        } else if case .display(let tool) = action.kind {
            if let display = device.capabilities.display, display.tools.contains(tool) {
                drawingFields(tool, binding, display)
                    .disabled(editingLocked)
            } else {
                Text("当前目标不支持此动作").foregroundStyle(.orange)
            }
        } else if action.kind == .incrementCounter {
            Text("在手机端将当前作品计数增加 1，再继续下一个积木。")
                .font(.footnote).foregroundStyle(.secondary)
        } else if action.kind == .stopwatch {
            Picker("秒表操作", selection: binding.operation) {
                ForEach(StopwatchOperation.allCases, id: \.self) { operation in
                    Text(operation.title).tag(operation)
                }
            }
            .disabled(editingLocked)
            .accessibilityIdentifier("creationStopwatchOperation-\(index)")
            Text(action.operation.hint).font(.footnote).foregroundStyle(.secondary)
        } else if action.kind == .wait {
            let available = sources(before: index, delay: true)
            if !available.isEmpty || action.usesResult {
                Menu {
                    Button("固定时长") { binding.wrappedValue.usesResult = false }
                    ForEach(available, id: \.self) { source in
                        Button(sourceTitle(source, before: index)) {
                            binding.wrappedValue.usesResult = true
                            binding.wrappedValue.number = source
                        }
                    }
                } label: {
                    LabeledContent("等待秒数", value: action.usesResult ? sourceTitle(action.number, before: index) : "固定时长")
                }
            }
            if action.usesResult {
                Text("使用前面抽到的数字，范围需在 1 到 10 秒之间。").font(.footnote).foregroundStyle(.secondary)
            } else {
                Stepper(value: binding.waitSeconds, in: 0.1...10, step: 0.1) {
                    Text("等待：\(action.waitSeconds.formatted(.number.precision(.fractionLength(1)))) 秒")
                }
                .accessibilityIdentifier("creationWait-\(index)")
                Text("停止作品会取消等待。").font(.footnote).foregroundStyle(.secondary)
            }
        } else if action.kind == .counterAtLeast {
            Stepper(value: binding.minimumCounter, in: 1...100) {
                Text("当前计数至少：\(action.minimumCounter)")
            }
            .disabled(editingLocked)
            .accessibilityIdentifier("creationMinimumCounter-\(index)")
            Text("不满足时跳过本轮后续积木；先添加“手机计数 +1”才能逐次达到阈值。")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            Text("清空当前目标的显示内容，等待设备确认后继续。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func drawingFields(_ tool: DisplayTool, _ draft: Binding<CreationActionDraft>,
                                            _ display: DisplayCapability) -> some View {
        if tool == .brightness {
            integerControl("亮度", draft.brightness, 0...255)
            Text("设为 0 会熄灭背光。可再次运行亮度动作恢复。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            let rect = tool == .rectangle
            let value = draft.wrappedValue
            Text("\(display.width) × \(display.height) 像素，左上角为 (0, 0)")
                .font(.caption).foregroundStyle(.secondary)
            integerControl("X", draft.x, 0...max(0, display.width - (rect ? value.width : 1)))
            integerControl("Y", draft.y, 0...max(0, display.height - (rect ? value.height : 1)))
            if tool == .line {
                integerControl("终点 X", draft.x2, 0...(display.width - 1))
                integerControl("终点 Y", draft.y2, 0...(display.height - 1))
            } else if rect {
                integerControl("宽", draft.width, 1...max(1, display.width - value.x))
                integerControl("高", draft.height, 1...max(1, display.height - value.y))
                Toggle("填充矩形", isOn: draft.filled)
            }
            Picker("颜色", selection: draft.color) {
                ForEach(allowedColors, id: \.self) { color in Text(color.title).tag(color) }
            }
        }
    }

    private func integerControl(_ title: String, _ value: Binding<Int>, _ bounds: ClosedRange<Int>) -> some View {
        VStack(spacing: 4) {
            Stepper("\(title)  \(value.wrappedValue)", value: value, in: bounds)
                .monospacedDigit()
            if bounds.lowerBound < bounds.upperBound {
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                       in: Double(bounds.lowerBound)...Double(bounds.upperBound), step: 1)
                    .accessibilityLabel(title)
            }
        }
    }

    private func metric(_ title: String, value: String, id: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityIdentifier(id)
    }

    private func compactMetric(_ title: String, value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    private func startCreation() {
        focusedTextID = nil
        editorError = nil
        saveMessage = nil
        let definition = CreationDefinition(id: draftID, name: name, targetID: device.descriptor.id,
                                            when: trigger, actions: actions.map(\.definition), shakeCooldown: shakeCooldown)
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
            do {
                try await runner.start(definition)
                scrollTo("execution")
            }
            catch {
                guard !Task.isCancelled, startToken == token,
                      model.selectedDeviceID == targetID, model.selectionRevision == revision,
                      device.generation == generation else { return }
                if let step = runner.invalidStep, actions.indices.contains(step - 1) {
                    expandedID = actions[step - 1].id
                    scrollTo(actions[step - 1].id.uuidString)
                    editorError = "第 \(step) 步 · \(error.localizedDescription)"
                } else { editorError = error.localizedDescription }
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
        shakeCooldown = CreationDefinition.defaultShakeCooldown
        expandedID = nil
        actions = []
        editorError = nil
        saveMessage = nil
        scrollTo("draft")
    }

    private func appendAction(_ kind: CreationActionDraft.Kind) {
        guard !editingLocked, stepCount + (kind == .branch ? 3 : 1) <= CreationRunner.maximumSteps else { return }
        focusedTextID = nil
        var draft = CreationActionDraft(kind: kind, color: defaultColor)
        if kind == .response { draft.button = buttonNames.first ?? "A" }
        if let previous = actions.last(where: { $0.givesNumber }) {
            draft.number = .step(previous.id)
            if kind == .displayText && (previous.kind == .random || previous.kind == .battery) {
                draft.source = .result
                if previous.kind == .battery { draft.suffix = "%" }
            }
        }
        actions.append(draft)
        expandedID = draft.id
        saveMessage = nil
        scrollTo(draft.id.uuidString)
    }

    private func scrollTo(_ target: String) {
        scrollTarget = target
        scrollRevision = UUID()
    }

    private func fill(_ sample: CreationDefinition) {
        newDraft()
        name = sample.name
        trigger = sample.when
        shakeCooldown = sample.shakeCooldown
        actions = sample.actions.map(CreationActionDraft.init)
    }

    private func fillShake() {
        newDraft()
        name = "摇晃计数"
        trigger = .shake(threshold: 0.35)
        let steps: [CreationAction] = [
            .init(blockID: .incrementCounter),
            .init(blockID: .wait, input: .wait(seconds: 0.5)),
            .init(blockID: .counterAtLeast, input: .minimumCounter(2)),
            .init(blockID: .displayText, input: .text(.number(prefix: ""), color: defaultColor))
        ]
        actions = steps.map(CreationActionDraft.init)
        scrollTo("draft")
    }

    private func fillRobot(_ display: DisplayCapability) {
        newDraft()
        name = "像素机器人"
        let x = display.width / 2, y = display.height / 2
        let drawings: [DisplayAction] = [
            .brightness(100),
            .rectangle(x: x - 56, y: y - 30, width: 112, height: 68, color: .blue, filled: true),
            .rectangle(x: x - 34, y: y - 15, width: 14, height: 14, color: .yellow, filled: true),
            .rectangle(x: x + 20, y: y - 15, width: 14, height: 14, color: .yellow, filled: true),
            .line(x: x - 18, y: y + 19, x2: x + 18, y2: y + 19, color: .white),
            .line(x: x, y: y - 38, x2: x, y2: y - 31, color: .white),
            .pixel(x: x, y: y - 39, color: .red)
        ]
        actions = [CreationActionDraft(kind: .clearDisplay)] + drawings.map {
            CreationActionDraft(CreationAction(blockID: $0.tool.blockID, input: .display($0)))
        }
        scrollTo("draft")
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

    private func saveDraft() {
        focusedTextID = nil
        editorError = nil
        guard let library = model.creationLibrary else {
            editorError = model.creationLibraryError ?? "本机作品库不可用"
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !actions.isEmpty else {
            editorError = "请先填写作品名称并添加积木"
            return
        }
        let definition = CreationDefinition(id: draftID, name: trimmed, targetID: device.descriptor.id,
                                            when: trigger, actions: actions.map(\.definition), shakeCooldown: shakeCooldown)
        do { try library.save(definition); name = trimmed; saveMessage = "已保存到本机" }
        catch { editorError = "保存失败：\(error.localizedDescription)" }
    }

    private func openWork(_ work: SavedCreation) {
        guard !editingLocked else { return }
        newDraft()
        draftID = work.id
        name = work.name
        trigger = work.when
        shakeCooldown = work.shakeCooldown ?? CreationDefinition.defaultShakeCooldown
        actions = work.actions.map(CreationActionDraft.init)
        scrollTo("draft")
    }

    private func deleteWork(_ id: String) {
        do { try model.creationLibrary?.delete(id: id) }
        catch { editorError = "删除失败：\(error.localizedDescription)" }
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
        case .shake: return "摇晃设备"
        case .timer(_, let repeats): return repeats ? "每隔一段时间" : "延时触发一次"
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

private extension StopwatchOperation {
    var title: String {
        switch self {
        case .start: return "开始或继续"
        case .pause: return "暂停"
        case .reset: return "重置"
        case .toggle: return "切换计时"
        }
    }
    var hint: String {
        switch self {
        case .start: return "第一次从零开始，暂停后从上次读数继续。"
        case .pause: return "定格读数，保留已计时间。"
        case .reset: return "停止计时并归零。"
        case .toggle: return "交替开始和暂停。每次开始都从零计时。"
        }
    }
}

private struct CreationActionDraft: Identifiable {
    enum Kind: Equatable {
        case random, branch, response, battery
        case display(DisplayTool)
        case stopwatch, displayText, incrementCounter, clearDisplay, wait, counterAtLeast
        var title: String {
            switch self {
            case .battery: return "读取电量"
            case .random: return "生成随机数"
            case .branch: return "如果满足，否则"
            case .response: return "等待按键"
            case .display(let tool): return tool.title
            case .stopwatch: return "秒表"
            case .displayText: return "显示文字"
            case .incrementCounter: return "手机计数 +1"
            case .clearDisplay: return "清屏"
            case .wait: return "等待"
            case .counterAtLeast: return "计数至少"
            }
        }
    }
    enum Source: String { case result = "步骤结果", literal = "固定文字", counter = "当前计数", elapsedTime = "秒表时间" }
    var operation: StopwatchOperation = .toggle
    var id = UUID()
    var low = 1, high = 6
    var button = "A"
    var timeout = 10.0
    var number: NumberSource = .counter
    var usesResult = false
    var prefix = "", suffix = ""
    var comparison: NumericComparison = .atLeast
    var threshold = 5
    var choices: [CreationActionDraft] = []
    var cost: Int { kind == .branch ? 3 : 1 }
    var givesNumber: Bool { kind == .battery || kind == .random || kind == .incrementCounter || kind == .response }
    var kind: Kind
    var source: Source = .literal
    var text = ""
    var color: DisplayColor = .white
    var x = 20, y = 20, x2 = 100, y2 = 70
    var width = 64, height = 40
    var filled = true
    var brightness = 100
    var waitSeconds = 0.5
    var minimumCounter = 1

    init(kind: Kind, color: DisplayColor = .white) {
        self.kind = kind
        self.color = color
        if kind == .branch {
            choices = ["YES", "NO"].map { value in
                var row = CreationActionDraft(kind: .displayText, color: color)
                row.text = value
                return row
            }
        }
    }

    init(_ action: CreationAction) {
        id = action.stepID ?? UUID()
        switch action.blockID {
        case .batteryLevel: kind = .battery
        case .stopwatch: kind = .stopwatch
        case .incrementCounter: kind = .incrementCounter
        case .clearDisplay: kind = .clearDisplay
        case .wait: kind = .wait
        case .counterAtLeast: kind = .counterAtLeast
        default: kind = .displayText
        }
        switch action.input {
        case .random(let a, let b): kind = .random; low = a; high = b
        case .button(let name, let seconds): kind = .response; button = name; timeout = seconds
        case .delay(let source): kind = .wait; number = source; usesResult = true
        case .branch(let source, let op, let rhs, let yes, let no):
            kind = .branch; number = source; comparison = op; threshold = rhs
            choices = [CreationActionDraft(yes), CreationActionDraft(no)]
        case .stopwatch(let op): operation = op
        case .display(let drawing):
            kind = .display(drawing.tool)
            switch drawing {
            case .brightness(let value): brightness = value
            case .pixel(let x, let y, let color):
                self.x = x; self.y = y; self.color = color
            case .line(let x, let y, let x2, let y2, let color):
                self.x = x; self.y = y; self.x2 = x2; self.y2 = y2; self.color = color
            case .rectangle(let x, let y, let width, let height, let color, let filled):
                self.x = x; self.y = y; self.width = width; self.height = height
                self.color = color; self.filled = filled
            }
        case .text(let binding, let color):
            self.color = color
            switch binding {
            case .literal(let text): self.text = text
            case .number(let value): source = .counter; prefix = value
            case .value(let result, let first, let last):
                source = .result; number = result; prefix = first; suffix = last
            case .elapsedTime: source = .elapsedTime
            }
        case .wait(let seconds): waitSeconds = seconds
        case .minimumCounter(let value): minimumCounter = value
        case .none: break
        }
    }

    var summary: String? {
        switch kind {
        case .battery: return "设备剩余电量（%）"
        case .random: return "\(low) 到 \(high) 之间的整数"
        case .response: return "按 \(button) · 最多等 \(Int(timeout)) 秒"
        case .branch: return "\(comparison.title) \(threshold) · 满足时 \(choices[0].kind.title)，否则 \(choices[1].kind.title)"
        case .stopwatch: return operation.title
        case .displayText: return source == .literal ? (text.isEmpty ? "待输入文字" : text) : source.rawValue
        case .incrementCounter, .clearDisplay: return nil
        case .wait: return usesResult ? "按前面步骤的结果等待" : "\(waitSeconds.formatted(.number.precision(.fractionLength(1)))) 秒"
        case .counterAtLeast: return "达到 \(minimumCounter) 次后继续"
        case .display(.brightness): return "\(brightness) / 255"
        case .display(.pixel): return "\(color.title) · (\(x), \(y))"
        case .display(.line): return "\(color.title) · (\(x), \(y)) → (\(x2), \(y2))"
        case .display(.rectangle): return "\(color.title)\(filled ? "实心" : "描边") · \(width) × \(height) · (\(x), \(y))"
        }
    }

    var definition: CreationAction {
        let step = unkeyed
        return CreationAction(blockID: step.blockID, input: step.input, stepID: id)
    }

    private var unkeyed: CreationAction {
        switch kind {
        case .battery: return .init(blockID: .batteryLevel)
        case .random: return .init(blockID: .randomNumber, input: .random(low, high))
        case .response: return .init(blockID: .waitForButton, input: .button(button, timeout: timeout))
        case .branch: return .init(blockID: .compare, input: .branch(number, comparison, threshold,
            then: choices[0].definition, otherwise: choices[1].definition))
        case .display(let tool):
            let drawing: DisplayAction
            switch tool {
            case .brightness: drawing = .brightness(brightness)
            case .pixel: drawing = .pixel(x: x, y: y, color: color)
            case .line: drawing = .line(x: x, y: y, x2: x2, y2: y2, color: color)
            case .rectangle:
                drawing = .rectangle(x: x, y: y, width: width, height: height, color: color, filled: filled)
            }
            return CreationAction(blockID: tool.blockID, input: .display(drawing))
        case .stopwatch: return CreationAction(blockID: .stopwatch, input: .stopwatch(operation))
        case .incrementCounter: return CreationAction(blockID: .incrementCounter)
        case .clearDisplay: return CreationAction(blockID: .clearDisplay)
        case .wait: return CreationAction(blockID: .wait, input: usesResult ? .delay(number) : .wait(seconds: waitSeconds))
        case .counterAtLeast: return CreationAction(blockID: .counterAtLeast, input: .minimumCounter(minimumCounter))
        case .displayText:
            let binding: TextBinding
            switch source {
            case .literal: binding = .literal(text)
            case .counter: binding = .number(prefix: prefix)
            case .result: binding = .value(number, prefix: prefix, suffix: suffix)
            case .elapsedTime: binding = .elapsedTime
            }
            return CreationAction(blockID: .displayText, input: .text(binding, color: color))
        }
    }
}

private struct ConfirmedDrawing: View {
    let display: DisplayCapability
    let shapes: [DisplayAction]

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / CGFloat(display.width), y: size.height / CGFloat(display.height))
            for shape in shapes {
                switch shape {
                case .pixel(let x, let y, let color):
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color.preview))
                case .line(let x, let y, let x2, let y2, let color):
                    var path = Path()
                    path.move(to: CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5))
                    path.addLine(to: CGPoint(x: CGFloat(x2) + 0.5, y: CGFloat(y2) + 0.5))
                    context.stroke(path, with: .color(color.preview), style: StrokeStyle(lineWidth: 1, lineCap: .square))
                case .rectangle(let x, let y, let width, let height, let color, let filled):
                    let box = CGRect(x: x, y: y, width: width, height: height)
                    if filled || width == 1 || height == 1 {
                        context.fill(Path(box), with: .color(color.preview))
                    } else {
                        context.stroke(Path(box.insetBy(dx: 0.5, dy: 0.5)), with: .color(color.preview), lineWidth: 1)
                    }
                case .brightness: break
                }
            }
        }
        .aspectRatio(CGFloat(display.width) / CGFloat(display.height), contentMode: .fit)
        .background(.black)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本轮已确认图形")
        .accessibilityValue("\(shapes.count)")
        .accessibilityIdentifier("confirmedDrawing")
    }
}

private extension DisplayColor {
    var preview: Color {
        switch self {
        case .black: return .black
        case .white: return .white
        case .red: return .red
        case .green: return .green
        case .blue: return Color(red: 0, green: 0, blue: 1)
        case .yellow: return .yellow
        }
    }
}

private extension NumericComparison {
    var title: String {
        switch self {
        case .less: return "小于"
        case .atMost: return "不超过"
        case .equal: return "等于"
        case .notEqual: return "不等于"
        case .atLeast: return "至少"
        case .greater: return "大于"
        }
    }
}
