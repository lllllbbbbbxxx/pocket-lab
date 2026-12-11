import XCTest

/// 新设备架构的追加验收；保留 PocketLabUITests 中原有的 BLE / Mock 契约。
/// Mock E-Ink 的屏幕内容必须来自设备执行结果，不能直接回显输入框。
final class DeviceArchitectureUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testEInkUsesSharedTextActionAndDisplaysExecutedHello() throws {
        launchAndAddEInk()
        app.tabBars.buttons["实验"].tap()
        expectTarget(containing: "Mock E-Ink")

        replaceDisplayText(with: "Hello")
        sendAndExpectExecutedText("Hello")
        attachScreenshot("墨水屏-Hello执行确认")
    }

    func testEInkDoesNotExposeUnsupportedControlsAnywhereInLists() throws {
        launchAndAddEInk()
        app.tabBars.buttons["实验"].tap()
        expectTarget(containing: "Mock E-Ink")

        // List 会延迟创建屏幕外的元素，因此在完整双向滚动期间反复检查。
        assertAbsentThroughoutList(
            identifiers: ["buttonSection", "motionSection", "buttonCount", "mockButtonA",
                          "mockButtonB", "toggleIMU", "sampleCount", "clearDisplay"],
            exactLabels: ["按键", "运动"]
        )

        app.tabBars.buttons["控制台"].tap()
        expectTarget(containing: "Mock E-Ink")
        assertAbsentThroughoutList(
            identifiers: ["ping", "primitiveCommand"],
            exactLabels: ["基础指令示例"]
        )
        attachScreenshot("墨水屏-不支持的功能未展示")
    }

    func testSwitchingTargetsPreservesStickStateAndIsolatesEInkResult() throws {
        app.launchArguments = ["--mock", "--uitesting"]
        app.launch()
        let scan = app.buttons["scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scrollTo(scan)
        scan.tap()
        let device = app.buttons["connectDevice"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        scrollTo(device)
        device.tap()
        expectReady()

        let target = element("targetDevice")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let stickName = target.label
        XCTAssertFalse(stickName.isEmpty)
        XCTAssertFalse(stickName.contains("Mock E-Ink"))
        let stickRow = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "selectDevice-", stickName
        )).firstMatch
        scrollTo(stickRow)
        XCTAssertTrue(stickRow.exists, "已连接的 Stick 必须保留在可选目标列表中")
        let stickSelectionID = stickRow.identifier
        XCTAssertTrue(stickSelectionID.hasPrefix("selectDevice-"))

        app.tabBars.buttons["实验"].tap()
        let pressA = app.buttons["mockButtonA"]
        scrollTo(pressA)
        pressA.tap()
        expectValue("1", for: "buttonCount")

        app.tabBars.buttons["设备"].tap()
        addAndSelectEInk()
        app.tabBars.buttons["实验"].tap()
        replaceDisplayText(with: "Ink only")
        sendAndExpectExecutedText("Ink only")

        app.tabBars.buttons["设备"].tap()
        let originalStick = app.buttons[stickSelectionID]
        scrollTo(originalStick)
        XCTAssertTrue(originalStick.exists)
        originalStick.tap()
        expectTarget(containing: stickName)

        app.tabBars.buttons["实验"].tap()
        expectTarget(containing: stickName)
        let screenStatus = app.staticTexts["screenStatus"]
        scrollTo(screenStatus)
        XCTAssertTrue(screenStatus.exists)
        XCTAssertFalse(screenStatus.label.contains("成功"), "墨水屏的成功结果不能显示在 Stick 页面")
        XCTAssertFalse(screenStatus.label.contains("Ink only"))
        let preview = element("mockDisplayContent")
        if preview.exists {
            XCTAssertNotEqual(preview.label, "Ink only")
            XCTAssertNotEqual(preview.value as? String, "Ink only")
        }
        let count = element("buttonCount")
        scrollTo(count)
        expectValue("1", for: "buttonCount")
        attachScreenshot("切回Stick-原按键计数保留")
    }

    func testEInkAcceptsChineseAndOffersOnlyBlackAndWhite() throws {
        launchAndAddEInk()
        app.tabBars.buttons["实验"].tap()

        let picker = element("textColorPicker")
        scrollTo(picker)
        XCTAssertTrue(picker.exists)
        picker.tap()
        let black = app.buttons["textColorOption-black"]
        let white = app.buttons["textColorOption-white"]
        XCTAssertTrue(black.waitForExistence(timeout: 5))
        XCTAssertTrue(white.exists)
        let options = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "textColorOption-"
        )).allElementsBoundByIndex
        XCTAssertEqual(Set(options.map(\.identifier)),
                       Set(["textColorOption-black", "textColorOption-white"]))
        for unsupported in ["红色", "绿色", "蓝色", "黄色"] {
            XCTAssertFalse(app.buttons[unsupported].exists)
        }
        black.tap()

        let chinese = "你好，口袋实验室！"
        replaceDisplayText(with: chinese)
        sendAndExpectExecutedText(chinese)
        attachScreenshot("墨水屏-中文实际执行结果")
    }

    private func launchAndAddEInk() {
        app.launchArguments = ["--uitesting"]
        app.launch()
        addAndSelectEInk()
    }

    private func addAndSelectEInk() {
        let add = app.buttons["addMockEInk"]
        scrollTo(add)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        expectTarget(containing: "Mock E-Ink")
        expectReady()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func expectTarget(containing name: String) {
        let target = element("targetDevice")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label CONTAINS %@", name), evaluatedWith: target)
        waitForExpectations(timeout: 5)
    }

    private func expectReady() {
        expectValue("已就绪", for: "connectionState")
    }

    private func expectValue(_ value: String, for identifier: String) {
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element(identifier))
        waitForExpectations(timeout: 5)
    }

    private func replaceDisplayText(with text: String) {
        let field = element("displayText")
        scrollTo(field)
        XCTAssertTrue(field.exists)
        field.tap()
        if let existing = field.value as? String, existing != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        field.typeText(text)
        let done = app.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }
    }

    private func sendAndExpectExecutedText(_ text: String) {
        let send = app.buttons["sendText"]
        scrollTo(send)
        XCTAssertTrue(send.exists)
        send.tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "设备已确认：文字成功"),
                    evaluatedWith: app.staticTexts["screenStatus"])
        waitForExpectations(timeout: 5)
        let executed = element("mockDisplayContent")
        scrollTo(executed)
        XCTAssertTrue(executed.exists)
        expectation(for: NSPredicate(format: "label == %@ OR value == %@", text, text),
                    evaluatedWith: executed)
        waitForExpectations(timeout: 5)
    }

    private func assertAbsentThroughoutList(identifiers: [String], exactLabels: [String]) {
        func check() {
            for identifier in identifiers {
                XCTAssertFalse(element(identifier).exists, "文字设备不应展示 \(identifier)")
            }
            for label in exactLabels {
                XCTAssertFalse(app.staticTexts[label].exists, "文字设备不应展示 \(label) 区域")
            }
        }
        check()
        for _ in 0..<6 { app.swipeUp(); check() }
        for _ in 0..<6 { app.swipeDown(); check() }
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
