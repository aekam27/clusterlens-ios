import XCTest

final class ResultsWorkflowTests: XCTestCase {
    func testColumnsNestedInspectorAndNextPageWithFictionalData() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--synthetic-ui"]
        app.launch()
        XCTAssertTrue(app.staticTexts["fixture_store"].waitForExistence(timeout: 10))
        app.staticTexts["fixture_store"].tap()
        app.staticTexts["orders"].tap()
        let columns = app.buttons["resultColumns"]
        XCTAssertTrue(columns.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["ID order · _id descending"].exists)
        XCTAssertFalse(app.staticTexts["Newest first · _id"].exists)
        XCTAssertTrue(app.buttons["resultCell_0_item"].exists)
        XCTAssertTrue(app.buttons["resultCell_0_item"].label.contains("Fixture order 41"))
        capture(app, "Actual collection results — fictional data")
        columns.tap()
        app.buttons["resultColumn_status"].tap()
        columns.tap()
        app.buttons["resultColumn_tags"].tap()
        let tags = app.buttons["resultCell_0_tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 5))
        tags.tap()
        let array = app.buttons["inspectorNode_0_Value"]
        XCTAssertTrue(array.waitForExistence(timeout: 5))
        array.tap()
        XCTAssertTrue(app.staticTexts["\"Fictional\""].waitForExistence(timeout: 5))
        capture(app, "Actual nested array inspector — fictional data")
        app.buttons["Done"].tap()
        app.buttons["inspectRecord_0"].tap()
        XCTAssertTrue(app.buttons["inspectorNode_0_Value"].waitForExistence(timeout: 5))
        app.buttons["inspectorNode_0_Value"].tap()
        app.buttons["inspectorNode_1_customer"].tap()
        XCTAssertTrue(app.staticTexts["\"Cedar Hill\""].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["null"].exists)
        capture(app, "Actual object inspector — null remains distinct")
        app.buttons["Done"].tap()
        let next = app.buttons["Next page"]
        // Inspecting a lower cell can leave the list scrolled. XCUI may call a
        // clipped control "hittable" even while its center lies behind navigation.
        let navigation = app.navigationBars.firstMatch
        for _ in 0..<3 where !next.isHittable || next.frame.minY < navigation.frame.maxY + 8 {
            app.swipeDown()
        }
        XCTAssertTrue(next.isHittable)
        XCTAssertGreaterThanOrEqual(next.frame.minY, navigation.frame.maxY + 8)
        next.tap()
        let secondPage = app.buttons["resultCell_0_item"]
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        let updated = NSPredicate(format: "label CONTAINS %@", "Fixture order 21")
        expectation(for: updated, evaluatedWith: secondPage)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["resultCell_0_tags"].exists, "Display columns survive page replacement")
        XCTAssertFalse(app.buttons["resultCell_0_status"].exists)
        capture(app, "Actual next page — chosen columns preserved")
        app.terminate()
    }

    func testColumnsSurviveLeavingCollectionAndExplicitReset() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--synthetic-ui"]
        app.launch()
        XCTAssertTrue(app.staticTexts["fixture_store"].waitForExistence(timeout: 10))
        app.staticTexts["fixture_store"].tap()
        app.staticTexts["orders"].tap()
        let columns = app.buttons["resultColumns"]
        XCTAssertTrue(columns.waitForExistence(timeout: 10))
        columns.tap(); app.buttons["resultColumn_status"].tap()
        columns.tap(); app.buttons["resultColumn_tags"].tap()
        XCTAssertTrue(app.buttons["resultCell_0_tags"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["BackButton"].tap()
        XCTAssertTrue(app.staticTexts["orders"].waitForExistence(timeout: 5))
        app.staticTexts["orders"].tap()
        XCTAssertTrue(columns.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["resultCell_0_tags"].exists)
        XCTAssertFalse(app.buttons["resultCell_0_status"].exists)
        XCTAssertTrue(app.staticTexts["resultColumnStorageStatus"].label.contains("remembered"))
        capture(app, "Reopened collection keeps chosen columns — fictional data")
        columns.tap(); app.buttons["resetDisplayColumns"].tap()
        XCTAssertTrue(app.buttons["resultCell_0_status"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["resultCell_0_tags"].exists)
        XCTAssertTrue(app.staticTexts["resultColumnStorageStatus"].label.contains("Automatic"))
        app.navigationBars.buttons["BackButton"].tap()
        app.staticTexts["orders"].tap()
        XCTAssertTrue(columns.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["resultCell_0_status"].exists)
        XCTAssertFalse(app.buttons["resultCell_0_tags"].exists)
        capture(app, "Reset persists on reopen — automatic columns")
        app.terminate()
    }

    func testExplainFromFilterEditorShowsWinningIndexAndRawPlan() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--synthetic-ui"]
        app.launch()
        XCTAssertTrue(app.staticTexts["fixture_store"].waitForExistence(timeout: 10))
        app.staticTexts["fixture_store"].tap()
        app.staticTexts["orders"].tap()
        XCTAssertTrue(app.buttons["resultColumns"].waitForExistence(timeout: 10))
        app.buttons["Filter & export"].tap()
        func reveal(_ control: XCUIElement) {
            let top = app.navigationBars.firstMatch.frame.maxY + 8
            for _ in 0..<6 {
                // iPad can show tabs in the navigation bar, above the form.
                let tabs = app.tabBars.firstMatch
                let formEnd = tabs.exists && tabs.frame.minY > top ? tabs.frame.minY : app.frame.maxY
                let bottom = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : formEnd
                if control.exists && control.isHittable && control.frame.midY > top && control.frame.midY < bottom - 8 { return }
                if control.exists && control.frame.midY < top { app.swipeDown(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
            XCTAssertTrue(control.isHittable)
        }
        let order = app.switches["_id descending"]
        reveal(order)
        // Fresh workspaces start descending. Loaded presets preserve their own choice.
        let enabled = NSPredicate(format: "value == %@", "1")
        expectation(for: enabled, evaluatedWith: order)
        waitForExpectations(timeout: 3)
        let columns = app.textFields["Selected columns"]
        reveal(columns)
        columns.tap()
        columns.typeText("status\n")
        let explain = app.buttons["Explain query plan"]
        reveal(explain)
        explain.tap()
        XCTAssertTrue(app.staticTexts["Synthetic plan fixture"].waitForExistence(timeout: 8))
        let heading = app.staticTexts["planAccessHeading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.label, "Uses an index")
        XCTAssertEqual(app.staticTexts["planAccessIndexes"].label, "_id_")
        XCTAssertFalse(app.staticTexts["rawPlanJSON"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "IXSCAN", "_id_")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["Find settings"].tap()
        let settings = app.staticTexts["planSettingsJSON"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        XCTAssertTrue(settings.label.contains("status"))
        XCTAssertTrue(settings.label.contains("-1"))
        app.buttons["Find settings"].tap()
        capture(app, "Find Explain — winning plan and index, synthetic fixture")
        app.buttons["Raw planner JSON"].tap()
        let raw = app.staticTexts["rawPlanJSON"]
        XCTAssertTrue(raw.waitForExistence(timeout: 4))
        XCTAssertTrue(raw.label.contains("winningPlan") && raw.label.contains("IXSCAN"))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(explain.waitForExistence(timeout: 4))
        XCTAssertEqual(order.value as? String, "1")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
