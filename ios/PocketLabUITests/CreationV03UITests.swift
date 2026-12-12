import XCTest

final class CreationV03UITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testSaveReopenAndRunFourStepWorkAfterRelaunch() throws {
        let workName = "已保存作品-\(UUID().uuidString.prefix(6))"
        connectMock()
        app.tabBars.buttons["作品"].tap()
        tap("creationNewDraft")
        let name = app.textFields["creationName"]
        name.tap()
        let original = name.value as? String ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: original.count) + workName)
        tap("creationAddAction"); tap("creationAddAction-incrementCounter")
        tap("creationAddAction"); tap("creationAddAction-counterAtLeast")
        tap("creationAddAction"); tap("creationAddAction-wait")
        tap("creationAddAction"); tap("creationAddAction-displayText")
        let text = app.textFields["creationText-3"]
        text.tap(); text.typeText("Saved")
        tap("creationSave")
        XCTAssertTrue(app.staticTexts["已保存到本机"].waitForExistence(timeout: 5))
        tap("creationNewDraft")
        tap("creationLibraryWork-\(workName)")
        XCTAssertEqual(app.textFields["creationName"].value as? String, workName)
        XCTAssertEqual(element("creationActionCount").value as? String, "4")
        tap("creationRun")
        tap("creationManualTrigger")
        let confirmation = element("creationLastConfirmation")
        let predicate = NSPredicate(format: "value == %@", "Saved")
        expectation(for: predicate, evaluatedWith: confirmation)
        waitForExpectations(timeout: 8)
        tap("creationStop")

        app.terminate()
        connectMock()
        app.tabBars.buttons["作品"].tap()
        tap("creationLibraryWork-\(workName)")
        XCTAssertEqual(app.textFields["creationName"].value as? String, workName)
        XCTAssertEqual(element("creationActionCount").value as? String, "4")
        XCTAssertEqual(element("creationState").value as? String, "已停止")
    }

    private func connectMock() {
        app.launchArguments = ["--mock", "--uitesting"]
        app.launch()
        tap("scan")
        let found = app.buttons["connectDevice"].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5))
        found.tap()
        let ready = element("connectionState")
        expectation(for: NSPredicate(format: "value == %@", "已就绪"), evaluatedWith: ready)
        waitForExpectations(timeout: 8)
    }

    private func tap(_ id: String) {
        let item = element(id)
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Missing \(id)")
        for _ in 0..<5 where !item.isHittable { app.swipeUp() }
        item.tap()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }
}
