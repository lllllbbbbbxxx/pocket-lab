import XCTest

final class PocketLabUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func connectMock(extraArguments: [String] = []) {
        app.launchArguments = ["--mock", "--uitesting"] + extraArguments
        app.launch()
        XCTAssertTrue(app.buttons["scan"].waitForExistence(timeout: 5))
        app.buttons["scan"].tap()
        let device = app.buttons["connectDevice"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5))
        device.tap()
        let ready = NSPredicate(format: "value == %@", "已就绪")
        expectation(for: ready, evaluatedWith: app.descendants(matching: .any)["connectionState"])
        waitForExpectations(timeout: 5)
    }

    func testT01T05T11T12T13T14MockEndToEnd() throws {
        connectMock()
        XCTAssertTrue(app.staticTexts["mockBanner"].exists)
        app.tabBars.buttons["实验"].tap()
        app.buttons["sendText"].tap()
        let confirmed = NSPredicate(format: "label CONTAINS %@", "设备已确认：文字成功")
        expectation(for: confirmed, evaluatedWith: app.staticTexts["screenStatus"])
        waitForExpectations(timeout: 5)
        app.buttons["clearDisplay"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "清屏成功"), evaluatedWith: app.staticTexts["screenStatus"])
        waitForExpectations(timeout: 5)
        scrollTo(app.buttons["mockButtonA"])
        app.buttons["mockButtonA"].tap()
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: app.descendants(matching: .any)["buttonCount"])
        waitForExpectations(timeout: 5)
        scrollTo(app.buttons["toggleIMU"])
        app.buttons["toggleIMU"].tap()
        expectation(for: NSPredicate(format: "label == %@", "停止采集"), evaluatedWith: app.buttons["toggleIMU"])
        waitForExpectations(timeout: 5)
        let sampleCount = app.descendants(matching: .any)["sampleCount"]
        scrollTo(sampleCount)
        expectation(for: NSPredicate { value, _ in
            guard let element = value as? XCUIElement, let text = element.value as? String,
                  let count = Int(text) else { return false }
            return count > 0 && count <= 120
        }, evaluatedWith: sampleCount)
        waitForExpectations(timeout: 5)
        attachScreenshot("运动采集-模拟")
        app.tabBars.buttons["控制台"].tap()
        app.buttons["ping"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "往返"), evaluatedWith: app.staticTexts["pingStatus"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.staticTexts["pingStatus"].label.contains("模拟"))
        attachScreenshot("控制台-模拟")
        app.tabBars.buttons["实验"].tap()
        scrollTo(app.buttons["toggleIMU"])
        app.buttons["toggleIMU"].tap()
        expectation(for: NSPredicate(format: "label == %@", "采集已停止"), evaluatedWith: app.staticTexts["motionStatus"])
        waitForExpectations(timeout: 5)
        app.tabBars.buttons["设备"].tap()
        scrollTo(app.buttons["disconnect"])
        app.buttons["disconnect"].tap()
        expectation(for: NSPredicate(format: "value == %@", "未连接"), evaluatedWith: app.descendants(matching: .any)["connectionState"])
        waitForExpectations(timeout: 5)
    }

    func testT06NoDeviceResponseShowsFailure() throws {
        connectMock(extraArguments: ["--mock-timeout"])
        app.tabBars.buttons["实验"].tap()
        app.buttons["sendText"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "失败："), evaluatedWith: app.staticTexts["screenStatus"])
        waitForExpectations(timeout: 7)
        XCTAssertFalse(app.staticTexts["screenStatus"].label.contains("成功"))
        attachScreenshot("超时失败-模拟故障")
    }

    private func scrollTo(_ element: XCUIElement) {
        if element.exists && element.isHittable { return }
        for _ in 0..<6 {
            app.swipeUp()
            if element.exists && element.isHittable { return }
        }
        for _ in 0..<6 {
            app.swipeDown()
            if element.exists && element.isHittable { return }
        }
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
