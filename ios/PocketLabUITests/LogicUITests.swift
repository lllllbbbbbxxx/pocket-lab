import XCTest

final class LogicUITests: XCTestCase {
    func testPlayTemplates() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mock","--uitesting"]
        app.launch()
        func item(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
        func tap(_ id: String) {
            XCTAssertTrue(item(id).waitForExistence(timeout: 12),id)
            item(id).tap()
        }
        func check(_ id: String,_ value: String) {
            expectation(for: NSPredicate(format:"value == %@",value),evaluatedWith:item(id))
            waitForExpectations(timeout:12)
        }
        tap("scan")
        tap("connectDevice")
        check("connectionState","已就绪")
        app.tabBars.buttons["作品"].tap()
        for sample in ["creationDice","creationExercise","creationReaction"] {
            tap("填入示例")
            tap(sample)
            tap("creationRun")
            if sample == "creationReaction" {
                tap("creationManualTrigger")
                tap("simulateResponse")
            } else { tap("simulateShake") }
            check("creationCompletedCount","1")
            let result = try XCTUnwrap(item("creationLastConfirmation").value as? String)
            if sample == "creationDice" { XCTAssertTrue((1...6).contains(Int(result) ?? 0)) }
            if sample == "creationExercise" { XCTAssertEqual(result,"1/5") }
            if sample == "creationReaction" { XCTAssertTrue(result.hasSuffix("ms")) }
            let image = XCTAttachment(screenshot:app.screenshot())
            image.name = sample
            image.lifetime = .keepAlways
            add(image)
            tap("creationStop")
        }
    }
}
