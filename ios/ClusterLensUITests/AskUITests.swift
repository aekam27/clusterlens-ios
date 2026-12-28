import XCTest

final class AskUITests: XCTestCase {
    private func launch(captureSetup: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--synthetic-ui", "--ask-setup"]
        app.launch()
        let enter = app.buttons["tryAsk"]
        XCTAssertTrue(enter.waitForExistence(timeout: 10))
        if captureSetup { capture(app, "First launch") }
        enter.tap()
        XCTAssertTrue(app.buttons["askMic"].waitForExistence(timeout: 5))
        return app
    }

    func testSampleRanksCitiesAndShowsUnderlyingQuery() {
        let app = launch(captureSetup: true)
        capture(app, "Ask examples")
        app.buttons["askExample0"].tap()
        let summary = app.staticTexts["askSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.label.contains("city"))
        XCTAssertFalse(app.staticTexts["askAnswer"].exists)
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'MongoDB · aggregate'")).firstMatch
        query.tap()
        let details = app.staticTexts["askQuery"]
        XCTAssertTrue(details.waitForExistence(timeout: 3))
        XCTAssertTrue(details.label.contains("$group"))
        capture(app, "Ask query")
        query.tap()
        app.buttons["askSubmit"].tap()
        let answer = app.staticTexts["askAnswer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 3))
        XCTAssertEqual(answer.label, "Mumbai has 7 orders")
        capture(app, "Ask result")
        app.buttons["New question"].tap()
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(summary.exists)
    }

    func testRemainingSampleReadsRequireReviewAndOpenInspector() {
        let app = launch()
        let answer = app.staticTexts["askAnswer"]
        for (index, operation, headline) in [
            (1, "countDocuments", "10 orders"), (2, "findOne", "Total is 2150"),
            (3, "find", "Showing 3 orders"), (4, "distinct", "5 cities"),
            (5, "aggregate", "Average total by city")
        ] {
            let prompt = app.buttons["askExample\(index)"]
            if !prompt.isHittable { app.swipeUp() }
            prompt.tap()
            XCTAssertTrue(app.staticTexts["askSummary"].waitForExistence(timeout: 5))
            XCTAssertFalse(answer.exists)
            let label = NSPredicate(format: "label == %@", "MongoDB · \(operation)")
            XCTAssertTrue(app.descendants(matching: .any).matching(label).firstMatch.exists)
            app.buttons["askSubmit"].tap()
            XCTAssertTrue(answer.waitForExistence(timeout: 5))
            XCTAssertEqual(answer.label, headline)
            capture(app, "Answer \(operation)")
            if index == 1 {
                if !prompt.isHittable { app.swipeUp() }
                prompt.tap()
                XCTAssertTrue(app.buttons["askSubmit"].waitForExistence(timeout: 4))
                XCTAssertFalse(answer.exists)
            } else if index == 2 {
                let inspect = app.buttons["inspectAskResult"]
                if !inspect.isHittable { app.swipeUp() }
                inspect.tap()
                XCTAssertTrue(app.navigationBars["Read result"].waitForExistence(timeout: 5))
                app.buttons["inspectorNode_0_Value"].tap()
                XCTAssertTrue(app.staticTexts["2150"].waitForExistence(timeout: 4))
                XCTAssertTrue(app.staticTexts["1012"].exists)
                capture(app, "Inspect biggest order")
                app.navigationBars["Read result"].buttons["Done"].tap()
            }
            app.buttons["New question"].tap()
            XCTAssertFalse(answer.exists)
        }
    }

    func testCustomIDCannotAnswerNewestWithoutTime() {
        let app = launch()
        let field = app.descendants(matching: .any).matching(identifier: "askInput").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("Show the newest 5 orders")
        XCTAssertFalse(app.staticTexts["askSummary"].exists)
        app.buttons["askSubmit"].tap()
        let issue = app.staticTexts["askIssue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertTrue(issue.label.contains("can’t tell when"))
        XCTAssertFalse(app.staticTexts["askAnswer"].exists)
        capture(app, "Unknown order for custom IDs")
    }

    func testTypedCountCanBeEditedAndWriteIsRejected() {
        let app = launch()
        let field = app.descendants(matching: .any).matching(identifier: "askInput").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("How many paid orders are over 500?")
        XCTAssertTrue(app.staticTexts["askSummary"].waitForExistence(timeout: 4))
        let submit = app.buttons["askSubmit"]
        submit.tap()
        let answer = app.staticTexts["askAnswer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 3))
        XCTAssertEqual(answer.label, "7 orders")
        capture(app, "Typed count")
        app.buttons["New question"].tap()
        field.tap()
        field.typeText("Delete all orders")
        submit.tap()
        XCTAssertTrue(app.staticTexts["askIssue"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["askIssue"].label.contains("only read"))
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.staticTexts["askSummary"].exists)
        capture(app, "Write refused")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let file = XCTAttachment(screenshot: app.screenshot())
        file.name = name; file.lifetime = .keepAlways; add(file)
    }
}

extension AskUITests {
    func testFieldPickerFillsAQuestionWithoutRunningIt() {
        let app = launch()
        let fields = app.buttons["askFields"]
        if !fields.isHittable { app.swipeUp() }
        fields.tap()
        let city = app.buttons["askField_city"]
        XCTAssertTrue(city.waitForExistence(timeout: 4))
        capture(app, "Explore fields")
        city.tap()
        capture(app, "Field actions")
        app.buttons["suggest_Count documents by city"].tap()
        XCTAssertTrue(app.staticTexts["askSummary"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["askAnswer"].exists)
        app.buttons["askSubmit"].tap()
        XCTAssertTrue(app.staticTexts["askAnswer"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["askAnswer"].label, "Count by city")
    }
}
