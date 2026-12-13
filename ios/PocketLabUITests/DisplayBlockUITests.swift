import XCTest

final class DisplayBlockUITests: XCTestCase {
    func testRobot() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mock", "--uitesting"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func tap(_ id: String) {
            let button = item(id)
            XCTAssertTrue(button.waitForExistence(timeout: 5), id)
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            button.tap()
        }
        func expectValue(_ id: String, _ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: item(id))
            waitForExpectations(timeout: 8)
        }
        tap("scan")
        tap("connectDevice")
        expectValue("connectionState", "已就绪")
        app.tabBars.buttons["作品"].tap()
        tap("creationNewDraft")
        tap("creationAddAction")
        tap("creationAddAction-drawRectangle")
        expectValue("creationActionCount", "1")
        XCTAssertTrue(app.switches["填充矩形"].firstMatch.waitForExistence(timeout: 4))
        tap("creationNewDraft")
        tap("填入示例")
        tap("creationRobot")
        expectValue("creationActionCount", "8")
        tap("creationRun")
        tap("creationManualTrigger")
        expectValue("creationCompletedCount", "1")
        expectValue("creationLastConfirmation", "画点")
        XCTAssertTrue(item("confirmedDrawing").waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Robot"
        capture.lifetime = .keepAlways
        add(capture)
        tap("creationStop")
    }
}
