import XCTest

/// v0.2 When–Do 的追加验收。所有作品均从空草稿经编辑器搭建，不使用示例模板。
/// A/B 事件经原有实验页的 Mock 协议回路产生；普通 tab 切换不能停止作品。
/// creationState 的可访问值：已停止 / 运行中 / 失败（执行中仍属于运行中）。
/// creationLastConfirmation 的值是设备已确认的原始文字；初始值为“尚无设备确认”。
final class CreationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testBuildHelloFromEmptyDraftFiltersButtonAndStops() throws {
        connectMock()
        openCreations()
        newEmptyDraft()
        selectTrigger("button-A")
        addDisplayAction(index: 0, source: "literal", text: "Hello")
        expectValue("1", for: "creationActionCount")
        runCreation()

        for id in ["creationTriggerPicker", "creationAddAction", "creationNewDraft", "creationText-0"] {
            let editor = element(id)
            scrollTo(editor)
            XCTAssertTrue(editor.exists)
            XCTAssertFalse(editor.isEnabled, "运行中的草稿不能编辑：\(id)")
        }

        pressMockButton("B")
        expectStableValue("0", for: "creationStartedCount")
        expectValue("0", for: "creationCompletedCount")
        expectValue("尚无设备确认", for: "creationLastConfirmation")

