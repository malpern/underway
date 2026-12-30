import XCTest

final class PauseTests: XCTestCase {
    @MainActor
    func testLocalRecoveryWithNoMac() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 12))
        group.tap()
        let action = app.buttons["Handoff"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()
        app.buttons["Prepare checkpoint on Mac"].tap()
        XCTAssertTrue(app.staticTexts["Check that your Mac is online and both apps are up to date."].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        group.swipeLeft()
        app.buttons["Dismiss all 2"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(group.waitForExistence(timeout: 3))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.lifetime = .keepAlways
        add(image)
        #else
        throw XCTSkip("Synthetic simulator data only")
        #endif
    }
}

extension PauseTests {
    @MainActor
    func testIsolatedPreviewRequiresAnExplicitRequest() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["UNDERWAY_PAUSE_PREVIEW"] = "1"
        app.launchEnvironment["ISOLATED_PREVIEW"] = "1"
        app.launch()
        defer { app.terminate() }
        let group = app.buttons["paused-group"]
        XCTAssertTrue(group.waitForExistence(timeout: 15))
        group.tap()
        app.buttons["Handoff"].firstMatch.tap()
        app.buttons["Review handoff"].tap()
        let request = app.switches["excerpt-0"].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 5))
        let proceed = app.buttons["Request draft from Codex"]
        XCTAssertFalse(proceed.isEnabled)
        request.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !proceed.isHittable { app.swipeUp() }
        XCTAssertTrue(proceed.isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.lifetime = .keepAlways
        add(capture)
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Proposed change: multiply kilograms by 1000."].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        #else
        throw XCTSkip("Simulator fixtures only")
        #endif
    }
}
