import XCTest

final class NavigationUITests: XCTestCase {
    func testNavigateAndInspect() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        func capture(_ name: String) {
            let file = XCTAttachment(screenshot: app.screenshot())
            file.name = name
            file.lifetime = .keepAlways
            add(file)
        }
        XCTAssertTrue(app.buttons["chooseReal"].waitForExistence(timeout: 5))
        capture("Start")
        app.tabBars.buttons["实验"].tap()
        app.buttons["goToDevices"].tap()
        app.buttons["chooseMock"].tap()
        app.buttons["scan"].tap()
        let row = app.buttons["connectDevice"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let state = app.descendants(matching: .any)["connectionState"].firstMatch
        expectation(for: NSPredicate(format: "value == %@", "已就绪"), evaluatedWith: state)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(app.buttons["connectDevice"].exists)
        capture("Devices")
        app.buttons["deviceDetails"].tap()
        XCTAssertTrue(app.staticTexts["显示尺寸"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["实验"].tap()
        XCTAssertTrue(app.buttons["sendText"].exists)
        capture("Experiments")
        app.tabBars.buttons["作品"].tap()
        XCTAssertTrue(app.buttons["creationTriggerPicker"].exists)
        XCTAssertFalse(app.buttons["creationManualTrigger"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["creationStartedCount"].exists)
        capture("Editor")
        app.tabBars.buttons["控制台"].tap()
        XCTAssertTrue(app.buttons["ping"].exists)
        XCTAssertFalse(app.buttons["primitiveCommand"].exists)
        let filter = app.segmentedControls["logFilter"]
        filter.buttons["连接"].tap()
        XCTAssertTrue(filter.buttons["连接"].isSelected)
        capture("Logs")
        filter.buttons["错误"].tap()
        XCTAssertTrue(filter.buttons["错误"].isSelected)
    }
}