        pressMockButton("A")
        expectCompletedText("Hello", completed: 1, started: 1)
        tap("creationStop")
        expectValue("已停止", for: "creationState")
        pressMockButton("A")
        expectStableValue("1", for: "creationStartedCount")
        expectValue("1", for: "creationCompletedCount")
        expectValue("Hello", for: "creationLastConfirmation")
        attachScreenshot("作品-Hello-按钮筛选与停止")
    }

    func testCounterUsesOrderedIncrementAndSharedDisplayAction() throws {
        connectMock()
        openCreations()
        newEmptyDraft()
        selectTrigger("button-A")

        tap("creationAddAction")
        tap("creationAddAction-incrementCounter")
        addDisplayAction(index: 1, source: "counter")
        expectValue("2", for: "creationActionCount")
        runCreation()
        expectValue("0", for: "creationCounter")

        pressMockButton("A")
        expectCompletedText("1", completed: 1, started: 1)
        expectValue("1", for: "creationCounter")
        pressMockButton("A")
        expectCompletedText("2", completed: 2, started: 2)
        expectValue("2", for: "creationCounter")
        tap("creationStop")
        expectValue("已停止", for: "creationState")
        attachScreenshot("作品-同一机制组合计数与显示")
    }

    func testSwitchingToEInkStopsOldCreationAndAllowsOnlyManualTrigger() throws {
        connectMock()
        openCreations()
        newEmptyDraft()
        selectTrigger("button-A")
        addDisplayAction(index: 0, source: "literal", text: "Hello")
        runCreation()
        pressMockButton("A")
        expectCompletedText("Hello", completed: 1, started: 1)

        app.tabBars.buttons["设备"].tap()
        tap("addMockEInk")
        expectTarget(containing: "Mock E-Ink")
        expectValue("已就绪", for: "connectionState")
        openCreations()
        expectTarget(containing: "Mock E-Ink")
        expectValue("已停止", for: "creationState")
        expectValue("尚无设备确认", for: "creationLastConfirmation")
        newEmptyDraft()

        tap("creationTriggerPicker")
        let manual = app.buttons["creationTriggerOption-manual"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        let options = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "creationTriggerOption-"
        )).allElementsBoundByIndex
        XCTAssertEqual(Set(options.map(\.identifier)), Set(["creationTriggerOption-manual"]))
        XCTAssertFalse(app.buttons["creationTriggerOption-button-A"].exists)
        XCTAssertFalse(app.buttons["creationTriggerOption-button-B"].exists)
        manual.tap()

        let text = "你好，墨水屏！"
        addDisplayAction(index: 0, source: "literal", text: text)
        expectValue("1", for: "creationActionCount")
        runCreation()
        tap("creationManualTrigger")
        expectCompletedText(text, completed: 1, started: 1)
        XCTAssertTrue(element("mockBanner").exists)

        // 独立到原有实验页检查设备事件形成的预览，不能只相信作品页的成功文案。
        app.tabBars.buttons["实验"].tap()
        expectTarget(containing: "Mock E-Ink")
        let preview = element("mockDisplayContent")
        scrollTo(preview)
        expectation(for: NSPredicate(format: "label == %@ OR value == %@", text, text), evaluatedWith: preview)
        waitForExpectations(timeout: 5)
        attachScreenshot("作品-墨水屏真实虚拟后端确认")
        openCreations()
        tap("creationStop")
        expectValue("已停止", for: "creationState")
    }

    func testTimeoutFailsWithoutSuccessOrReplayAfterReconnect() throws {
        connectMock(extraArguments: ["--mock-timeout"])
        openCreations()
        newEmptyDraft()
        selectTrigger("button-A")
        addDisplayAction(index: 0, source: "literal", text: "Hello")
        runCreation()
        pressMockButton("A")

        expectValue("失败", for: "creationState", timeout: 8)
        expectStableValue("1", for: "creationStartedCount")
        expectValue("0", for: "creationCompletedCount")
        expectValue("尚无设备确认", for: "creationLastConfirmation")
        let error = element("creationError")
        scrollTo(error)
        XCTAssertTrue(error.exists)
        XCTAssertTrue(error.label.contains("超时"), "执行失败必须可见，不能写入即成功")
        attachScreenshot("作品-超时失败未计完成")

        app.tabBars.buttons["设备"].tap()
        tap("disconnect")
        expectValue("未连接", for: "connectionState")
        tap("reconnectDevice")
        expectValue("已就绪", for: "connectionState")
        openCreations()
        expectValue("已停止", for: "creationState")
        expectStableValue("1", for: "creationStartedCount")
        expectValue("0", for: "creationCompletedCount")
        expectValue("尚无设备确认", for: "creationLastConfirmation")

        // 重连之后的新按键也不能启动旧作品；必须由用户重新点击运行。
        pressMockButton("A")
        expectStableValue("1", for: "creationStartedCount")
        expectValue("0", for: "creationCompletedCount")
        expectValue("已停止", for: "creationState")
        attachScreenshot("作品-重连后未自动恢复或重放")
    }

    private func connectMock(extraArguments: [String] = []) {
        app.launchArguments = ["--mock", "--uitesting"] + extraArguments
        app.launch()
        XCTAssertTrue(app.buttons["scan"].waitForExistence(timeout: 5))
        tap("scan")
        let discovered = app.buttons["connectDevice"].firstMatch
        XCTAssertTrue(discovered.waitForExistence(timeout: 5))
        scrollTo(discovered)
        discovered.tap()
        expectValue("已就绪", for: "connectionState")
    }

    private func openCreations() {
        let tab = app.tabBars.buttons["作品"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.tap()
        XCTAssertTrue(element("targetDevice").exists)
        XCTAssertTrue(element("mockBanner").exists)
    }

    private func newEmptyDraft() {
        tap("creationNewDraft")
        expectValue("已停止", for: "creationState")
        expectValue("0", for: "creationActionCount")
        let run = element("creationRun")
        scrollTo(run)
        XCTAssertTrue(run.exists)
        XCTAssertFalse(run.isEnabled, "空草稿不能运行")
    }

    private func selectTrigger(_ trigger: String) {
        tap("creationTriggerPicker")
        tap("creationTriggerOption-\(trigger)")
    }

    private func addDisplayAction(index: Int, source: String, text: String? = nil) {
        tap("creationAddAction")
        tap("creationAddAction-displayText")
        tap("creationTextSource-\(index)")
        tap("creationTextSourceOption-\(index)-\(source)")
        if let text { replaceText(text, in: "creationText-\(index)") }
    }

    private func runCreation() {
        tap("creationRun")
        expectValue("运行中", for: "creationState")
    }

    private func pressMockButton(_ name: String) {
        app.tabBars.buttons["实验"].tap()
        tap("mockButton\(name)")
        openCreations()
    }

    private func expectCompletedText(_ text: String, completed: Int, started: Int) {
        expectValue("\(completed)", for: "creationCompletedCount")
        expectValue("\(started)", for: "creationStartedCount")
        expectValue(text, for: "creationLastConfirmation")
        expectValue("运行中", for: "creationState")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ id: String) {
        let control = element(id)
        scrollTo(control)
        XCTAssertTrue(control.waitForExistence(timeout: 5), "缺少控件：\(id)")
        XCTAssertTrue(control.isEnabled, "控件应当可操作：\(id)")
        control.tap()
    }

    private func replaceText(_ text: String, in id: String) {
        let field = element(id)
        scrollTo(field)
        XCTAssertTrue(field.exists)
        field.tap()
        if let existing = field.value as? String, existing != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "输入框必须保留用户实际输入")
        let done = app.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }
    }

    private func expectValue(_ value: String, for id: String, timeout: TimeInterval = 5) {
        let target = element(id)
        scrollTo(target)
        XCTAssertTrue(target.exists, "缺少可观测状态：\(id)")
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: target)
        waitForExpectations(timeout: timeout)
    }

    /// 负向验收保留观察窗口，避免在尚未消费事件的一瞬间就误判“没有执行”。
    private func expectStableValue(_ value: String, for id: String) {
        expectValue(value, for: id)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", value), object: element(id))
        changed.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 1.2), .completed,
                       "不应出现自动重试、错误触发或停止后的执行：\(id)")
    }

    private func expectTarget(containing name: String) {
        let target = element("targetDevice")
        XCTAssertTrue(target.exists)
        expectation(for: NSPredicate(format: "label CONTAINS %@", name), evaluatedWith: target)
        waitForExpectations(timeout: 5)
    }

    private func scrollTo(_ target: XCUIElement) {
        if target.exists && target.isHittable { return }
        for _ in 0..<6 {
            app.swipeUp()
            if target.exists && target.isHittable { return }
        }
        for _ in 0..<6 {
            app.swipeDown()
            if target.exists && target.isHittable { return }
        }
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
