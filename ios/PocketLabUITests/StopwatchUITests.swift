import XCTest

final class StopwatchUITests: XCTestCase {
    func testShakeStopwatch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mock", "--uitesting"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func tap(_ id: String) {
            XCTAssertTrue(item(id).waitForExistence(timeout: 10), id)
            item(id).tap()
        }
        func check(_ id: String, _ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: item(id))
            waitForExpectations(timeout: 12)
        }
        tap("scan")
        tap("connectDevice")
        check("connectionState", "已就绪")
        app.tabBars.buttons["作品"].tap()
        tap("creationNewDraft")
        tap("填入示例")
        tap("creationShakeStopwatch")
        check("creationActionCount", "2")
        tap("creationRun")
        check("stopwatchState", "待开始")
        tap("simulateShake")
        check("stopwatchState", "计时中")
        check("creationCompletedCount", "1")
        Thread.sleep(forTimeInterval: 1.1)
        let live = try XCTUnwrap(item("creationLastConfirmation").value as? String)
        XCTAssertTrue(live.hasSuffix("s"))
        XCTAssertNotEqual(live, "0.00s")
        tap("simulateShake")
        check("creationCompletedCount", "2")
        check("stopwatchState", "已暂停")
        let frozen = try XCTUnwrap(item("creationLastConfirmation").value as? String)
        XCTAssertTrue(frozen.hasSuffix("s"))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(item("creationLastConfirmation").value as? String, frozen)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "ShakeStopwatch"
        capture.lifetime = .keepAlways
        add(capture)
        tap("simulateShake")
        check("stopwatchState", "计时中")
        check("creationCompletedCount", "3")
        tap("creationStop")
        check("creationState", "已停止")
        XCTAssertFalse(item("simulateShake").exists)
    }
}
